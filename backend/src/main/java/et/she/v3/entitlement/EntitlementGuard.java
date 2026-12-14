package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import io.micrometer.core.instrument.MeterRegistry;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * The enforcement seam. Every call site asks this class, never the engine
 * directly, so the rollout lever lives in exactly one place.
 *
 * <p>Per-point mode comes from {@code ent.check.<point>.mode} (defect D-07):
 *
 * <ul>
 *   <li>{@code off} — legacy behaviour; the engine is not consulted at all.</li>
 *   <li>{@code shadow} — the engine runs, disagreements are logged with the
 *       numbers, nothing is blocked. This is how the diff rate is measured.</li>
 *   <li>{@code enforce} — a denial throws {@code 403 ENTITLEMENT_LOCKED} with the
 *       standard body from 06 §5.</li>
 * </ul>
 *
 * <p><b>Race safety (D-03).</b> A count-then-insert flow must hold a lock across
 * both steps or two concurrent claims both pass. In {@code enforce} mode this
 * class takes a transaction-scoped advisory lock keyed on the customer, so the
 * caller's count and insert cannot interleave with another claim. That only
 * works if the caller is inside a transaction — see {@link #requireTransaction()}.
 */
@Component
public class EntitlementGuard {

    private static final Logger log = LoggerFactory.getLogger(EntitlementGuard.class);

    public enum Mode { OFF, SHADOW, ENFORCE }

    private final EntitlementService entitlements;
    private final UsageResolver usage;
    private final JdbcTemplate jdbc;
    private final Environment env;
    private final MeterRegistry metrics;

    public EntitlementGuard(EntitlementService entitlements, UsageResolver usage,
                            JdbcTemplate jdbc, Environment env, MeterRegistry metrics) {
        this.entitlements = entitlements;
        this.usage = usage;
        this.jdbc = jdbc;
        this.env = env;
        this.metrics = metrics;
    }

    /**
     * Reads {@code ent.check.<point>.mode}.
     *
     * SEC-06 fix — an unrecognised mode used to fall through to OFF (fail-open):
     * a typo like {@code ENT_CHECK_DEVICES_MODE=enchorce} silently disabled
     * the enforcement point with nothing logged. Unknown values now throw at
     * first use — fail-closed, loud, with the raw string in the message.
     */
    public Mode modeFor(String point) {
        String raw = env.getProperty("ent.check." + point + ".mode", "off");
        if (raw == null) {
            return Mode.OFF;
        }
        String normalized = raw.trim().toLowerCase();
        return switch (normalized) {
            case "off" -> Mode.OFF;
            case "enforce" -> Mode.ENFORCE;
            case "shadow" -> Mode.SHADOW;
            default -> throw new IllegalStateException(
                    "ent.check." + point + ".mode has unknown value '" + raw.trim()
                            + "' (expected off | shadow | enforce) — refusing to fail open");
        };
    }

    /**
     * Guard a quota before a create. Call this <b>inside</b> the caller's
     * transaction, before the count is read.
     *
     * @param point short name used for the mode property, e.g. {@code devices}
     * @param key   catalog key being consumed, e.g. {@code devices.total}
     * @throws SheException 403 ENTITLEMENT_LOCKED when the mode is enforce and
     *                      the customer is at or over the limit
     */
    public void assertWithinQuota(UUID customerUserId, String point, String key) {
        assertWithinQuota(customerUserId, point, key, null);
    }

    /**
     * As above, but with a usage figure the caller already knows. Pass
     * {@code null} to let {@link UsageResolver} count.
     */
    public void assertWithinQuota(UUID customerUserId, String point, String key, Integer used) {
        Mode mode = modeFor(point, tenantOfCustomer(customerUserId));
        if (mode == Mode.OFF) {
            return;
        }

        if (mode == Mode.ENFORCE) {
            // Serialise concurrent claims for this customer for the rest of the
            // transaction, so the usage count cannot go stale between the check
            // and the insert. hashtext() keeps the lock key short and stable.
            takeCustomerLock(customerUserId);
        }

        EntitlementService.CheckResult r = entitlements.check(customerUserId, key, used);
        // Denominator of the shadow diff rate (D-24): denials / evaluations.
        metrics.counter("ent.check.evaluations", "point", point, "mode", mode.name()).increment();

        if (r.allowed()) {
            return;
        }

        if (mode == Mode.SHADOW) {
            metrics.counter("ent.shadow.denials", "point", point, "key", key).increment();
            log.warn("ENT-SHADOW point={} key={} would DENY (used={} limit={} reason={}) — allowing",
                    point, key, r.used(), r.limit(), r.lockedReason());
            return;
        }

        metrics.counter("ent.enforce.denials", "point", point, "key", key).increment();
        log.info("ENT-ENFORCE point={} key={} DENIED (used={} limit={} reason={})",
                point, key, r.used(), r.limit(), r.lockedReason());
        throw new SheException("ENTITLEMENT_LOCKED",
                "Your plan's limit for this feature has been reached",
                403, lockedDetails(r));
    }

    /**
     * Guard a quota for a create scoped to a home. The quota belongs to the home
     * OWNER, not to whoever pressed the button — a home ADMIN adding the tenth
     * scene consumes the owner's allowance.
     *
     * <p>Returns immediately when the point is off, so no extra query is paid on
     * the hot path while the feature is disabled.
     */
    public void assertWithinQuotaForHome(UUID homeId, String point, String key) {
        assertWithinQuotaForHome(homeId, point, key, null);
    }

    /**
     * Guard a count the caller already knows — e.g. "this rule has 3 actions"
     * against {@code automations.max_actions_per_rule}. Pass the ACTUAL count;
     * the translation to the engine's "used &lt; limit" test happens here.
     */
    public void assertWithinQuotaForHome(UUID homeId, String point, String key, Integer used) {
        if (modeFor(point) == Mode.OFF) {
            return;
        }
        UUID owner = ownerOf(homeId);
        if (owner == null) {
            return;                     // no owner on record: nothing to charge
        }
        assertWithinQuota(owner, point, key, used);
    }

    /**
     * "At most N of these" — for caps on a value the caller is submitting rather
     * than a stored counter. {@code actual} is the count in the request; the
     * engine compares {@code used < limit}, so one is subtracted here instead of
     * making every call site remember the off-by-one.
     */
    public void assertCountAtMost(UUID homeId, String point, String key, int actual) {
        assertWithinQuotaForHome(homeId, point, key, Math.max(0, actual - 1));
    }

    /** Boolean tier gate for a home-scoped action, e.g. a SCHEDULE trigger. */
    public void assertFeatureForHome(UUID homeId, String point, String key) {
        if (homeId == null || modeFor(point) == Mode.OFF) {
            return;
        }
        UUID owner = ownerOf(homeId);
        if (owner == null) {
            return;
        }
        assertFeature(owner, point, key);
    }

    /**
     * Clamp a requested window to a numeric entitlement, e.g. {@code days=365}
     * against {@code energy.history_days=7}. Returns {@code requested} unchanged
     * when the point is off, the key is unlimited, or the home has no owner —
     * clamping is a silent narrowing, not a denial, so it must never be the
     * reason a request fails.
     */
    public int clampToEntitlement(UUID homeId, String point, String key, int requested) {
        if (homeId == null || modeFor(point) == Mode.OFF) {
            return requested;
        }
        UUID owner = ownerOf(homeId);
        if (owner == null) {
            return requested;
        }
        EvaluationResult r = entitlements.evaluate(owner);
        if (!(r.effective().get(key) instanceof EntitlementValue.Num num) || num.isUnlimited()) {
            return requested;
        }
        return Math.min(requested, num.value());
    }

    /**
     * Guard a per-home cap, e.g. {@code devices.per_home}. The usage is counted
     * WITHIN the home, not across the customer — that is the whole difference
     * between this and {@link #assertWithinQuotaForHome(UUID, String, String)}.
     */
    public void assertHomeScopedQuota(UUID homeId, String point, String key) {
        if (modeFor(point) == Mode.OFF) {
            return;
        }
        int used = usage.currentUsageInHome(homeId, key);
        assertWithinQuotaForHome(homeId, point, key, used);
    }

    private UUID ownerOf(UUID homeId) {
        return jdbc.queryForObject(
                "SELECT owner_user_id FROM homes WHERE id = ?", UUID.class, homeId);
    }

    /** Boolean gate for feature flags that belong to a tier rather than a quota. */
    public void assertFeature(UUID customerUserId, String point, String key) {
        Mode mode = modeFor(point);
        if (mode == Mode.OFF) {
            return;
        }

        EntitlementService.CheckResult r = entitlements.check(customerUserId, key, 0);
        metrics.counter("ent.check.evaluations", "point", point, "mode", mode.name()).increment();
        if (r.allowed()) {
            return;
        }

        if (mode == Mode.SHADOW) {
            metrics.counter("ent.shadow.denials", "point", point, "key", key).increment();
            log.warn("ENT-SHADOW point={} key={} would DENY (reason={}) — allowing",
                    point, key, r.lockedReason());
            return;
        }
        metrics.counter("ent.enforce.denials", "point", point, "key", key).increment();
        throw new SheException("ENTITLEMENT_LOCKED",
                "Your plan does not include this feature", 403, lockedDetails(r));
    }

    // ── internals ─────────────────────────────────────────────────────────────

    /**
     * V3.4 review M6 — the environment property is the DEFAULT; a per-tenant DB
     * flag named {@code ent_enforce_<point>} can kill the point for that tenant
     * without a redeploy or restart (the flag rows are the same ones the admin
     * console writes). This is the rollback lever the commercial rollout was
     * missing: a bad rule can now be backed out per tenant in seconds.
     */
    public Mode modeFor(String point, UUID tenantId) {
        Mode envMode = modeFor(point);
        if (tenantId == null || envMode == Mode.OFF) {
            return envMode;
        }
        List<Boolean> killed = jdbc.queryForList(
                "SELECT enabled FROM feature_flags WHERE tenant_id = ? AND flag_key = ?",
                Boolean.class, tenantId, "ent_enforce_" + point);
        if (!killed.isEmpty() && Boolean.FALSE.equals(killed.get(0))) {
            return Mode.OFF;
        }
        return envMode;
    }

    private UUID tenantOfCustomer(UUID customerUserId) {
        if (customerUserId == null) return null;
        return jdbc.queryForList(
                        "SELECT tenant_id FROM users WHERE id = ?", UUID.class, customerUserId)
                .stream().findFirst().orElse(null);
    }

    private void takeCustomerLock(UUID customerUserId) {
        requireTransaction();
        jdbc.query("SELECT pg_advisory_xact_lock(hashtext(?))",
                rs -> { }, "ent:cust:" + customerUserId);
    }

    /**
     * A transaction-scoped advisory lock released at commit/rollback. Without an
     * active transaction {@code pg_advisory_xact_lock} would bind to an
     * auto-commit connection and release immediately — a lock that protects
     * nothing is worse than no lock, because it looks safe.
     */
    private void requireTransaction() {
        if (!org.springframework.transaction.support.TransactionSynchronizationManager
                .isActualTransactionActive()) {
            throw new IllegalStateException(
                    "EntitlementGuard.assertWithinQuota must run inside a transaction "
                            + "for its advisory lock to hold");
        }
    }

    private Map<String, Object> lockedDetails(EntitlementService.CheckResult r) {
        Map<String, Object> d = new LinkedHashMap<>();
        d.put("key", r.key());
        d.put("limit", r.limit());
        d.put("used", r.used());
        d.put("lockedReason", r.lockedReason());
        d.put("upsellHint", r.upsellHint());
        return d;
    }
}
