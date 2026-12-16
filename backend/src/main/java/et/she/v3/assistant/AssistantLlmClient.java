package et.she.v3.assistant;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import com.fasterxml.jackson.databind.node.ArrayNode;
import com.fasterxml.jackson.databind.node.ObjectNode;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.http.MediaType;
import org.springframework.http.client.SimpleClientHttpRequestFactory;
import org.springframework.stereotype.Component;
import org.springframework.web.client.RestClient;

import java.time.Duration;
import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Optional;
import java.util.Set;

/**
 * Calls an OpenAI-compatible chat endpoint and turns the reply into a
 * validated {@link AssistantIntent}.
 *
 * <p>WHY A CLOUD MODEL AT ALL — the built-in grammar is fast and deterministic
 * but it only knows the phrasings someone wrote down. Every customer says
 * things slightly differently ("make it darker in here", "I'm cold",
 * "bedroom please"), and each miss reads as "Robi doesn't understand me". A
 * small language model is the cheapest way to cover the long tail. It is a
 * FALLBACK, not the primary path: it is only called when the grammar returns
 * unknown or a low-confidence parse, so ordinary commands stay local and
 * instant.</p>
 *
 * <p>WHY THE SERVER HOLDS THE KEY — the mobile app cannot keep a secret, and
 * the plan gate ({@code voice.advanced_interpretation}) must be enforceable.
 * The app sends its own catalogue and receives structured ids; the model never
 * gets a device endpoint and can never send text to MQTT.</p>
 *
 * <p>PRIVACY — transcripts are user speech. This class logs the model, the
 * latency and the outcome, never the transcript itself.</p>
 */
@Component
public class AssistantLlmClient {

    private static final Logger log = LoggerFactory.getLogger(AssistantLlmClient.class);

    /** Actions the app is able to execute. Anything else is discarded. */
    private static final Set<String> ACTIONS = Set.of(
            "turn_on", "turn_off", "turn_all_on", "turn_all_off",
            "turn_on_group", "turn_off_group", "activate_scene",
            "run_automation", "enable_automation", "disable_automation",
            "query_state", "set_brightness", "unknown");

    private static final String SYSTEM_PROMPT = """
            You are Robi, the voice assistant of a smart home.
            Convert the user's spoken sentence into ONE JSON object describing the command.

            Allowed actions: turn_on, turn_off, turn_all_on, turn_all_off, turn_on_group,
            turn_off_group, activate_scene, run_automation, enable_automation,
            disable_automation, query_state, set_brightness, unknown.

            Rules:
            - Use ONLY ids from the provided catalogue. Never invent a device, group,
              scene or automation. If the thing the user names is not in the catalogue,
              use action "unknown".
            - turn_all_on / turn_all_off: set group to "lights", "sockets" or "all".
            - turn_on_group / turn_off_group: set automation_id to null and use group_id.
            - activate_scene: set scene_id.
            - run_automation / enable_automation / disable_automation: set automation_id.
            - set_brightness: set level to an integer 0..100.
            - If answer_field is present, the user is ANSWERING a question Robi just asked.
              Resolve the answer to one of the candidates or to a catalogue entry, and keep
              the pending action if it is still clear. If the answer does not resolve, use
              "unknown".
            - confidence is 0..1: how sure you are that BOTH the action and the target are
              right. Be honest; a low value makes the app ask instead of acting.
            - reply is ONE short sentence in the user's language (Amharic when language is
              "am"), for example "Turning on the bedroom light." No markdown, no lists.

            Output JSON only, exactly this shape:
            {"action":"...","device_ids":[],"group":null,"scene_id":null,
             "automation_id":null,"level":null,"confidence":0.9,"reply":"..."}
            """;

    private final AssistantProperties props;
    private final ObjectMapper json;
    private final RestClient rest;

    public AssistantLlmClient(AssistantProperties props, ObjectMapper json) {
        this.props = props;
        this.json = json;
        var factory = new SimpleClientHttpRequestFactory();
        factory.setConnectTimeout(Duration.ofMillis(2000));
        factory.setReadTimeout(Duration.ofMillis(
                props.llm() == null ? 4000 : props.llm().effectiveTimeoutMs()));
        this.rest = RestClient.builder()
                .requestFactory(factory)
                .build();
    }

    /** True when a model call is possible at all. */
    public boolean available() {
        return props.llm() != null && props.llm().configured();
    }

    /**
     * Interpret one utterance. Empty when the model is unavailable, times out,
     * returns something unparsable, or names an id outside the request.
     */
    public Optional<AssistantIntent> interpret(AssistantInterpretRequest req) {
        if (!available()) return Optional.empty();
        var llm = props.llm();
        long t0 = System.nanoTime();
        try {
            ObjectNode body = json.createObjectNode();
            body.put("model", llm.model());
            body.put("temperature", llm.effectiveTemperature());
            ObjectNode format = body.putObject("response_format");
            format.put("type", "json_object");

            ArrayNode messages = body.putArray("messages");
            ObjectNode system = messages.addObject();
            system.put("role", "system");
            system.put("content", SYSTEM_PROMPT);
            ObjectNode user = messages.addObject();
            user.put("role", "user");
            user.put("content", userPayload(req));

            String content = rest.post()
                    .uri(llm.baseUrl().replaceAll("/+$", "") + "/chat/completions")
                    .header("Authorization", "Bearer " + llm.apiKey())
                    .contentType(MediaType.APPLICATION_JSON)
                    .body(body)
                    .retrieve()
                    .body(String.class);

            Optional<AssistantIntent> parsed = parse(content, req);
            long ms = (System.nanoTime() - t0) / 1_000_000;
            log.info("assistant interpret model={} ms={} outcome={}",
                    llm.model(), ms, parsed.isPresent() ? "intent" : "unparsed");
            return parsed;
        } catch (Exception e) {
            long ms = (System.nanoTime() - t0) / 1_000_000;
            // Exception class only — the message may echo request content.
            log.warn("assistant interpret failed model={} ms={} type={}",
                    llm.model(), ms, e.getClass().getSimpleName());
            return Optional.empty();
        }
    }

    private String userPayload(AssistantInterpretRequest req) {
        ObjectNode u = json.createObjectNode();
        u.put("transcript", req.transcript());
        u.put("language", req.language());
        if (req.amharic() != null) u.put("amharic", req.amharic());
        if (req.answerField() != null) u.put("answer_field", req.answerField());
        if (req.candidates() != null && !req.candidates().isEmpty()) {
            u.set("candidates", json.valueToTree(req.candidates()));
        }
        if (req.hypotheses() != null && !req.hypotheses().isEmpty()) {
            u.set("other_recognizer_guesses", json.valueToTree(req.hypotheses()));
        }
        u.set("devices", json.valueToTree(req.devices()));
        u.set("groups", json.valueToTree(req.groups()));
        u.set("scenes", json.valueToTree(req.scenes()));
        u.set("automations", json.valueToTree(req.automations()));
        return u.toString();
    }

    /** Parse and validate the model's JSON against the request catalogue. */
    Optional<AssistantIntent> parse(String content, AssistantInterpretRequest req) {
        if (content == null || content.isBlank()) return Optional.empty();
        try {
            String raw = content.trim();
            // Tolerate a fenced reply even though the prompt forbids it.
            if (raw.startsWith("```")) {
                raw = raw.replaceFirst("^```(?:json)?\\s*", "").replaceFirst("\\s*```$", "");
            }
            JsonNode root = json.readTree(raw);
            String action = root.path("action").asText("unknown").trim().toLowerCase();
            if (!ACTIONS.contains(action)) return Optional.empty();

            Set<String> deviceIds = new LinkedHashSet<>();
            for (String id : ids(req.devices())) deviceIds.add(id);
            Set<String> groupIds = new LinkedHashSet<>();
            for (String id : ids(req.groups())) groupIds.add(id);
            Set<String> sceneIds = new LinkedHashSet<>();
            for (String id : ids(req.scenes())) sceneIds.add(id);
            Set<String> automationIds = new LinkedHashSet<>();
            for (String id : ids(req.automations())) automationIds.add(id);

            List<String> devices = new ArrayList<>();
            for (JsonNode n : root.path("device_ids")) {
                String id = n.asText("");
                if (deviceIds.contains(id)) devices.add(id);
            }

            String group = root.path("group").asText(null);
            if (group != null) group = group.trim().toLowerCase();
            if (group != null && !Set.of("lights", "sockets", "all").contains(group)) {
                group = null;
            }

            String groupId = root.path("group_id").asText(null);
            if (groupId != null && !groupIds.contains(groupId)) groupId = null;

            String sceneId = root.path("scene_id").asText(null);
            if (sceneId != null && !sceneIds.contains(sceneId)) sceneId = null;

            String automationId = root.path("automation_id").asText(null);
            if (automationId != null && !automationIds.contains(automationId)) {
                automationId = null;
            }

            Integer level = root.path("level").isNumber()
                    ? root.path("level").asInt() : null;
            if (level != null && (level < 0 || level > 100)) level = null;

            double confidence = root.path("confidence").asDouble(0.0);
            if (confidence < 0 || confidence > 1 || Double.isNaN(confidence)) {
                confidence = 0.0;
            }

            // A command that names no target is not executable — except the
            // whole-class and query actions, which legitimately have none.
            boolean targetlessOk = action.equals("turn_all_on")
                    || action.equals("turn_all_off")
                    || action.equals("query_state");
            if (!targetlessOk && devices.isEmpty() && groupId == null
                    && sceneId == null && automationId == null
                    && !action.equals("unknown")) {
                return Optional.empty();
            }

            return Optional.of(new AssistantIntent(
                    action, devices, group, groupId, sceneId, automationId, level,
                    confidence, root.path("reply").asText(null)));
        } catch (Exception e) {
            return Optional.empty();
        }
    }

    private List<String> ids(List<?> refs) {
        List<String> out = new ArrayList<>();
        if (refs == null) return out;
        for (Object r : refs) {
            if (r instanceof AssistantInterpretRequest.DeviceRef d) out.add(d.id());
            else if (r instanceof AssistantInterpretRequest.GroupRef g) out.add(g.id());
            else if (r instanceof AssistantInterpretRequest.SceneRef s) out.add(s.id());
            else if (r instanceof AssistantInterpretRequest.AutomationRef a) out.add(a.id());
        }
        return out;
    }
}
