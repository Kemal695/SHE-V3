package et.she.v3.entitlement;

import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Everything the engine is allowed to see. There is no I/O here on purpose:
 * the caller loads the data, the engine only merges it.
 *
 * @param now the single clock. The engine never reads the system clock itself
 *            (defect D-15), so evaluation is deterministic and testable.
 */
public record EvaluationInput(
        Instant now,
        UUID customerUserId,
        SubscriptionSnapshot subscription,
        Map<String, EntitlementValue> planEntitlements,
        Map<String, EntitlementValue> freeEntitlements,
        List<EntitlementOverride> customerOverrides,
        List<EntitlementOverride> tenantOverrides,
        List<CampaignEnrollment> enrollments
) {

    public EvaluationInput {
        customerOverrides = customerOverrides == null ? List.of() : List.copyOf(customerOverrides);
        tenantOverrides = tenantOverrides == null ? List.of() : List.copyOf(tenantOverrides);
        enrollments = enrollments == null ? List.of() : List.copyOf(enrollments);
    }
}
