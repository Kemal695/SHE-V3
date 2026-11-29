package et.she.v3.entitlement;

import java.time.Instant;
import java.util.Map;
import java.util.UUID;

/**
 * The engine's output.
 *
 * @param effective  key → value. This is what enforcement points read.
 * @param lineage    key → provenance, for {@code explain} and support tickets.
 * @param warnings   defensive no-ops (e.g. INCREASE on a boolean key). Non-empty
 *                   warnings should increment an error metric, never fail a request.
 * @param degraded   true when a fallback tier was used because the engine or its
 *                   cache was unavailable (see the SDK fallback chain).
 */
public record EvaluationResult(
        UUID customerUserId,
        Map<String, EntitlementValue> effective,
        Map<String, KeyLineage> lineage,
        Instant evaluatedAt,
        java.util.List<String> warnings,
        boolean degraded
) {

    public EvaluationResult {
        effective = Map.copyOf(effective);
        lineage = Map.copyOf(lineage);
        warnings = java.util.List.copyOf(warnings);
    }
}
