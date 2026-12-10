package et.she.v3.entitlement;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.time.Instant;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * The customer-facing key list must be COMPLETE (2026-12-10).
 *
 * <p>The Free plan has no {@code voice.wake_word} row. The app's advisory gate
 * treats an absent key as "unknown, let it through" (the right default for an
 * older backend), so a Free customer could switch Robi's hands-free wake word
 * on. The fix is contractual: {@code GET /api/v3/me/entitlements} publishes
 * every catalog key, with the typed default for keys the plan does not define.
 */
class EntitlementMeCatalogTest {

    private static final UUID CUSTOMER = UUID.randomUUID();

    private static EvaluationResult freeLike() {
        Map<String, EntitlementValue> effective = new LinkedHashMap<>();
        effective.put("devices.total", EntitlementValue.num(5));
        effective.put("automations.max_rules", EntitlementValue.num(0));
        effective.put("automations.schedules", EntitlementValue.flag(false));
        effective.put("voice.manual_control", EntitlementValue.flag(true));
        effective.put("voice.amharic_engine", EntitlementValue.flag(true));
        // voice.wake_word deliberately absent — the Free plan has no row for it.
        return new EvaluationResult(CUSTOMER, effective, Map.of(),
                Instant.parse("2026-12-10T00:00:00Z"), List.of(), false);
    }

    private static EntitlementService.MeEntry find(List<EntitlementService.MeEntry> out, String key) {
        return out.stream().filter(e -> e.key().equals(key)).findFirst().orElseThrow();
    }

    @Test
    @DisplayName("every catalog key is published — the client never sees a hole")
    void publishesTheWholeCatalog() {
        List<EntitlementService.MeEntry> out = EntitlementService.meEntries(
                freeLike(), CUSTOMER, (id, key) -> 0);

        assertEquals(EntitlementCatalog.all().size(), out.size());
        for (EntitlementCatalog.Key k : EntitlementCatalog.all()) {
            assertNotNull(find(out, k.name()).value(), k.name() + " missing");
        }
    }

    @Test
    @DisplayName("a boolean the plan omits is false and locked with reason PLAN")
    void omittedBooleanIsDenied() {
        List<EntitlementService.MeEntry> out = EntitlementService.meEntries(
                freeLike(), CUSTOMER, (id, key) -> 0);

        EntitlementService.MeEntry wake = find(out, "voice.wake_word");
        assertFalse(((EntitlementValue.Flag) wake.value()).value());
        assertEquals("PLAN", wake.lockedReason());
        assertEquals("boolean", wake.unit());
    }

    @Test
    @DisplayName("a number the plan omits is 0 and locked — never silently unlimited")
    void omittedNumberIsZero() {
        List<EntitlementService.MeEntry> out = EntitlementService.meEntries(
                freeLike(), CUSTOMER, (id, key) -> {
                    if (key.equals("voice.max_custom_commands")) {
                        throw new IllegalArgumentException("no customer-wide counter");
                    }
                    return 0;
                });

        EntitlementService.MeEntry custom = find(out, "voice.max_custom_commands");
        assertEquals(0, ((EntitlementValue.Num) custom.value()).value());
        assertEquals("PLAN", custom.lockedReason());
        assertNull(custom.used(), "no counter for this key — usage stays unknown");
    }

    @Test
    @DisplayName("a granted key keeps its value, usage and unlocked state")
    void grantedKeyKeepsItsValue() {
        List<EntitlementService.MeEntry> out = EntitlementService.meEntries(
                freeLike(), CUSTOMER, (id, key) -> 3);

        EntitlementService.MeEntry devices = find(out, "devices.total");
        assertEquals(5, ((EntitlementValue.Num) devices.value()).value());
        assertEquals(3, devices.used());
        assertNull(devices.lockedReason());

        EntitlementService.MeEntry manual = find(out, "voice.manual_control");
        assertTrue(((EntitlementValue.Flag) manual.value()).value());
        assertNull(manual.lockedReason());
    }

    @Test
    @DisplayName("an over-limit number is locked with LIMIT_REACHED and an upsell hint")
    void overLimitIsLocked() {
        List<EntitlementService.MeEntry> out = EntitlementService.meEntries(
                freeLike(), CUSTOMER, (id, key) -> 7);

        EntitlementService.MeEntry devices = find(out, "devices.total");
        assertEquals("LIMIT_REACHED", devices.lockedReason());
        assertNotNull(devices.upsellHint());
        assertEquals("PREMIUM", devices.upsellHint().get("plan"));
    }

    @Test
    @DisplayName("an empty quota (max_rules 0) is locked with PLAN, not LIMIT_REACHED")
    void emptyQuotaIsPlanLocked() {
        List<EntitlementService.MeEntry> out = EntitlementService.meEntries(
                freeLike(), CUSTOMER, (id, key) -> 0);

        assertEquals("PLAN", find(out, "automations.max_rules").lockedReason());
    }
}
