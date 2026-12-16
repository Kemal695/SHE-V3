package et.she.v3.assistant;

import java.util.List;

/**
 * The structured intent the model returned.
 *
 * <p>Only ids that also appear in the request catalogue survive validation, and
 * the action must be one of the supported verbs. This is the whole contract:
 * the app maps it onto its own {@code VoiceIntent} and runs it through the same
 * safety policy and executor as a grammar-parsed command — no model-generated
 * text ever reaches a device.</p>
 */
public record AssistantIntent(
        String action,
        List<String> deviceIds,
        String group,
        String groupId,
        String sceneId,
        String automationId,
        Integer level,
        double confidence,
        String reply
) {}
