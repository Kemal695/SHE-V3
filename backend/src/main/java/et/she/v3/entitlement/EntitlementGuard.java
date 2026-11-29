package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import io.micrometer.core.instrument.MeterRegistry;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.LinkedHashMap;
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
    private final JdbcTemplate jdbc;
    private final Environment env;
    private final MeterRegistry metrics;

    public EntitlementGuard(EntitlementService entitlements, JdbcTemplate jdbc,
                            Environment env, MeterRegistry metrics) {
        this.entitlements = entitlements;
        this.jdbc = jdbc;
        this.env = env;
        this.metrics = metrics;
    }

    /** Reads {@code ent.check.<point>.mode}; anything unrecognised is treated as off. */
    public Mode modeFor(String point) {
        String raw = env.getProperty("ent.check." + point + ".mode", "off");
        if (raw == null) {
            return Mode.OFF;
        }
        return switch (raw.trim().toLowerCase()) {
            case "enforce" -> Mode.ENFORCE;
            case "shadow" -> Mode.SHADOW;
            default -> Mode.OFF;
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
        Mode mode = modeFor(point);
        if (mode == Mode.OFF) {
            return;
        }

        if (mode == Mode.ENFORCE) {
            // Serialise concurrent claims for this customer for the rest of the
            // transaction, so the usage count cannot go stale between the check
            // and the insert. hashtext() keeps the lock key short and stable.
            takeCustomerLock(customerUserId);
        }

        EntitlementService.CheckResult r = entitlements.check(customerUserId, key, null);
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
        if (modeFor(point) == Mode.OFF) {
            return;
        }
        UUID owner = jdbc.queryForObject(
                "SELECT owner_user_id FROM homes WHERE id = ?", UUID.class, homeId);
        if (owner == null) {
            return;                     // no owner on record: nothing to charge
        }
        assertWithinQuota(owner, point, key);
    }

    /** Boolean gate for feature flags that belong to a tier rather than a quota. */
    public void assertFeature(UUID customerUserId, String point, String key) {        Mode mode = modeFor(point);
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
