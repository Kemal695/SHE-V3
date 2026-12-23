package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowMapper;
import org.springframework.mock.env.MockEnvironment;
import et.she.v3.security.TenantContextInterceptor;

import java.time.Instant;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * Quota conformance sweep (V53, 2026-12-06): the grace clock, the lock
 * ordering (non-keepers first, newest first), the auto-release and the keeper
 * validation — the state machine that brings EXISTING resources back in line
 * with the plan without deleting anything.
 *
 * <p>Same JdbcTemplate-stub idiom as {@code CampaignServiceTest}: reads are
 * answered by inspecting the SQL, so a test states intent ("7 devices, limit
 * 5, grace already elapsed") instead of stubbing every overload.
 */
class QuotaSweepServiceTest {

    private static final UUID CUSTOMER = UUID.randomUUID();
    private static final UUID TENANT = UUID.randomUUID();

    private final JdbcTemplate jdbc = mock(JdbcTemplate.class);
    private final EntitlementService entitlements = mock(EntitlementService.class);
    private final MockEnvironment env = new MockEnvironment();

    private QuotaSweepService svc() {
        return new QuotaSweepService(jdbc, entitlements,
                mock(TenantContextInterceptor.class), env);
    }

    // ── fixtures ───────────────────────────────────────────────────────────────

    private static final Instant T0 = Instant.parse("2026-12-06T10:00:00Z");

    private void givenTenant() {
        when(jdbc.queryForObject(contains("FROM users"), eq(UUID.class), eq(CUSTOMER)))
                .thenReturn(TENANT);
    }

    /** Resource rows for one key. */
    private void givenRows(String key, List<QuotaSweepService.ResourceRow> rows) {
        when(jdbc.query(contains(MARKERS.get(key)), any(RowMapper.class), any(Object[].class)))
                .thenAnswer(inv -> rows);
    }

    private static final Map<String, String> MARKERS = Map.of(
            "devices.total", "FROM node_devices",
            "scenes.max_scenes", "FROM scenes",
            "automations.max_rules", "FROM automations",
            "members.max_members", "FROM home_members",
            "homes.max_homes", "FROM homes h");

    private void givenState(String key, QuotaSweepService.StateRow state) {
        when(jdbc.query(contains("FROM quota_states"), any(RowMapper.class), any(Object[].class)))
                .thenAnswer(inv -> state == null ? List.of() : List.of(state));
    }

    /** Effective entitlements: devices capped at 5, scenes unlimited, rest 0. */
    private void givenEffective(Map<String, EntitlementValue> effective) {
        when(entitlements.evaluate(CUSTOMER)).thenReturn(new EvaluationResult(
                CUSTOMER, effective, Map.of(), T0, List.of(), false));
    }

    private static QuotaSweepService.ResourceRow row(UUID id, boolean locked, boolean keeper,
                                                     Instant created) {
        return new QuotaSweepService.ResourceRow(id, "r-" + id, locked, false, keeper, created);
    }

    private static Map<String, EntitlementValue> devices(int limit) {
        Map<String, EntitlementValue> m = new LinkedHashMap<>();
        m.put("devices.total", limit < 0 ? EntitlementValue.num(-1) : EntitlementValue.num(limit));
        return m;
    }

    /** All keys except devices map to an empty resource list (the stub default). */
    private void givenOtherKeysEmpty() {
        for (Map.Entry<String, String> e : MARKERS.entrySet()) {
            if (!"devices.total".equals(e.getKey())) {
                when(jdbc.query(contains(e.getValue()), any(RowMapper.class), any(Object[].class)))
                        .thenAnswer(inv -> List.of());
            }
        }
    }

    // ── mode / config ──────────────────────────────────────────────────────────

    @Test
    @DisplayName("mode off: the sweep is a no-op — not even a read")
    void offModeIsNoOp() {
        env.setProperty("ent.check.sweep.mode", "off");
        givenTenant();

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        assertTrue(out.isEmpty());
        verify(jdbc, never()).query(anyString(), any(RowMapper.class), any(Object[].class));
    }

    @Test
    @DisplayName("an unknown mode refuses to fail open (D-07 idiom)")
    void unknownModeFailsClosed() {
        env.setProperty("ent.check.sweep.mode", "enchorce");
        givenTenant();
        assertThrows(IllegalStateException.class, () -> svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED"));
    }

    // ── grace clock ────────────────────────────────────────────────────────────

    @Test
    @DisplayName("first sight of over-quota starts the grace clock, locks nothing")
    void firstOverQuotaStartsGrace() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        givenRows("devices.total", List.of(
                row(UUID.randomUUID(), false, false, T0.minusSeconds(100)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(200)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(300)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(400)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(500)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(600)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(700))));
        // Call 1 (before the insert): no state row. Call 2 (after): the row
        // the sweep just stamped — the mock cannot see the INSERT itself.
        // The grace window must still be OPEN against the wall clock the sweep
        // reads (Instant.now()). Anchoring it to the fixed T0 + 14 days made
        // this test pass only until 2026-12-20 and then report ENFORCED.
        when(jdbc.query(contains("FROM quota_states"), any(RowMapper.class), any(Object[].class)))
                .thenReturn(List.of())
                .thenReturn(List.of(new QuotaSweepService.StateRow(
                        T0, Instant.now().plusSeconds(3600), "GRACE")));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("GRACE", devices.state());
        assertEquals(0, devices.lockedNow());
        verify(jdbc).update(contains("INSERT INTO quota_states"), any(Object[].class));
        verify(jdbc, never()).update(contains("INSERT INTO quota_locks"), any(Object[].class));
    }

    @Test
    @DisplayName("grace elapsed + enforce: locks the excess, marks ENFORCED")
    void graceElapsedLocksExcess() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        // 7 devices, none locked → 2 must lock (the two newest).
        UUID newest = UUID.randomUUID();
        UUID secondNewest = UUID.randomUUID();
        givenRows("devices.total", List.of(
                row(UUID.randomUUID(), false, false, T0.minusSeconds(700)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(600)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(500)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(400)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(300)),
                row(secondNewest, false, false, T0.minusSeconds(200)),
                row(newest, false, false, T0.minusSeconds(100))));
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(20L * 24 * 3600), T0.minusSeconds(6L * 24 * 3600), "GRACE"));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        assertEquals("ENFORCED", outcome(out, "devices.total").state());
        assertEquals(2, outcome(out, "devices.total").lockedNow());
        // Lock order is newest first: the newest device locks before the second newest.
        var inOrder = org.mockito.Mockito.inOrder(jdbc);
        inOrder.verify(jdbc).update(contains("INSERT INTO quota_locks"),
                any(), any(), eq("devices.total"), eq("device"), eq(newest), eq("GRACE_EXPIRED"));
        inOrder.verify(jdbc).update(contains("INSERT INTO quota_locks"),
                any(), any(), eq("devices.total"), eq("device"), eq(secondNewest), eq("GRACE_EXPIRED"));
        verify(jdbc).update(contains("UPDATE quota_states SET state = 'ENFORCED'"),
                eq(CUSTOMER), eq("devices.total"));
    }

    @Test
    @DisplayName("grace elapsed + shadow: logs what would lock, writes nothing")
    void shadowNeverLocks() {
        env.setProperty("ent.check.sweep.mode", "shadow");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        givenRows("devices.total", List.of(
                row(UUID.randomUUID(), false, false, T0.minusSeconds(600)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(500)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(400)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(300)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(200)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(100))));
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(20L * 24 * 3600), T0.minusSeconds(6L * 24 * 3600), "GRACE"));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        assertEquals("GRACE", outcome(out, "devices.total").state());
        verify(jdbc, never()).update(contains("INSERT INTO quota_locks"), any(Object[].class));
        verify(jdbc, never()).update(contains("UPDATE quota_states"), any(Object[].class));
    }

    // ── lock ordering ──────────────────────────────────────────────────────────

    @Test
    @DisplayName("lock order: non-keepers first, newest first — keepers survive")
    void keepersSurvive() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(2));
        UUID keeperNew = UUID.randomUUID();      // a NEW keeper must still win over an OLD non-keeper
        UUID oldNonKeeper = UUID.randomUUID();
        UUID newNonKeeper = UUID.randomUUID();
        givenRows("devices.total", List.of(
                row(UUID.randomUUID(), false, true, T0.minusSeconds(900)),   // keeper (oldest anyway)
                row(keeperNew, false, true, T0.minusSeconds(100)),           // keeper, newest of all
                row(oldNonKeeper, false, false, T0.minusSeconds(800)),
                row(newNonKeeper, false, false, T0.minusSeconds(700))));
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(20L * 24 * 3600), T0.minusSeconds(6L * 24 * 3600), "GRACE"));

        svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        // Exactly the two non-keepers lock, newest first; no keeper is touched.
        var inOrder = org.mockito.Mockito.inOrder(jdbc);
        inOrder.verify(jdbc).update(contains("INSERT INTO quota_locks"),
                any(), any(), eq("devices.total"), eq("device"), eq(newNonKeeper), eq("GRACE_EXPIRED"));
        inOrder.verify(jdbc).update(contains("INSERT INTO quota_locks"),
                any(), any(), eq("devices.total"), eq("device"), eq(oldNonKeeper), eq("GRACE_EXPIRED"));
        verify(jdbc, org.mockito.Mockito.times(2))
                .update(contains("INSERT INTO quota_locks"), any(Object[].class));
    }

    // ── auto-release ───────────────────────────────────────────────────────────

    @Test
    @DisplayName("back within the limit: locks and state are released automatically")
    void autoReleaseWhenWithin() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        // The customer upgraded from a 3-device plan: 2 of their 5 devices are
        // still paused. 5 total now FITS a limit of 5, so both locks must go.
        List<QuotaSweepService.ResourceRow> rows = new ArrayList<>();
        for (int i = 0; i < 3; i++) {
            rows.add(row(UUID.randomUUID(), false, false, T0.minusSeconds(100 + i)));
        }
        for (int i = 0; i < 2; i++) {
            rows.add(row(UUID.randomUUID(), true, false, T0.minusSeconds(1000 + i)));
        }
        givenRows("devices.total", rows);
        when(jdbc.update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total")))
                .thenReturn(2);

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("WITHIN", devices.state());
        assertEquals(2, devices.released());
        verify(jdbc).update(contains("DELETE FROM quota_states"), eq(CUSTOMER), eq("devices.total"));
    }

    @Test
    @DisplayName("stale keepers from a smaller plan do not hold locks after an upgrade")
    void staleKeepersReleaseOnUpgrade() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(100));
        // The reported bug: 28 devices, 11 chosen as keepers on an earlier
        // smaller plan, the other 17 locked. Premium allows 100 — every lock
        // must release even though the keeper whitelist is still present.
        List<QuotaSweepService.ResourceRow> rows = new ArrayList<>();
        for (int i = 0; i < 11; i++) {
            rows.add(row(UUID.randomUUID(), false, true, T0.minusSeconds(100 + i)));
        }
        for (int i = 0; i < 17; i++) {
            rows.add(row(UUID.randomUUID(), true, false, T0.minusSeconds(1000 + i)));
        }
        givenRows("devices.total", rows);
        when(jdbc.update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total")))
                .thenReturn(17);
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(20L * 24 * 3600), T0.minusSeconds(6L * 24 * 3600), "ENFORCED"));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "PLAN_CHANGE");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("WITHIN", devices.state());
        assertEquals(17, devices.released());
        verify(jdbc).update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total"));
        verify(jdbc).update(contains("DELETE FROM quota_states"), eq(CUSTOMER), eq("devices.total"));
        verify(jdbc, never()).update(contains("INSERT INTO quota_locks"), any(Object[].class));
    }

    @Test
    @DisplayName("over the limit, keepers still act as an exact whitelist")
    void keepersWhitelistWhileOverLimit() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(15));
        // 28 devices on a 15-device plan with 7 keepers: 7 active, 21 paused.
        List<QuotaSweepService.ResourceRow> rows = new ArrayList<>();
        for (int i = 0; i < 7; i++) {
            rows.add(row(UUID.randomUUID(), false, true, T0.minusSeconds(100 + i)));
        }
        for (int i = 0; i < 21; i++) {
            rows.add(row(UUID.randomUUID(), true, false, T0.minusSeconds(1000 + i)));
        }
        givenRows("devices.total", rows);
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(20L * 24 * 3600), T0.minusSeconds(6L * 24 * 3600), "ENFORCED"));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("ENFORCED", devices.state());
        assertEquals(0, devices.released());
        assertEquals(0, devices.lockedNow());
        verify(jdbc, never()).update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total"));
        verify(jdbc, never()).update(contains("INSERT INTO quota_locks"), any(Object[].class));
    }

    // ── V3.4 review H5: the sweep must not release its own locks ──────────────

    @Test
    @DisplayName("H5 regression: already paused down to the limit — locks are HELD, not released")
    void secondPassHoldsLocks() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        // 28 total, 23 locked by the first pass → active = 5 = limit.
        List<QuotaSweepService.ResourceRow> rows = new ArrayList<>();
        for (int i = 0; i < 5; i++) {
            rows.add(row(UUID.randomUUID(), false, false, T0.minusSeconds(100 + i)));
        }
        for (int i = 0; i < 23; i++) {
            rows.add(row(UUID.randomUUID(), true, false, T0.minusSeconds(1000 + i)));
        }
        givenRows("devices.total", rows);
        // The first pass already marked the key ENFORCED; grace has elapsed.
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(20L * 24 * 3600), T0.minusSeconds(6L * 24 * 3600), "ENFORCED"));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("ENFORCED", devices.state());
        assertEquals(0, devices.released());
        // No release, no fresh grace state, no re-lock — the second pass is a no-op.
        // Scoped to devices.total: the other keys have no cap and legitimately
        // release their own (empty) lock sets.
        verify(jdbc, org.mockito.Mockito.never())
                .update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total"));
        verify(jdbc, org.mockito.Mockito.never())
                .update(contains("INSERT INTO quota_states"), any(Object[].class));
        verify(jdbc, org.mockito.Mockito.never())
                .update(contains("INSERT INTO quota_locks"), any(Object[].class));
    }

    @Test
    @DisplayName("plan raised but still over quota: release only the surplus locks")
    void partialUpgradeReleasesOnlySurplusLocks() {
        // Regression (2026-12-09): a Basic upgrade on 28 devices with 23 locks
        // left everything paused. 28 - 15 = 13 must stay locked, so 10 come back.
        env.setProperty("ent.check.sweep.mode", "enforce");
        env.setProperty("ent.quota.grace-days", "0");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(15));
        List<QuotaSweepService.ResourceRow> rows = new ArrayList<>();
        for (int i = 0; i < 5; i++) {
            rows.add(row(UUID.randomUUID(), false, false, T0.minusSeconds(100 + i)));
        }
        for (int i = 0; i < 23; i++) {
            rows.add(row(UUID.randomUUID(), true, false, T0.minusSeconds(1000 + i)));
        }
        givenRows("devices.total", rows);
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(30L * 24 * 3600), T0.minusSeconds(16L * 24 * 3600), "ENFORCED"));
        when(jdbc.update(contains("DELETE FROM quota_locks"), any(Object[].class)))
                .thenReturn(10);

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "PLAN_CHANGE");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("ENFORCED", devices.state());
        assertEquals(10, devices.released(), "23 locked - 13 target = 10 must be released");
        assertEquals(0, devices.lockedNow(), "no new locks needed on an upgrade");
        org.mockito.ArgumentCaptor<Object[]> params =
                org.mockito.ArgumentCaptor.forClass(Object[].class);
        verify(jdbc).update(contains("resource_id IN"), params.capture());
        assertEquals(12, params.getValue().length, "customer + key + 10 lock ids");
        verify(jdbc).update(contains("UPDATE quota_states SET state = 'ENFORCED'"),
                any(Object[].class));
    }

    @Test
    @DisplayName("still over the limit with the excess already paused: locks are KEPT, not released")
    void overQuotaStaysLockedInsteadOfFlapping() {
        // Regression (2026-12-08): the release test used to be `active <= limit`,
        // where active = total - locked. Locking a resource therefore dropped it
        // out of `active`, making the very next sweep believe the customer was
        // back within their plan and delete every lock it had just written — so
        // the excess flapped paused/enabled on every pass and never stayed off.
        env.setProperty("ent.check.sweep.mode", "enforce");
        env.setProperty("ent.quota.grace-days", "0");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        // 28 devices on a 5-device plan, 23 of them already paused.
        List<QuotaSweepService.ResourceRow> rows = new ArrayList<>();
        for (int i = 0; i < 5; i++) {
            rows.add(row(UUID.randomUUID(), false, false, T0.minusSeconds(100 + i)));
        }
        for (int i = 0; i < 23; i++) {
            rows.add(row(UUID.randomUUID(), true, false, T0.minusSeconds(1000 + i)));
        }
        givenRows("devices.total", rows);
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(30L * 24 * 3600), T0.minusSeconds(16L * 24 * 3600), "ENFORCED"));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("ENFORCED", devices.state());
        assertEquals(0, devices.released(), "must not release the locks it depends on");
        assertEquals(0, devices.lockedNow(), "already conformant — nothing more to lock");
        verify(jdbc, never())
                .update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total"));
    }

    @Test
    @DisplayName("over quota with the excess NOT yet paused: exactly total-limit get locked")
    void overQuotaLocksTheExactExcess() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        env.setProperty("ent.quota.grace-days", "0");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        List<QuotaSweepService.ResourceRow> rows = new ArrayList<>();
        for (int i = 0; i < 7; i++) {
            rows.add(row(UUID.randomUUID(), false, false, T0.minusSeconds(100 + i)));
        }
        givenRows("devices.total", rows);
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(30L * 24 * 3600), T0.minusSeconds(16L * 24 * 3600), "ENFORCED"));

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        QuotaSweepService.SweepOutcome devices = outcome(out, "devices.total");
        assertEquals("ENFORCED", devices.state());
        assertEquals(2, devices.lockedNow(), "7 total - 5 allowed = 2");
        verify(jdbc, org.mockito.Mockito.times(2))
                .update(contains("INSERT INTO quota_locks"), any(Object[].class));
    }

    @Test
    @DisplayName("unlimited key: conformance is not a concept — anything locked is released")
    void unlimitedKeyReleases() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(-1));
        givenRows("devices.total", List.of(row(UUID.randomUUID(), true, false, T0.minusSeconds(50))));
        when(jdbc.update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total")))
                .thenReturn(1);

        List<QuotaSweepService.SweepOutcome> out = svc().sweepCustomer(CUSTOMER, "GRACE_EXPIRED");

        assertEquals("WITHIN", outcome(out, "devices.total").state());
        assertEquals(1, outcome(out, "devices.total").released());
    }

    // ── keepers (the customer's choice) ────────────────────────────────────────

    @Test
    @DisplayName("setKeepers rejects ids that are not the customer's resources")
    void setKeepersRejectsForeignIds() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        givenRows("devices.total", List.of(row(UUID.randomUUID(), false, false, T0)));
        givenState("devices.total", null);

        SheException ex = assertThrows(SheException.class, () -> svc()
                .setKeepers(CUSTOMER, "devices.total", List.of(UUID.randomUUID())));
        assertEquals(422, ex.getHttpStatus());
        assertEquals("UNKNOWN_RESOURCE", ex.getCode());
    }

    @Test
    @DisplayName("setKeepers rejects more keepers than the plan allows")
    void setKeepersRejectsTooMany() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(2));
        UUID a = UUID.randomUUID();
        UUID b = UUID.randomUUID();
        UUID c = UUID.randomUUID();
        givenRows("devices.total", List.of(row(a, false, false, T0),
                row(b, false, false, T0), row(c, false, false, T0)));
        givenState("devices.total", null);

        SheException ex = assertThrows(SheException.class, () ->
                svc().setKeepers(CUSTOMER, "devices.total", List.of(a, b, c)));
        assertEquals("TOO_MANY_KEEPERS", ex.getCode());
    }

    @Test
    @DisplayName("setKeepers on a non-countable key is a 422, not a silent ignore")
    void setKeepersRejectsNonCountableKey() {
        SheException ex = assertThrows(SheException.class, () ->
                svc().setKeepers(CUSTOMER, "voice.wake_word", List.of()));
        assertEquals("UNKNOWN_QUOTA_KEY", ex.getCode());
    }

    @Test
    @DisplayName("keeper change realigns locks immediately when the key is ENFORCED")
    void keeperChangeRealignsLocks() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(1));
        UUID keeper = UUID.randomUUID();
        UUID other = UUID.randomUUID();
        // Call 1 (keyStatus, before the change): the keeper-to-be is the one
        // currently locked. Call 2 (after DELETE locks + INSERT keeper): both
        // unlocked, keeper flagged. Call 3 (final status): the non-keeper is
        // the one locked — the realignment the customer asked for.
        when(jdbc.query(contains("FROM node_devices"), any(RowMapper.class), any(Object[].class)))
                .thenReturn(List.of(
                        row(keeper, true, false, T0.minusSeconds(900)),
                        row(other, false, false, T0.minusSeconds(100))))
                .thenReturn(List.of(
                        row(keeper, false, true, T0.minusSeconds(900)),
                        row(other, false, false, T0.minusSeconds(100))))
                .thenReturn(List.of(
                        row(keeper, false, true, T0.minusSeconds(900)),
                        row(other, true, false, T0.minusSeconds(100))));
        givenState("devices.total", new QuotaSweepService.StateRow(
                T0.minusSeconds(20L * 24 * 3600), T0.minusSeconds(6L * 24 * 3600), "ENFORCED"));

        QuotaSweepService.KeyStatus ks =
                svc().setKeepers(CUSTOMER, "devices.total", List.of(keeper));

        // The old lock is dropped, and the sweep re-locks the NON-keeper.
        verify(jdbc).update(contains("DELETE FROM quota_locks"), eq(CUSTOMER), eq("devices.total"));
        verify(jdbc).update(contains("INSERT INTO quota_locks"),
                any(), any(), eq("devices.total"), eq("device"), eq(other), eq("KEEPER_CHANGE"));
        assertEquals(1, ks.active());
        assertEquals(1, ks.locked());
    }

    // ── status ─────────────────────────────────────────────────────────────────

    @Test
    @DisplayName("status reports over-quota with a projected grace window before the first sweep")
    void statusProjectsGraceWindow() {
        env.setProperty("ent.check.sweep.mode", "enforce");
        givenTenant();
        givenOtherKeysEmpty();
        givenEffective(devices(5));
        givenRows("devices.total", List.of(
                row(UUID.randomUUID(), false, false, T0.minusSeconds(700)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(600)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(500)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(400)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(300)),
                row(UUID.randomUUID(), false, false, T0.minusSeconds(200))));
        givenState("devices.total", null);

        QuotaSweepService.QuotaSnapshot snapshot = svc().status(CUSTOMER);

        assertTrue(snapshot.overLimit());
        QuotaSweepService.KeyStatus devices = key(snapshot, "devices.total");
        assertEquals(5, devices.limit());
        assertEquals(6, devices.total());
        assertEquals(6, devices.active());
        assertEquals(1, devices.overBy());
        assertEquals("GRACE", devices.state());
        assertTrue(devices.graceUntil() != null, "projected grace window is shown");
    }

    // ── helpers ────────────────────────────────────────────────────────────────

    private static QuotaSweepService.SweepOutcome outcome(
            List<QuotaSweepService.SweepOutcome> out, String key) {
        return out.stream().filter(o -> o.key().equals(key)).findFirst().orElseThrow();
    }

    private static QuotaSweepService.KeyStatus key(
            QuotaSweepService.QuotaSnapshot s, String key) {
        return s.keys().stream().filter(k -> k.key().equals(key)).findFirst().orElseThrow();
    }
}
