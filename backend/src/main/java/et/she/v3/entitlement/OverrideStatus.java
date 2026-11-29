package et.she.v3.entitlement;

/**
 * Override lifecycle. Rows are never deleted — only transitioned — so the
 * support history stays auditable (retention aligns with billing records).
 */
public enum OverrideStatus {
    /** In force (subject to startsAt/expiresAt). At most one per scope+key. */
    ACTIVE,
    /** Time-expired. The engine ignores it lazily even before the batch flips it. */
    EXPIRED,
    /** Cancelled by an admin. Kept for audit. */
    CANCELED,
    /** Replaced by a newer override on the same key (D-01). */
    SUPERSEDED
}
