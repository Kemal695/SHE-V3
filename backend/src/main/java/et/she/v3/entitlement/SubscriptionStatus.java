package et.she.v3.entitlement;

/**
 * Subscription state machine (defect D-04). The state decides which baseline the
 * engine uses — see {@link EntitlementEngine#resolveBaseline}.
 *
 * <p>The database accepts the legacy {@code CANCELLED} spelling too; map it to
 * {@link #CANCELED} when loading.
 */
public enum SubscriptionStatus {
    /** On a trial plan. Full plan entitlements. */
    TRIALING,
    /** Paid and current. */
    ACTIVE,
    /** Payment failed; grace window running. */
    PAST_DUE,
    /** Cancellation requested; entitlements continue until periodEnd. */
    CANCELED,
    /** Period ended without renewal. */
    EXPIRED,
    /** Business-tier seasonal pause. */
    PAUSED
}
