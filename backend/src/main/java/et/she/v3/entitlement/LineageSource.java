package et.she.v3.entitlement;

/** Which layer produced a key's final value. Drives the {@code explain} endpoint. */
public enum LineageSource {
    /** The customer's own plan version. */
    PLAN,
    /** Free baseline — no subscription, expired, or past grace. */
    FREE_FALLBACK,
    /** A manual override (support grant/restriction). */
    OVERRIDE,
    /** A promotion campaign enrollment. */
    CAMPAIGN
}
