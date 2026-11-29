package et.she.v3.entitlement;

import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.function.Function;
import java.util.stream.Collectors;

/**
 * The entitlement vocabulary — the Java twin of the rows seeded into
 * {@code entitlement_catalog} by V46.
 *
 * <p>Keys may only be added by a new catalog version. Services must never invent
 * a key at runtime; {@link #require(String)} is the validation gate for override
 * and campaign creation (defect D-17 in the design review).
 */
public final class EntitlementCatalog {

    public enum Type { NUMBER, BOOLEAN }

    public record Key(String name, Type type, String category, String description) {}

    private static final List<Key> KEYS = List.of(
            // ── devices ────────────────────────────────────────────────────────
            new Key("devices.total", Type.NUMBER, "devices", "Max paired devices per customer"),
            new Key("devices.per_home", Type.NUMBER, "devices", "Max devices per home"),
            new Key("devices.type.light", Type.NUMBER, "devices", "Max smart lights"),
            new Key("devices.type.switch", Type.NUMBER, "devices", "Max smart switches"),
            new Key("devices.type.socket", Type.NUMBER, "devices", "Max smart sockets/plugs"),
            new Key("devices.type.sensor", Type.NUMBER, "devices", "Max sensors"),
            new Key("devices.type.lock", Type.NUMBER, "devices", "Max smart locks"),
            new Key("devices.type.gate", Type.NUMBER, "devices", "Max gate actuators"),
            new Key("devices.type.camera", Type.NUMBER, "devices", "Max cameras"),
            new Key("devices.type.energy_meter", Type.NUMBER, "devices", "Max energy meters"),
            new Key("devices.type.hvac", Type.NUMBER, "devices", "Max HVAC controllers"),
            new Key("devices.type.other", Type.NUMBER, "devices", "Max uncategorized devices"),
            // ── automations ────────────────────────────────────────────────────
            new Key("automations.max_rules", Type.NUMBER, "automations", "Max automation rules"),
            new Key("automations.advanced_conditions", Type.BOOLEAN, "automations", "Conditions beyond a single trigger"),
            new Key("automations.and_or", Type.BOOLEAN, "automations", "AND/OR composition of conditions"),
            new Key("automations.schedules", Type.BOOLEAN, "automations", "Time-based schedules"),
            new Key("automations.sensor_triggers", Type.BOOLEAN, "automations", "Sensor-based triggers"),
            new Key("automations.multi_device", Type.BOOLEAN, "automations", "Rules acting on multiple devices"),
            new Key("automations.max_actions_per_rule", Type.NUMBER, "automations", "Max actions per rule"),
            // ── Robi voice ─────────────────────────────────────────────────────
            new Key("voice.manual_control", Type.BOOLEAN, "voice", "Basic voice commands (on/off)"),
            new Key("voice.wake_word", Type.BOOLEAN, "voice", "Hands-free wake word"),
            new Key("voice.background_listening", Type.BOOLEAN, "voice", "Always-on listening mode"),
            new Key("voice.lockscreen", Type.BOOLEAN, "voice", "Voice control from lock screen"),
            new Key("voice.amharic_engine", Type.BOOLEAN, "voice", "Amharic speech engine"),
            new Key("voice.english_engine", Type.BOOLEAN, "voice", "English speech engine"),
            new Key("voice.custom_commands", Type.BOOLEAN, "voice", "User-defined commands"),
            new Key("voice.max_custom_commands", Type.NUMBER, "voice", "Max custom commands"),
            new Key("voice.secret_commands", Type.BOOLEAN, "voice", "Whisper/secret command mode"),
            new Key("voice.advanced_interpretation", Type.BOOLEAN, "voice", "Contextual multi-intent understanding"),
            new Key("voice.automations", Type.BOOLEAN, "voice", "Voice-triggered automations"),
            // ── scenes / members / homes ───────────────────────────────────────
            new Key("scenes.max_scenes", Type.NUMBER, "scenes", "Max scenes"),
            new Key("scenes.advanced", Type.BOOLEAN, "scenes", "Advanced scene composition"),
            new Key("scenes.scheduling", Type.BOOLEAN, "scenes", "Scheduled scenes"),
            new Key("members.max_members", Type.NUMBER, "members", "Max home members"),
            new Key("members.guests", Type.BOOLEAN, "members", "Guest accounts"),
            new Key("members.temporary", Type.BOOLEAN, "members", "Time-limited member access"),
            new Key("homes.max_homes", Type.NUMBER, "homes", "Max homes per customer"),
            // ── energy / analytics ─────────────────────────────────────────────
            new Key("energy.basic_monitoring", Type.BOOLEAN, "energy", "Real-time consumption view"),
            new Key("energy.history_days", Type.NUMBER, "energy", "Days of retained history"),
            new Key("energy.etb_cost", Type.BOOLEAN, "energy", "ETB cost calculation"),
            new Key("energy.anomaly_detection", Type.BOOLEAN, "energy", "Anomaly alerts"),
            new Key("energy.predictions", Type.BOOLEAN, "energy", "Usage forecasts"),
            new Key("energy.exports", Type.BOOLEAN, "energy", "CSV/PDF export"),
            new Key("analytics.advanced", Type.BOOLEAN, "analytics", "Advanced analytics dashboards"),
            // ── support / business ─────────────────────────────────────────────
            new Key("support.priority", Type.BOOLEAN, "support", "Priority support queue"),
            new Key("tenants.manage", Type.BOOLEAN, "tenants", "Sub-tenant administration"),
            new Key("branding.custom", Type.BOOLEAN, "branding", "Custom branding")
    );

    private static final Map<String, Key> BY_NAME =
            KEYS.stream().collect(Collectors.toUnmodifiableMap(Key::name, Function.identity()));

    private EntitlementCatalog() {}

    public static List<Key> all() {
        return KEYS;
    }

    public static Set<String> names() {
        return BY_NAME.keySet();
    }

    public static boolean exists(String key) {
        return BY_NAME.containsKey(key);
    }

    public static Type typeOf(String key) {
        Key k = BY_NAME.get(key);
        return k == null ? null : k.type();
    }

    /** Validation gate: unknown keys are rejected, never silently ignored. */
    public static Key require(String key) {
        Key k = BY_NAME.get(key);
        if (k == null) {
            throw new IllegalArgumentException("UNKNOWN_ENTITLEMENT_KEY: " + key);
        }
        return k;
    }

    /**
     * True when {@code value} matches the catalog type of {@code key}.
     * Used by override/campaign validation to return 422 TYPE_MISMATCH.
     */
    public static boolean accepts(String key, EntitlementValue value) {
        Type t = typeOf(key);
        if (t == null || value == null) {
            return false;
        }
        return switch (t) {
            case NUMBER -> value.isNumber();
            case BOOLEAN -> value.isBoolean();
        };
    }
}
