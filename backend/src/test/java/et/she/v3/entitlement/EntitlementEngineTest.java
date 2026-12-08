package et.she.v3.entitlement;

import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;

import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * The twenty golden tests from {@code reference/engine.test.ts}, ported to JUnit.
 *
 * <p>These are not illustrative examples — they are the specification of the
 * defect fixes (D-01, D-04, D-06, D-13, D-16, D-26, D-30). If a change makes one
 * of them fail, the change is wrong, not the test.
 */
class EntitlementEngineTest {

    private static final Instant NOW = Instant.parse("2026-11-29T10:00:00Z");
    private static final UUID ADMIN = UUID.fromString("00000000-0000-0000-0000-0000000000a1");
    private static final UUID CUSTOMER = UUID.fromString("00000000-0000-0000-0000-0000000000c1");
    private static final UUID TENANT = UUID.fromString("00000000-0000-0000-0000-0000000000b1");

    private static final Map<String, EntitlementValue> PLAN_BASE = Map.of(
            "devices.total", EntitlementValue.num(40),
            "voice.custom_commands", EntitlementValue.flag(true),
            "voice.max_custom_commands", EntitlementValue.num(10),
            "voice.secret_commands", EntitlementValue.flag(false),
            "automations.max_rules", EntitlementValue.num(20));

    private static final Map<String, EntitlementValue> FREE_BASE = Map.of(
            "devices.total", EntitlementValue.num(5),
            "voice.custom_commands", EntitlementValue.flag(false),
            "voice.max_custom_commands", EntitlementValue.num(0),
            "voice.secret_commands", EntitlementValue.flag(false),
            "automations.max_rules", EntitlementValue.num(2));

    // ── fixtures ───────────────────────────────────────────────────────────────

    private static SubscriptionSnapshot sub(SubscriptionStatus status, Instant periodEnd, Instant graceUntil) {
        return new SubscriptionSnapshot(CUSTOMER, null, "plan_b2c_premium", 1, status, periodEnd, graceUntil);
    }

    private static SubscriptionSnapshot activeSub() {
        return sub(SubscriptionStatus.ACTIVE, null, null);
    }

    private static EntitlementOverride.Builder ov() {
        return EntitlementOverride.builder()
                .scope(EntitlementOverride.ScopeType.CUSTOMER, CUSTOMER)
                .createdBy(ADMIN);
    }

    private static CampaignEnrollment.Builder enroll() {
        return CampaignEnrollment.builder().customer(CUSTOMER);
    }

    /** Default input: active subscription on the plan baseline, no exceptions. */
    private static EvaluationInput input(
            SubscriptionSnapshot subscription,
            Map<String, EntitlementValue> plan,
            List<EntitlementOverride> customerOverrides,
            List<EntitlementOverride> tenantOverrides,
            List<CampaignEnrollment> enrollments) {
        return new EvaluationInput(NOW, CUSTOMER, subscription, plan, FREE_BASE,
                customerOverrides, tenantOverrides, enrollments);
    }

    private static EvaluationInput input() {
        return input(activeSub(), PLAN_BASE, List.of(), List.of(), List.of());
    }

    private static int intValue(EvaluationResult r, String key) {
        EntitlementValue v = r.effective().get(key);
        assertNotNull(v, "missing key " + key);
        assertTrue(v instanceof EntitlementValue.Num, "not numeric: " + key);
        return ((EntitlementValue.Num) v).value();
    }

    private static boolean boolValue(EvaluationResult r, String key) {
        EntitlementValue v = r.effective().get(key);
        assertNotNull(v, "missing key " + key);
        assertTrue(v instanceof EntitlementValue.Flag, "not boolean: " + key);
        return ((EntitlementValue.Flag) v).value();
    }

    // ── tests ──────────────────────────────────────────────────────────────────

    @Test
    @DisplayName("T01 baseline only — plan entitlements pass through")
    void t01_baselineOnly() {
        EvaluationResult r = EntitlementEngine.evaluate(input());
        assertEquals(40, intValue(r, "devices.total"));
        assertEquals(LineageSource.PLAN, r.lineage().get("devices.total").source());
    }

    @Test
    @DisplayName("T02 missing subscription falls to Free baseline (D-26)")
    void t02_missingSubscription() {
        EvaluationResult r = EntitlementEngine.evaluate(
                input(null, null, List.of(), List.of(), List.of()));
        assertEquals(5, intValue(r, "devices.total"));
        assertEquals(LineageSource.FREE_FALLBACK, r.lineage().get("devices.total").source());
    }

    @Test
    @DisplayName("T03 customer override beats tenant override on the same key")
    void t03_customerBeatsTenant() {
        EntitlementOverride customerOv = ov().key("devices.total")
                .operation(OverrideOperation.REPLACE).value(EntitlementValue.num(55)).build();
        EntitlementOverride tenantOv = ov()
                .scope(EntitlementOverride.ScopeType.TENANT, TENANT)
                .key("devices.total").operation(OverrideOperation.REPLACE)
                .value(EntitlementValue.num(70)).priority(999).build();

        EvaluationResult r = EntitlementEngine.evaluate(
                input(activeSub(), PLAN_BASE, List.of(customerOv), List.of(tenantOv), List.of()));

        assertEquals(55, intValue(r, "devices.total"));
        assertEquals(customerOv.id(), r.lineage().get("devices.total").sourceId());
    }

    @Test
    @DisplayName("T04 tenant override fills a key the customer override does not touch")
    void t04_tenantFillsOtherKey() {
        EntitlementOverride customerOv = ov().key("devices.total")
                .operation(OverrideOperation.REPLACE).value(EntitlementValue.num(55)).build();
        EntitlementOverride tenantOv = ov()
                .scope(EntitlementOverride.ScopeType.TENANT, TENANT)
                .key("automations.max_rules").operation(OverrideOperation.REPLACE)
                .value(EntitlementValue.num(30)).build();

        EvaluationResult r = EntitlementEngine.evaluate(
                input(activeSub(), PLAN_BASE, List.of(customerOv), List.of(tenantOv), List.of()));

        assertEquals(55, intValue(r, "devices.total"));
        assertEquals(30, intValue(r, "automations.max_rules"));
    }

    @Test
    @DisplayName("T05 INCREASE adds to current; -1 stays unlimited")
    void t05_increase() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().operation(OverrideOperation.INCREASE)
                        .value(EntitlementValue.num(10)).build()),
                List.of(), List.of()));
        assertEquals(50, intValue(r, "devices.total"));

        Map<String, EntitlementValue> unlimited = Map.of(
                "devices.total", EntitlementValue.num(EntitlementEngine.UNLIMITED));
        EvaluationResult u = EntitlementEngine.evaluate(input(activeSub(), unlimited,
                List.of(ov().operation(OverrideOperation.INCREASE)
                        .value(EntitlementValue.num(10)).build()),
                List.of(), List.of()));
        assertEquals(EntitlementEngine.UNLIMITED, intValue(u, "devices.total"));
    }

    @Test
    @DisplayName("T06 DECREASE clamps at 0 and is a no-op on unlimited (D-16)")
    void t06_decrease() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().operation(OverrideOperation.DECREASE)
                        .value(EntitlementValue.num(100)).build()),
                List.of(), List.of()));
        assertEquals(0, intValue(r, "devices.total"));

        Map<String, EntitlementValue> unlimited = Map.of(
                "devices.total", EntitlementValue.num(EntitlementEngine.UNLIMITED));
        EvaluationResult u = EntitlementEngine.evaluate(input(activeSub(), unlimited,
                List.of(ov().operation(OverrideOperation.DECREASE)
                        .value(EntitlementValue.num(5)).build()),
                List.of(), List.of()));
        assertEquals(EntitlementEngine.UNLIMITED, intValue(u, "devices.total"));
        assertTrue(u.warnings().stream().anyMatch(w -> w.contains("D-16")));
    }

    @Test
    @DisplayName("T07 SET_UNLIMITED and TEMPORARY_GRANT semantics")
    void t07_setUnlimitedAndTemporaryGrant() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().operation(OverrideOperation.SET_UNLIMITED).build()),
                List.of(), List.of()));
        assertEquals(EntitlementEngine.UNLIMITED, intValue(r, "devices.total"));

        EvaluationResult t = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().key("voice.secret_commands")
                        .operation(OverrideOperation.TEMPORARY_GRANT)
                        .value(EntitlementValue.flag(true))
                        .expiresAt(Instant.parse("2026-12-31T00:00:00Z")).build()),
                List.of(), List.of()));
        assertTrue(boolValue(t, "voice.secret_commands"));
    }

    @Test
    @DisplayName("T08 TEMPORARY_GRANT expires lazily at expiresAt, inclusive (D-30)")
    void t08_temporaryGrantExpiry() {
        EntitlementOverride grant = ov().key("voice.secret_commands")
                .operation(OverrideOperation.TEMPORARY_GRANT)
                .value(EntitlementValue.flag(true))
                .expiresAt(NOW)                       // exactly now → already expired
                .build();

        EvaluationResult r = EntitlementEngine.evaluate(
                input(activeSub(), PLAN_BASE, List.of(grant), List.of(), List.of()));
        assertFalse(boolValue(r, "voice.secret_commands"));
    }

    @Test
    @DisplayName("T09 PAST_DUE within grace keeps the plan; beyond grace falls to Free (D-04)")
    void t09_pastDueGrace() {
        EvaluationResult within = EntitlementEngine.evaluate(input(
                sub(SubscriptionStatus.PAST_DUE, null, Instant.parse("2026-12-05T00:00:00Z")),
                PLAN_BASE, List.of(), List.of(), List.of()));
        assertEquals(40, intValue(within, "devices.total"));

        EvaluationResult beyond = EntitlementEngine.evaluate(input(
                sub(SubscriptionStatus.PAST_DUE, null, Instant.parse("2026-11-01T00:00:00Z")),
                PLAN_BASE, List.of(), List.of(), List.of()));
        assertEquals(5, intValue(beyond, "devices.total"));
    }

    @Test
    @DisplayName("T10 CANCELED keeps entitlements until periodEnd, then Free (D-04)")
    void t10_canceledUntilPeriodEnd() {
        EvaluationResult before = EntitlementEngine.evaluate(input(
                sub(SubscriptionStatus.CANCELED, Instant.parse("2026-12-05T00:00:00Z"), null),
                PLAN_BASE, List.of(), List.of(), List.of()));
        assertEquals(40, intValue(before, "devices.total"));

        EvaluationResult after = EntitlementEngine.evaluate(input(
                sub(SubscriptionStatus.CANCELED, Instant.parse("2026-11-01T00:00:00Z"), null),
                PLAN_BASE, List.of(), List.of(), List.of()));
        assertEquals(5, intValue(after, "devices.total"));
    }

    @Test
    @DisplayName("T11 campaign fills untouched keys but never beats an override")
    void t11_campaignVsOverride() {
        // Ported 2026-12-06 for the lift rule (V53): a campaign value now only
        // ever LIFTS a key an override did not touch. The "campaign applied"
        // leg therefore uses a lifting value (20 over the plan's 10); a false
        // gift on a plan-true boolean is covered by T22.
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().key("voice.secret_commands")
                        .operation(OverrideOperation.DISABLE).build()),
                List.of(),
                List.of(enroll().snapshot(Map.of(
                        "voice.secret_commands", EntitlementValue.flag(true),
                        "voice.max_custom_commands", EntitlementValue.num(20))).build())));

        assertFalse(boolValue(r, "voice.secret_commands"));   // override wins
        assertEquals(20, intValue(r, "voice.max_custom_commands"));   // campaign applied
        assertEquals(LineageSource.CAMPAIGN, r.lineage().get("voice.max_custom_commands").source());
    }

    @Test
    @DisplayName("T12 later-granted campaign wins a key collision; expired enrollment ignored (D-13)")
    void t12_campaignOrdering() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(), List.of(),
                List.of(
                        enroll().campaignId(UUID.randomUUID())
                                .grantedAt(Instant.parse("2026-11-01T00:00:00Z"))
                                .snapshot(Map.of("voice.max_custom_commands", EntitlementValue.num(20)))
                                .build(),
                        enroll().campaignId(UUID.randomUUID())
                                .grantedAt(Instant.parse("2026-11-15T00:00:00Z"))
                                .snapshot(Map.of("voice.max_custom_commands", EntitlementValue.num(30)))
                                .build(),
                        enroll().campaignId(UUID.randomUUID())
                                .grantedAt(Instant.parse("2026-10-01T00:00:00Z"))
                                .expiresAt(Instant.parse("2026-10-08T00:00:00Z"))
                                .snapshot(Map.of("voice.max_custom_commands", EntitlementValue.num(99)))
                                .build())));

        assertEquals(30, intValue(r, "voice.max_custom_commands"));
    }

    @Test
    @DisplayName("T13 SUPERSEDED and CANCELED overrides are inert (D-01)")
    void t13_inertStatuses() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(
                        ov().operation(OverrideOperation.REPLACE)
                                .value(EntitlementValue.num(99))
                                .status(OverrideStatus.SUPERSEDED).build(),
                        ov().operation(OverrideOperation.REPLACE)
                                .value(EntitlementValue.num(88))
                                .status(OverrideStatus.CANCELED).build()),
                List.of(), List.of()));

        assertEquals(40, intValue(r, "devices.total"));
    }

    @Test
    @DisplayName("T14 DEPRECATED-plan grandfathering: baseline comes from the pinned version")
    void t14_grandfathering() {
        SubscriptionSnapshot pinned = new SubscriptionSnapshot(
                CUSTOMER, null, "plan_b2c_premium", 1, SubscriptionStatus.ACTIVE, null, null);

        EvaluationResult r = EntitlementEngine.evaluate(
                input(pinned, PLAN_BASE, List.of(), List.of(), List.of()));
        assertEquals(40, intValue(r, "devices.total"));
    }

    @Test
    @DisplayName("T15 withinLimit / isAllowed helpers (fail closed on missing keys)")
    void t15_helpers() {
        EvaluationResult r = EntitlementEngine.evaluate(input());

        assertEquals(new EntitlementEngine.LimitCheck(true, 40),
                EntitlementEngine.withinLimit(r, "devices.total", 39));
        assertEquals(new EntitlementEngine.LimitCheck(false, 40),
                EntitlementEngine.withinLimit(r, "devices.total", 40));
        assertFalse(EntitlementEngine.withinLimit(r, "devices.total", 9999).allowed());

        EvaluationResult u = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().operation(OverrideOperation.SET_UNLIMITED).build()),
                List.of(), List.of()));
        assertEquals(new EntitlementEngine.LimitCheck(true, -1),
                EntitlementEngine.withinLimit(u, "devices.total", 10000));

        assertTrue(EntitlementEngine.isAllowed(r, "voice.custom_commands"));
        assertFalse(EntitlementEngine.isAllowed(r, "voice.secret_commands"));
        assertFalse(EntitlementEngine.isAllowed(r, "does.not.exist"));
    }

    @Test
    @DisplayName("T16 INCREASE on a boolean key is a defensive no-op with a warning")
    void t16_typeMismatch() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().key("voice.custom_commands")
                        .operation(OverrideOperation.INCREASE)
                        .value(EntitlementValue.num(1)).build()),
                List.of(), List.of()));

        assertTrue(boolValue(r, "voice.custom_commands"));   // baseline unchanged
        assertTrue(r.warnings().stream().anyMatch(w -> w.contains("INCREASE")));
    }

    @Test
    @DisplayName("T17 overrides apply even when the subscription fell to Free baseline")
    void t17_overrideOnFreeBaseline() {
        EvaluationResult r = EntitlementEngine.evaluate(input(
                sub(SubscriptionStatus.EXPIRED, null, null), PLAN_BASE,
                List.of(ov().operation(OverrideOperation.REPLACE)
                        .value(EntitlementValue.num(12)).build()),
                List.of(), List.of()));

        assertEquals(12, intValue(r, "devices.total"));
        assertEquals(LineageSource.OVERRIDE, r.lineage().get("devices.total").source());
    }

    @Test
    @DisplayName("T18 future-dated override is not yet effective")
    void t18_futureOverride() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(ov().startsAt(Instant.parse("2026-12-01T00:00:00Z"))
                        .operation(OverrideOperation.REPLACE)
                        .value(EntitlementValue.num(99)).build()),
                List.of(), List.of()));

        assertEquals(40, intValue(r, "devices.total"));
    }

    @Test
    @DisplayName("T19 PAUSED falls to the Free baseline (D-04)")
    void t19_paused() {
        EvaluationResult r = EntitlementEngine.evaluate(input(
                sub(SubscriptionStatus.PAUSED, null, null),
                PLAN_BASE, List.of(), List.of(), List.of()));

        assertEquals(5, intValue(r, "devices.total"));
        assertEquals(LineageSource.FREE_FALLBACK, r.lineage().get("devices.total").source());
    }

    @Test
    @DisplayName("T20 full stack: baseline + overrides + campaign compose on distinct keys")
    void t20_fullStack() {
        EvaluationResult r = EntitlementEngine.evaluate(input(
                sub(SubscriptionStatus.PAST_DUE, null, Instant.parse("2026-12-01T00:00:00Z")),
                PLAN_BASE,
                List.of(
                        ov().key("devices.total").operation(OverrideOperation.INCREASE)
                                .value(EntitlementValue.num(5)).reason("loyalty apology").build(),
                        ov().key("voice.custom_commands").operation(OverrideOperation.DISABLE)
                                .reason("abuse case #123").build()),
                List.of(),
                List.of(enroll().snapshot(Map.of(
                        "voice.secret_commands", EntitlementValue.flag(true),
                        "automations.max_rules", EntitlementValue.num(25))).build())));

        assertEquals(45, intValue(r, "devices.total"));
        assertFalse(boolValue(r, "voice.custom_commands"));
        assertTrue(boolValue(r, "voice.secret_commands"));
        assertEquals(25, intValue(r, "automations.max_rules"));
        assertEquals("loyalty apology", r.lineage().get("devices.total").reason());
        assertEquals(LineageSource.CAMPAIGN, r.lineage().get("voice.secret_commands").source());
    }

    // ── quota conformance (V53): a giveaway only ever lifts ───────────────────

    @Test
    @DisplayName("T21 a gift smaller than the plan changes nothing — value AND lineage stay PLAN")
    void t21_giftNeverReduces() {
        // Premium has 40 devices; a "10 devices" giveaway must not take 30 away.
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(), List.of(),
                List.of(enroll().snapshot(Map.of(
                        "devices.total", EntitlementValue.num(10),
                        "automations.max_rules", EntitlementValue.num(20))).build())));

        assertEquals(40, intValue(r, "devices.total"));
        assertEquals(LineageSource.PLAN, r.lineage().get("devices.total").source());
        // Equal-to-plan gifts are also no-ops: the plan value and lineage stand.
        assertEquals(20, intValue(r, "automations.max_rules"));
        assertEquals(LineageSource.PLAN, r.lineage().get("automations.max_rules").source());
    }

    @Test
    @DisplayName("T22 a gift can enable a plan-off boolean but never disable a plan-on one")
    void t22_giftBooleansOnlyLift() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(), List.of(),
                // plan false → the true gift lifts it; plan true → the false gift is a no-op
                List.of(enroll().snapshot(Map.of(
                        "voice.secret_commands", EntitlementValue.flag(true),
                        "voice.custom_commands", EntitlementValue.flag(false))).build())));

        assertTrue(boolValue(r, "voice.secret_commands"));
        assertEquals(LineageSource.CAMPAIGN, r.lineage().get("voice.secret_commands").source());
        assertTrue(boolValue(r, "voice.custom_commands"));
        assertEquals(LineageSource.PLAN, r.lineage().get("voice.custom_commands").source());
    }

    @Test
    @DisplayName("T23 a gift on a key the plan does not define grants it (the Free-customer case)")
    void t23_giftGrantsUndefinedKey() {
        EvaluationResult r = EntitlementEngine.evaluate(input(activeSub(), PLAN_BASE,
                List.of(), List.of(),
                List.of(enroll().snapshot(Map.of(
                        "energy.basic_monitoring", EntitlementValue.flag(true))).build())));

        assertTrue(boolValue(r, "energy.basic_monitoring"));
        assertEquals(LineageSource.CAMPAIGN, r.lineage().get("energy.basic_monitoring").source());
    }
}
