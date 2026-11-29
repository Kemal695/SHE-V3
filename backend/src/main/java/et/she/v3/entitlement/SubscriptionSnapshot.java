package et.she.v3.entitlement;

import java.time.Instant;
import java.util.UUID;

/**
 * The subscription facts the engine needs — nothing more. Kept separate from the
 * JPA entity so the engine stays a pure function with no persistence coupling.
 *
 * @param customerUserId the customer (home owner); {@code null} for B2B tenant rows
 * @param planEntitlements the entitlements of the pinned plan version; {@code null}
 *                         when the plan has no published version yet
 * @param periodEnd      end of the paid period (CANCELED keeps entitlements until then)
 * @param graceUntil     end of the PAST_DUE grace window; {@code null} = within grace
 */
public record SubscriptionSnapshot(
        UUID customerUserId,
        UUID tenantId,
        String planId,
        int planVersion,
        SubscriptionStatus status,
        Instant periodEnd,
        Instant graceUntil
) {}
