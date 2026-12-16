package et.she.v3.assistant;

import java.util.List;

/**
 * Request body of {@code POST /api/v3/assistant/interpret}.
 *
 * <p>The app sends its own home catalogue (the same list it parses against)
 * rather than a transcript plus an id. That keeps this endpoint stateless and
 * keeps it from re-implementing device discovery; more importantly, the model
 * can only ever answer with ids that are IN the request, so it cannot invent a
 * device. The server still validates every returned id against this list.</p>
 *
 * @param transcript   best recognizer hypothesis
 * @param hypotheses   every other hypothesis, for context
 * @param language     {@code am} | {@code en} | {@code mixed}
 * @param amharic      true when the recognizer is running in Amharic
 * @param answerField  the open question's field ({@code device}|{@code room}|
 *                     {@code action}) or null for a fresh command
 * @param candidates   labels Robi offered when it asked "which one?"
 * @param devices      the home's switchable devices
 * @param groups       user-defined device groups
 * @param scenes       the home's scenes
 * @param automations  the home's automations
 */
public record AssistantInterpretRequest(
        String transcript,
        List<String> hypotheses,
        String language,
        Boolean amharic,
        String answerField,
        List<String> candidates,
        List<DeviceRef> devices,
        List<GroupRef> groups,
        List<SceneRef> scenes,
        List<AutomationRef> automations
) {
    public record DeviceRef(String id, String label, String name) {}
    public record GroupRef(String id, String name) {}
    public record SceneRef(String id, String name) {}
    public record AutomationRef(String id, String name) {}
}
