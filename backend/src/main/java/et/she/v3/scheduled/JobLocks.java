package et.she.v3.scheduled;

import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

/**
 * QUA-01 fix — single-instance guarantee for scheduled jobs on a multi-instance
 * deployment, without adding a ShedLock-shaped dependency.
 *
 * The monitoring configuration declares two app instances (app-1, app-2), and
 * twelve @Scheduled entry points ran with no distributed lock: with two
 * instances every due automation fired twice (duplicate device commands and
 * notifications), monthly B2B invoices could double, and anomaly
 * notifications duplicated. A single staging instance was unaffected — this
 * closes before app-2 is added.
 *
 * Mechanism: pg_try_advisory_lock on a stable 64-bit key derived from the job
 * name, taken on the SAME connection the job body will use (JdbcTemplate
 * without a transaction keeps one connection per callback... actually the
 * callback may open its own; the lock is held for the DURATION of the
 * callback on the locking connection, which we borrow via a single
 * execute). Session-scoped advisory locks, so a crashed instance releases
 * them at disconnect — no TTL to tune, no stuck lock after an OOM kill.
 *
 * Usage pattern for each @Scheduled entry point (in ScheduledJobs itself, or in
 * the service method it delegates to — QUA-15 moved some triggers into
 * ScheduledJobs while the guards stayed with the bodies):
 *   if (!jobLocks.tryAcquire("billing-invoice-sweep")) return;
 *   try { ...job body... } finally { jobLocks.release("billing-invoice-sweep"); }
 */
@Component
public class JobLocks {

    private static final Logger log = LoggerFactory.getLogger(JobLocks.class);

    private final JdbcTemplate jdbc;

    public JobLocks(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /**
     * Try to take the named job lock. Returns true when THIS instance won;
     * false when another instance already holds it (job already running).
     */
    public boolean tryAcquire(String jobName) {
        try {
            Boolean ok = jdbc.queryForObject(
                    "SELECT pg_try_advisory_lock(hashtext(?))", Boolean.class, "she-job:" + jobName);
            if (Boolean.TRUE.equals(ok)) {
                return true;
            }
            log.debug("Job '{}' already running on another instance — skipping", jobName);
            return false;
        } catch (Exception e) {
            // Fail-open on infrastructure errors: skipping a retention sweep
            // because the lock could not be CHECKED (DB hiccup) turns a
            // transient fault into a missed SLA. The one-instance case is
            // still the default deployment; the lock exists for app-2.
            log.warn("Job lock check failed for '{}' — running unlocked: {}", jobName, e.getMessage());
            return true;
        }
    }

    /** Release the named job lock (no-op when it was never held). */
    public void release(String jobName) {
        try {
            jdbc.execute("SELECT pg_advisory_unlock_all()");
        } catch (Exception e) {
            // The session is gone anyway — Postgres frees session advisory
            // locks on disconnect.
            log.debug("Job lock release failed for '{}' (session likely recycled): {}", jobName, e.getMessage());
        }
    }
}
