package et.she.v3.billing;

import et.she.v3.security.TenantContextInterceptor;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;

/**
 * Subscription state machine, the half that was missing (05 §4).
 *
 * <p>Until now only the happy path existed: a successful charge extended a
 * subscription by 30 days. Nothing ever moved a subscription <em>out</em> of
 * ACTIVE. A customer whose renewal failed stayed ACTIVE indefinitely, kept their
 * entitlements, and the platform had no way to notice.
 *
 * <p>Three transitions, all driven by time rather than by an event, because the
 * events that matter (a renewal that never arrives) do not exist:
 *
 * <ul>
 *   <li>ACTIVE / TRIALING past {@code expires_at} → EXPIRED — the period ended
 *       and nobody renewed.</li>
 *   <li>PAST_DUE past {@code grace_until} → EXPIRED — dunning ran out.</li>
 *   <li>CANCELED past {@code period_end} → EXPIRED — they paid through the end
 *       of the period they cancelled in, and no further.</li>
 * </ul>
 *
 * <p>The engine already understands every one of these states, so an EXPIRED row
 * falls to the Free baseline on the next evaluation with no extra wiring.
 */
@Service
public class SubscriptionLifecycleService {

    private static final Logger log = LoggerFactory.getLogger(SubscriptionLifecycleService.class);

    /** Cross-tenant sweeps: the job has no security context, so RLS must be bypassed. */
    private static final UUID PLATFORM_SCOPE = UUID.fromString("00000000-0000-0000-0000-000000000000");

    private final JdbcTemplate jdbc;
    private final TenantContextInterceptor tenantContext;
    /** QUA-01 — one firing across instances. */
    private final et.she.v3.scheduled.JobLocks jobLocks;

    /** Default from the package's state matrix; finance has not confirmed it. */
    @Value("${she.billing.grace-days:7}")
    private int graceDays;

    public SubscriptionLifecycleService(JdbcTemplate jdbc, TenantContextInterceptor tenantContext,
                                        et.she.v3.scheduled.JobLocks jobLocks) {
        this.jdbc = jdbc;
        this.tenantContext = tenantContext;
        this.jobLocks = jobLocks;
    }

    public int graceDays() {
        return graceDays;
    }

    public record SweepResult(int lapsed, int graceExpired, int cancelEnded) {
        public int total() {
            return lapsed + graceExpired + cancelEnded;
        }
    }

    /** Triggered daily at 02:15 UTC by ScheduledJobs.subscriptionLifecycleSweep()
     * (QUA-15) — after the billing jobs, before the business day. Keeps the QUA-01
     * lock so the sweep stays single-instance however it is entered. */
    public void scheduledSweep() {
        // QUA-01 — one sweep across app-1/app-2, not one per instance.
        if (!jobLocks.tryAcquire("subscription-lifecycle-sweep")) return;
        SweepResult r = sweep();
        if (r.total() > 0) {
            log.info("Subscription sweep: lapsed={} graceExpired={} cancelEnded={}",
                    r.lapsed(), r.graceExpired(), r.cancelEnded());
        }
    }

    /**
     * Run the transitions now. Also exposed over HTTP so an operator can apply the
     * rules immediately instead of waiting for 02:15 — and so this is testable
     * without a clock trick.
     */
    @Transactional
    public SweepResult sweep() {
        tenantContext.setRlsGucs(PLATFORM_SCOPE, true);

        int lapsed = jdbc.update("""
                UPDATE subscriptions SET status = 'EXPIRED', updated_at = now()
                 WHERE status IN ('ACTIVE', 'TRIALING')
                   AND expires_at IS NOT NULL AND expires_at < now()
                """);

        int graceExpired = jdbc.update("""
                UPDATE subscriptions SET status = 'EXPIRED', updated_at = now()
                 WHERE status = 'PAST_DUE'
                   AND (grace_until IS NULL OR grace_until < now())
                """);

        int cancelEnded = jdbc.update("""
                UPDATE subscriptions SET status = 'EXPIRED', updated_at = now()
                 WHERE status IN ('CANCELED', 'CANCELLED')
                   AND COALESCE(period_end, expires_at) IS NOT NULL
                   AND COALESCE(period_end, expires_at) < now()
                """);

        return new SweepResult(lapsed, graceExpired, cancelEnded);
    }

    /**
     * Move a subscription into PAST_DUE with a grace window. Called when a charge
     * fails; the customer keeps their paid entitlements until {@code grace_until},
     * which is the whole point of a grace period.
     *
     * @return the grace deadline when a subscription was moved, null when there
     *         was nothing to move — the caller needs the date for the dunning
     *         message, so it should not have to recompute it
     */
    @Transactional
    public java.time.Instant markPastDue(UUID customerUserId) {
        if (customerUserId == null) {
            return null;
        }
        int n = jdbc.update("""
                UPDATE subscriptions
                   SET status = 'PAST_DUE',
                       grace_until = now() + (? || ' days')::interval,
                       updated_at = now()
                 WHERE customer_user_id = ?
                   AND status IN ('ACTIVE', 'TRIALING')
                """, String.valueOf(graceDays), customerUserId);
        if (n == 0) {
            return null;
        }
        java.time.Instant until = jdbc.queryForObject(
                "SELECT grace_until FROM subscriptions WHERE customer_user_id = ?",
                java.time.Instant.class, customerUserId);
        log.info("Subscription -> PAST_DUE for customer {} (grace until {})",
                customerUserId, until);
        return until;
    }

    /** Operational summary for the console / runbook. */
    @Transactional(readOnly = true)
    public Map<String, Object> stateCounts() {
        tenantContext.setRlsGucs(PLATFORM_SCOPE, true);
        Map<String, Object> out = new LinkedHashMap<>();
        jdbc.query("SELECT status, count(*) AS n FROM subscriptions GROUP BY status ORDER BY status",
                rs -> {
                    out.put(rs.getString("status"), rs.getInt("n"));
                });
        return out;
    }
}
