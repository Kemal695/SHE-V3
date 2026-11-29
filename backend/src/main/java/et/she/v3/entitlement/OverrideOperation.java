package et.she.v3.entitlement;

/** How a manual override changes the current effective value. */
public enum OverrideOperation {
    /** → true. Boolean keys only. */
    ENABLE,
    /** → false. Boolean keys only. */
    DISABLE,
    /** → value (absolute). Any key; type must match the catalog. */
    REPLACE,
    /** → current + value. -1 stays -1. Numbers only. */
    INCREASE,
    /** → max(0, current - value). On -1 it is a no-op plus a warning (D-16). */
    DECREASE,
    /** → -1. Numbers only. Requires a second approver. */
    SET_UNLIMITED,
    /** → value until expiresAt, then the baseline resumes lazily (D-30). */
    TEMPORARY_GRANT;

    public boolean requiresValue() {
        return this == REPLACE || this == INCREASE || this == DECREASE || this == TEMPORARY_GRANT;
    }

    public boolean isNumericOnly() {
        return this == INCREASE || this == DECREASE || this == SET_UNLIMITED;
    }
}
