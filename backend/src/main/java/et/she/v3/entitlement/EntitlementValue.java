package et.she.v3.entitlement;

/**
 * A single entitlement value: either a numeric quota or a boolean gate.
 *
 * <p>Numeric values use {@link EntitlementEngine#UNLIMITED} ({@code -1}) to mean
 * "no cap" — never {@code null} and never {@code Infinity}. This convention is
 * load-bearing: the JSON seed, the database, the engine and the UI all use -1.
 */
public sealed interface EntitlementValue {

    /** A numeric quota. -1 means unlimited. */
    record Num(int value) implements EntitlementValue {
        public boolean isUnlimited() {
            return value == EntitlementEngine.UNLIMITED;
        }
    }

    /** A boolean gate. */
    record Flag(boolean value) implements EntitlementValue {}

    static EntitlementValue num(int value) {
        return new Num(value);
    }

    static EntitlementValue flag(boolean value) {
        return new Flag(value);
    }

    default boolean isNumber() {
        return this instanceof Num;
    }

    default boolean isBoolean() {
        return this instanceof Flag;
    }
}
