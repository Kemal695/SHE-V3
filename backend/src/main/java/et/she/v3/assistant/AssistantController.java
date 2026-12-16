package et.she.v3.assistant;

import et.she.v3.entitlement.EntitlementService;
import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.Authentication;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.Map;

/**
 * POST /api/v3/assistant/interpret — semantic fallback for Robi.
 *
 * <p>The app calls this ONLY when its built-in grammar returns {@code unknown}
 * or a low-confidence parse, and only for a customer whose plan includes
 * {@code voice.advanced_interpretation}. Everything else — wake word, capture,
 * the grammar, the safety policy, execution — stays on the phone.</p>
 *
 * <p>Failure is always soft: no key, a timeout, or an unusable reply becomes
 * 503 {@code ASSISTANT_UNAVAILABLE}, and the app answers with its own teaching
 * fallback instead of an error.</p>
 */
@RestController
@RequestMapping("/api/v3/assistant")
public class AssistantController {

    private final AssistantLlmClient llm;
    private final EntitlementService entitlements;

    public AssistantController(AssistantLlmClient llm, EntitlementService entitlements) {
        this.llm = llm;
        this.entitlements = entitlements;
    }

    @PostMapping("/interpret")
    public ResponseEntity<Map<String, Object>> interpret(
            @RequestBody AssistantInterpretRequest request) {
        AuthenticatedUser user = currentUser();

        if (request == null || request.transcript() == null
                || request.transcript().isBlank()) {
            throw new SheException("VALIDATION_FAILED", "transcript is required", 400);
        }
        request.transcript().strip();

        var check = entitlements.check(user.userId(), "voice.advanced_interpretation", null);
        if (!check.allowed()) {
            throw new SheException("ENTITLEMENT_LOCKED",
                    "This plan does not include advanced voice understanding.", 403,
                    Map.of("key", "voice.advanced_interpretation",
                            "locked_reason", String.valueOf(check.lockedReason())));
        }

        if (!llm.available()) {
            throw new SheException("ASSISTANT_UNAVAILABLE",
                    "Advanced voice understanding is not configured.", 503);
        }

        AssistantIntent intent = llm.interpret(request).orElseThrow(() ->
                new SheException("ASSISTANT_UNAVAILABLE",
                        "The assistant could not interpret that.", 503));

        return ResponseEntity.ok(Map.of(
                "data", Map.of(
                        "action", intent.action(),
                        "device_ids", intent.deviceIds() == null ? List.of() : intent.deviceIds(),
                        "group", intent.group() == null ? "" : intent.group(),
                        "group_id", intent.groupId() == null ? "" : intent.groupId(),
                        "scene_id", intent.sceneId() == null ? "" : intent.sceneId(),
                        "automation_id", intent.automationId() == null ? "" : intent.automationId(),
                        "level", intent.level() == null ? -1 : intent.level(),
                        "confidence", intent.confidence(),
                        "reply", intent.reply() == null ? "" : intent.reply())));
    }

    private AuthenticatedUser currentUser() {
        Authentication auth = SecurityContextHolder.getContext().getAuthentication();
        if (auth != null && auth.getPrincipal() instanceof AuthenticatedUser u) return u;
        throw new SheException("AUTH_TOKEN_INVALID", "No authenticated user", 401);
    }
}
