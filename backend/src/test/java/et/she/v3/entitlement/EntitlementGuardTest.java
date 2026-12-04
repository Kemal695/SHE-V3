package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import io.micrometer.core.instrument.simple.SimpleMeterRegistry;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.mock.env.MockEnvironment;
import org.springframework.transaction.support.TransactionSynchronizationManager;

import java.util.Map;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;
import static org.assertj.core.api.Assertions.assertThatCode;
import static org.assertj.core.api.Assertions.assertThatThrownBy;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * SEC-06 — the unit contract of the enforcement seam, pinned at the moment all
 * seven points graduated to ENFORCE (product decision 2026-12-04).
 *
 * <p>The guard is the ONLY place a rollout lever exists, so its mode parsing,
 * fail-closed behaviour and both denial shapes (quota vs feature) are the
 * contract every enforcement point depends on. These tests run without a
 * database: {@link EntitlementService} and {@link UsageResolver} are mocked,
 * the advisory-lock transaction requirement is simulated with
 * {@link TransactionSynchronizationManager#setActualTransactionActive(boolean)}.
 */
class EntitlementGuardTest {

    private static final UUID CUSTOMER = UUID.fromString("11111111-1111-1111-1111-111111111111");
    private static final UUID HOME = UUID.fromString("22222222-2222-2222-2222-222222222222");

    private EntitlementService entitlements;
    private UsageResolver usage;
    private JdbcTemplate jdbc;
    private MockEnvironment env;
    private EntitlementGuard guard;

    @BeforeEach
    void setUp() {
        entitlements = mock(EntitlementService.class);
        usage = mock(UsageResolver.class);
        jdbc = mock(JdbcTemplate.class);
        env = new MockEnvironment();
        guard = new EntitlementGuard(entitlements, usage, jdbc, env, new SimpleMeterRegistry());
        // enforce mode's advisory lock requires an active transaction; the unit
        // test simulates one (integration tests exercise the real thing).
        TransactionSynchronizationManager.setActualTransactionActive(true);
        when(jdbc.queryForObject(anyString(), eq(UUID.class), any()))
                .thenReturn(CUSTOMER);                       // ownerOf(home)
    }

    @AfterEach
    void tearDown() {
        TransactionSynchronizationManager.setActualTransactionActive(false);
    }

    // ── modeFor: parsing + fail-closed (the SEC-06 regression) ───────────────

    @Test
    @DisplayName("modeFor accepts off | shadow | enforce, case-insensitive with whitespace")
    void modeParsing() {
        env.setProperty("ent.check.devices.mode", " enforce ");
        assertThat(guard.modeFor("devices")).isEqualTo(EntitlementGuard.Mode.ENFORCE);
        env.setProperty("ent.check.devices.mode", "SHADOW");
        assertThat(guard.modeFor("devices")).isEqualTo(EntitlementGuard.Mode.SHADOW);
        env.setProperty("ent.check.devices.mode", "off");
        assertThat(guard.modeFor("devices")).isEqualTo(EntitlementGuard.Mode.OFF);
    }

    @Test
    @DisplayName("unknown mode throws — a typo can never fail open to OFF")
    void unknownModeFailsClosed() {
        env.setProperty("ent.check.devices.mode", "enchorce");
        assertThatThrownBy(() -> guard.modeFor("devices"))
                .isInstanceOf(IllegalStateException.class)
                .hasMessageContaining("enchorce")
                .hasMessageContaining("refusing to fail open");
    }

    @Test
    @DisplayName("unset mode defaults to off (the legacy lever), never to a guess")
    void unsetModeIsOff() {
        assertThat(guard.modeFor("scenes")).isEqualTo(EntitlementGuard.Mode.OFF);
    }

    // ── assertWithinQuota: the quota denial ──────────────────────────────────

    @Test
    @DisplayName("enforce + over quota -> 403 ENTITLEMENT_LOCKED with key/limit/used/lockedReason")
    void enforceQuotaDenial() {
        env.setProperty("ent.check.devices.mode", "enforce");
        when(entitlements.check(CUSTOMER, "devices.total", 5)).thenReturn(deniedQuota());

        assertThatThrownBy(() -> guard.assertWithinQuota(CUSTOMER, "devices", "devices.total", 5))
                .isInstanceOf(SheException.class)
                .satisfies(e -> {
                    SheException she = (SheException) e;
                    assertThat(she.getCode()).isEqualTo("ENTITLEMENT_LOCKED");
                    assertThat(she.getHttpStatus()).isEqualTo(403);
                    assertThat(she.getDetails())
                            .containsEntry("key", "devices.total")
                            .containsEntry("limit", 5)
                            .containsEntry("used", 5)
                            .containsEntry("lockedReason", "LIMIT_REACHED")
                            .containsKey("upsellHint");
                });
        // the advisory lock serialises concurrent claims in enforce mode
        verify(jdbc).query(anyString(), any(org.springframework.jdbc.core.RowCallbackHandler.class),
                eq("ent:cust:" + CUSTOMER));
    }

    @Test
    @DisplayName("enforce + within quota -> no throw, lock still taken")
    void enforceQuotaAllowed() {
        env.setProperty("ent.check.devices.mode", "enforce");
        when(entitlements.check(CUSTOMER, "devices.total", 3)).thenReturn(allowedQuota());

        assertThatCode(() -> guard.assertWithinQuota(CUSTOMER, "devices", "devices.total", 3))
                .doesNotThrowAnyException();
    }

    @Test
    @DisplayName("enforce outside a transaction refuses to run — a lock that protects nothing is worse than none")
    void enforceRequiresTransaction() {
        TransactionSynchronizationManager.setActualTransactionActive(false);
        env.setProperty("ent.check.devices.mode", "enforce");
        when(entitlements.check(CUSTOMER, "devices.total", null)).thenReturn(allowedQuota());

        assertThatThrownBy(() -> guard.assertWithinQuota(CUSTOMER, "devices", "devices.total"))
                .isInstanceOf(IllegalStateException.class)
                .hasMessageContaining("inside a transaction");
    }

    @Test
    @DisplayName("shadow + over quota -> logged, counted, ALLOWED (the diff-rate probe)")
    void shadowNeverBlocks() {
        env.setProperty("ent.check.devices.mode", "shadow");
        when(entitlements.check(CUSTOMER, "devices.total", 5)).thenReturn(deniedQuota());

        assertThatCode(() -> guard.assertWithinQuota(CUSTOMER, "devices", "devices.total", 5))
                .doesNotThrowAnyException();
        verify(jdbc, never()).query(anyString(),
                any(org.springframework.jdbc.core.RowCallbackHandler.class), anyString());
    }

    @Test
    @DisplayName("off -> the engine is not consulted at all (no query cost on the hot path)")
    void offSkipsEngine() {
        env.setProperty("ent.check.devices.mode", "off");
        assertThatCode(() -> guard.assertWithinQuota(CUSTOMER, "devices", "devices.total"))
                .doesNotThrowAnyException();
        verify(entitlements, never()).check(any(), anyString(), any());
    }

    // ── assertFeatureForHome: the tier denial ────────────────────────────────

    @Test
    @DisplayName("enforce + feature not in plan -> 403 'does not include', owner's plan is charged")
    void enforceFeatureDenial() {
        env.setProperty("ent.check.energy.mode", "enforce");
        when(entitlements.check(CUSTOMER, "energy.basic_monitoring", 0))
                .thenReturn(deniedFeature());

        assertThatThrownBy(() ->
                guard.assertFeatureForHome(HOME, "energy", "energy.basic_monitoring"))
                .isInstanceOf(SheException.class)
                .satisfies(e -> {
                    SheException she = (SheException) e;
                    assertThat(she.getCode()).isEqualTo("ENTITLEMENT_LOCKED");
                    assertThat(she.getHttpStatus()).isEqualTo(403);
                    assertThat(she.getMessage()).contains("does not include");
                });
        // the quota belongs to the home OWNER, not whoever pressed the button
        verify(entitlements).check(CUSTOMER, "energy.basic_monitoring", 0);
    }

    @Test
    @DisplayName("shadow + feature not in plan -> allowed, counted as a shadow denial")
    void shadowFeatureAllows() {
        env.setProperty("ent.check.energy.mode", "shadow");
        when(entitlements.check(CUSTOMER, "energy.basic_monitoring", 0))
                .thenReturn(deniedFeature());

        assertThatCode(() ->
                guard.assertFeatureForHome(HOME, "energy", "energy.basic_monitoring"))
                .doesNotThrowAnyException();
    }

    @Test
    @DisplayName("feature gate for a home with no owner on record -> nothing to charge, allowed")
    void noOwnerIsAllowed() {
        env.setProperty("ent.check.energy.mode", "enforce");
        when(jdbc.queryForObject(anyString(), eq(UUID.class), any())).thenReturn(null);

        assertThatCode(() ->
                guard.assertFeatureForHome(HOME, "energy", "energy.basic_monitoring"))
                .doesNotThrowAnyException();
        verify(entitlements, never()).check(any(), anyString(), any());
    }

    // ── clampToEntitlement: the silent narrowing ─────────────────────────────

    @Test
    @DisplayName("clamp narrows a requested window to the plan's retention days")
    void clampNarrows() {
        env.setProperty("ent.check.energy.mode", "enforce");
        var effective = Map.of("energy.history_days", (EntitlementValue) EntitlementValue.num(7));
        when(entitlements.evaluate(CUSTOMER)).thenReturn(
                new EvaluationResult(CUSTOMER, effective, Map.of(),
                        java.time.Instant.now(), java.util.List.of(), false));

        assertThat(guard.clampToEntitlement(HOME, "energy", "energy.history_days", 365))
                .isEqualTo(7);
        // never a denial: clamping must not be the reason a request fails
        assertThat(guard.clampToEntitlement(HOME, "energy", "energy.history_days", 3))
                .isEqualTo(3);
    }

    @Test
    @DisplayName("clamp with unlimited (-1) or absent key returns the request unchanged")
    void clampUnlimitedAndAbsent() {
        env.setProperty("ent.check.energy.mode", "enforce");
        var effective = Map.of(
                "energy.history_days", (EntitlementValue) EntitlementValue.num(-1));
        when(entitlements.evaluate(CUSTOMER)).thenReturn(
                new EvaluationResult(CUSTOMER, effective, Map.of(),
                        java.time.Instant.now(), java.util.List.of(), false));

        assertThat(guard.clampToEntitlement(HOME, "energy", "energy.history_days", 365))
                .isEqualTo(365);
        assertThat(guard.clampToEntitlement(HOME, "energy", "energy.predictions", 30))
                .isEqualTo(30);
    }

    // ── fixtures ──────────────────────────────────────────────────────────────

    private EntitlementService.CheckResult deniedQuota() {
        return new EntitlementService.CheckResult(false, "devices.total",
                EntitlementValue.num(5), 5, 5, "LIMIT_REACHED",
                Map.of("feature", "devices.total", "plan", "PREMIUM"));
    }

    private EntitlementService.CheckResult allowedQuota() {
        return new EntitlementService.CheckResult(true, "devices.total",
                EntitlementValue.num(5), 5, 3, null, null);
    }

    private EntitlementService.CheckResult deniedFeature() {
        return new EntitlementService.CheckResult(false, "energy.basic_monitoring",
                EntitlementValue.flag(false), null, null, "PLAN",
                Map.of("feature", "energy.basic_monitoring", "plan", "PREMIUM"));
    }
}
