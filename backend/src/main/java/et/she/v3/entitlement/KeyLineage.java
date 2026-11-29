package et.she.v3.entitlement;

import java.util.UUID;

/**
 * Where one key's final value came from — the payload behind
 * {@code GET /admin/v1/customers/{id}/entitlements/explain} (defect D-25).
 *
 * @param sourceId override id or campaign id; {@code null} for plan/free baselines
 * @param reason   the override's mandatory reason, so support can answer "why?"
 * @param setBy    the admin who granted it
 */
public record KeyLineage(
        String key,
        EntitlementValue value,
        LineageSource source,
        UUID sourceId,
        String reason,
        UUID setBy
) {}
