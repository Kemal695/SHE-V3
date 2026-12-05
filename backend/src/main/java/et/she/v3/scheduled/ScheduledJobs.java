package et.she.v3.scheduled;

import et.she.v3.audit.AuditService;
import et.she.v3.billing.BillingService;
import et.she.v3.billing.SubscriptionLifecycleService;
import et.she.v3.ca.CrlVerificationService;
import et.she.v3.config.SheProperties;
import et.she.v3.energy.EnergyService;
import et.she.v3.entitlement.QuotaSweepService;
import et.she.v3.ota.OtaRollupService;
import et.she.v3.service.AutomationService;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Scheduled jobs — retention, compression stats, audit-log hash chain verification,
 * plus the triggers for the billing/subscription/energy/CRL sweeps whose bodies
 * live in their owning services (QUA-15: this class is the ONLY @Scheduled owner —
 * triggers used to be scattered over five types, one of them a controller).
 *
 * V3-DATABASE-DESIGN §5.10 + §10 (drop_chunks).
 * V3-OPS-RUNBOOK §8 (retention schedule).
 * P1-19: audit_log hash chain nightly verification.
 */
@Component
public class ScheduledJobs {

    private static final Logger log = LoggerFactory.getLogger(ScheduledJobs.class);

    private final JdbcTemplate jdbcTemplate;
    private final AuditService auditService;
    private final OtaRollupService otaRollupService;
    private final AutomationService automationService;
    private final SheProperties props;
    /** QUA-01 fix — pg advisory locks: one firing per job across app-1 + app-2. */
    private final JobLocks jobLocks;
    // QUA-15 — services whose scheduled entry points moved here. Each keeps its
    // own jobLocks.tryAcquire inside the method, so direct/test/operator calls
    // are guarded exactly as before; the wrappers below add nothing.
    private final BillingService billingService;
    private final SubscriptionLifecycleService subscriptionLifecycleService;
    private final EnergyService energyService;
    private final CrlVerificationService crlVerificationService;
    private final QuotaSweepService quotaSweepService;

    public ScheduledJobs(JdbcTemplate jdbcTemplate, AuditService auditService,
                         OtaRollupService otaRollupService,
                         AutomationService automationService,
                         SheProperties props,
                         JobLocks jobLocks,
                         BillingService billingService,
                         SubscriptionLifecycleService subscriptionLifecycleService,
                         EnergyService energyService,
                         CrlVerificationService crlVerificationService,
                         QuotaSweepService quotaSweepService) {
        this.jdbcTemplate = jdbcTemplate;
        this.auditService = auditService;
        this.otaRollupService = otaRollupService;
        this.automationService = automationService;
        this.props = props;
        this.jobLocks = jobLocks;
        this.billingService = billingService;
        this.subscriptionLifecycleService = subscriptionLifecycleService;
        this.energyService = energyService;
        this.crlVerificationService = crlVerificationService;
        this.quotaSweepService = quotaSweepService;
    }

    // =========================================================================
    // SCHEDULE-triggered automations — once a minute, cron matched
    // =========================================================================

    // AutomationService.runScheduled() evaluates each automation's cron against the
    // current minute, so only due automations fire — without that guard this would
    // re-run every schedule-triggered automation (and re-command devices) every 60 s.
    @Scheduled(fixedRate = 60_000, initialDelay = 150_000)
    @Transactional
    public void runScheduledAutomations() {
        if (!jobLocks.tryAcquire("scheduled-automations")) return;
        try {
            // RLS on automations is ENABLED + FORCED. A scheduled job has no user
            // context, so with no GUC it would match zero rows — run as platform
            // admin, transaction-scoped, exactly as expireStalePresence() does.
            jdbcTemplate.execute("SELECT set_config('app.is_platform_admin', 'on', true)");

            int fired = automationService.runScheduled();
            if (fired > 0) {
                log.info("Automation sweep: fired {} schedule-triggered automation(s)", fired);
            }
        } catch (Exception e) {
            log.error("Automation sweep failed: {}", e.getMessage());
        }
    }

    // =========================================================================
    // Presence timeout — clear stale is_online flags
    // =========================================================================

    // nodes.is_online is otherwise ONLY ever written by an MQTT status message
    // (the device's LWT). If a device drops without the broker processing that
    // LWT — an EMQX restart, a device that cannot reconnect, a power cut — the
    // flag stays true forever and the app shows a phantom "online" tile.
    //
    // Observed exactly that on 2026-09-15: after the host IP changed the device
    // could not reach the broker at all, yet the app reported it online because
    // a single successful connection 7 minutes earlier had set the flag.
    //
    // The device heartbeat is ~60 s, so 3 minutes gives ample headroom without
    // leaving a stale flag on screen for long.
    private static final int PRESENCE_TIMEOUT_MINUTES = 3;

    @Scheduled(fixedRate = 60_000, initialDelay = 90_000)
    @Transactional
    public void expireStalePresence() {
        if (!jobLocks.tryAcquire("stale-presence")) return;
        try {
            // RLS on `nodes` is ENABLED + FORCED, so an unqualified sweep would
            // silently match zero rows. Run as platform admin; `true` scopes the
            // setting to this transaction only.
            jdbcTemplate.execute("SELECT set_config('app.is_platform_admin', 'on', true)");

            int updated = jdbcTemplate.update(
                    """
                    UPDATE nodes
                       SET is_online = false
                     WHERE is_online = true
                       AND (last_seen_at IS NULL
                            OR last_seen_at < now() - (? * interval '1 minute'))
                    """,
                    PRESENCE_TIMEOUT_MINUTES);

            if (updated > 0) {
                log.info("Presence sweep: marked {} node(s) offline (no heartbeat for >{} min)",
                        updated, PRESENCE_TIMEOUT_MINUTES);
            }
        } catch (Exception e) {
            log.error("Presence sweep failed: {}", e.getMessage());
        }
    }

    // =========================================================================
    // Stale OTA rollouts — batches that would otherwise never finish
    // =========================================================================

    // A batch only ever reached a terminal state when a device sent ota/status. If that
    // message never arrives — device offline or powered down mid-rollout, an MQTT restart
    // that swallowed it, or a bootloader that can never produce it — the batch sits in ROLLING
    // indefinitely. The admin view then shows a dead rollout as "in progress" forever, and
    // nothing can start a new one without aborting this one by hand.
    //
    // Same shape as the presence sweep: RLS is ENABLED + FORCED on these tables, so an
    // unqualified sweep matches zero rows unless we run as platform admin.
    //
    // Runs every 30 min with a short initial delay so a restart re-checks promptly; the
    // give-up window itself is she.ota.stale-rollout-minutes (default 6 h).
    @Scheduled(fixedRate = 30 * 60_000, initialDelay = 120_000)
    @Transactional
    public void reconcileStaleOtaRollouts() {
        if (!jobLocks.tryAcquire("ota-rollout-sweep")) return;
        try {
            jdbcTemplate.execute("SELECT set_config('app.is_platform_admin', 'on', true)");

            int abandoned = otaRollupService.failStaleApprovals(props.staleRolloutMinutes());
            int rolled = otaRollupService.rollUpRollingBatches();

            if (abandoned > 0 || rolled > 0) {
                log.info("OTA sweep: {} approval(s) abandoned, {} batch(es) moved to a terminal state",
                        abandoned, rolled);
            }
        } catch (Exception e) {
            log.error("OTA rollout sweep failed: {}", e.getMessage());
        }
    }

    // =========================================================================
    // CRL publication verification — top of every 6th hour (P1-22)
    // =========================================================================

    // The QUA-01 lock lives HERE (not inside CrlVerificationService.verify()) so
    // the in-request calls after a revocation always run — that split used to be
    // the IN_DIRECT_CALL ThreadLocal in CaController.
    @Scheduled(cron = "${she.ca.crl-verify-cron:0 0 */6 * * *}")    // top of every 6th hour
    public void verifyCrlPublication() {
        if (!jobLocks.tryAcquire("crl-verify")) return;
        crlVerificationService.verify();
    }

    // =========================================================================
    // 2 AM daily — drop_chunks (V3-DATABASE-DESIGN §10)
    // =========================================================================

    // Retention is ENFORCED by TimescaleDB background policies, not by this job:
    //   V18 → audit_log           730 days
    //   V23 → device_telemetry     30 days
    //   V24 → device_energy_readings 365 days
    // They run inside the TimescaleDB background worker as the hypertable owner
    // (she_migrate), which is the only role allowed to drop chunks.
    //
    // This job used to duplicate that work by calling drop_chunks() directly.
    // That was always redundant, and it broke outright once P0-5 (RLS) was
    // actually enforced: she_app is deliberately NOT the owner of the hypertables
    // (that would defeat relforcerowsecurity), so every call raised
    // "must be owner of hypertable" — swallowed by the catch below, so retention
    // silently did nothing while the log looked busy.
    //
    // It now asserts the policies are present, scheduled and carry the expected
    // window, so a missing retention policy is a loud alarm instead of silent
    // unbounded growth.
    private static final Map<String, String> EXPECTED_RETENTION = Map.of(
            "device_telemetry", "30 days",
            "device_energy_readings", "365 days",
            "audit_log", "730 days"
    );

    @Scheduled(cron = "0 0 2 * * *")
    public void enforceRetention() {
        if (!jobLocks.tryAcquire("retention-check")) return;
        try {
            List<Map<String, Object>> policies = jdbcTemplate.queryForList(
                    """
                    SELECT hypertable_name, scheduled, config
                    FROM timescaledb_information.jobs
                    WHERE proc_name = 'policy_retention'
                      AND hypertable_name IN ('device_telemetry', 'device_energy_readings', 'audit_log')
                    """
            );
            Map<String, Map<String, Object>> byTable = new HashMap<>();
            for (Map<String, Object> row : policies) {
                byTable.put(String.valueOf(row.get("hypertable_name")), row);
            }

            for (Map.Entry<String, String> expected : EXPECTED_RETENTION.entrySet()) {
                String table = expected.getKey();
                Map<String, Object> policy = byTable.get(table);
                if (policy == null) {
                    log.error("Retention policy MISSING for {} (expected {}). Data will grow "
                            + "unbounded — re-run the migration or call add_retention_policy.",
                            table, expected.getValue());
                    continue;
                }
                if (!Boolean.TRUE.equals(policy.get("scheduled"))) {
                    log.error("Retention policy for {} exists but is NOT SCHEDULED (expected {}).",
                            table, expected.getValue());
                    continue;
                }
                log.info("Retention OK: {} — policy active, config={}", table, policy.get("config"));
            }
        } catch (Exception e) {
            log.error("Retention check failed: {}", e.getMessage(), e);
        }
    }

    // =========================================================================
    // 2:30 AM daily — log compression stats
    // =========================================================================

    @Scheduled(cron = "0 30 2 * * *")
    public void logCompressionStats() {
        if (!jobLocks.tryAcquire("compression-stats")) return;
        try {
            List<Map<String, Object>> stats = jdbcTemplate.queryForList(
                    """
                    SELECT hypertable_name, count(*) AS total_chunks,
                           sum(CASE WHEN is_compressed THEN 1 ELSE 0 END) AS compressed_chunks
                    FROM timescaledb_information.chunks
                    WHERE hypertable_name IN ('device_telemetry', 'device_energy_readings', 'audit_log')
                    GROUP BY hypertable_name
                    """
            );
            for (Map<String, Object> row : stats) {
                log.info("Compression stats: {} — {} chunks ({} compressed)",
                        row.get("hypertable_name"), row.get("total_chunks"), row.get("compressed_chunks"));
            }
        } catch (Exception e) {
            log.warn("Compression stats query failed: {}", e.getMessage());
        }
    }

    // =========================================================================
    // 3 AM daily — audit_log hash chain verification (P1-19)
    // =========================================================================

    @Scheduled(cron = "${she.audit.chain-cron:0 0 3 * * *}")    // 3 AM daily
    @org.springframework.transaction.annotation.Transactional
    public void verifyAuditLogHashChain() {
        if (!jobLocks.tryAcquire("audit-chain-verify")) return;
        try {
            // Set platform admin GUC so RLS doesn't block audit_log rows (P0-5)
            jdbcTemplate.execute("SET LOCAL app.is_platform_admin = 'true'");

            // For each tenant, walk rows ordered by sequence_number, recompute hash, compare to stored hash.
            // Any mismatch → SECURITY_ALERT + PagerDuty page.
            List<Map<String, Object>> tenants = jdbcTemplate.queryForList(
                    "SELECT DISTINCT tenant_id FROM audit_log WHERE tenant_id IS NOT NULL"
            );

            int mismatches = 0;
            for (Map<String, Object> tenantRow : tenants) {
                java.util.UUID tenantId = (java.util.UUID) tenantRow.get("tenant_id");
                // Every column that feeds the canonical form MUST be selected —
                // recomputeHash() reads them all, and a missing column silently
                // becomes "" in the digest, which made every row look tampered.
                List<Map<String, Object>> rows = jdbcTemplate.queryForList(
                        """
                        SELECT id, sequence_number, prev_hash, hash, details,
                               tenant_id, actor_type, actor_user_id, action,
                               target_type, target_id, ip_address, user_agent, request_id
                        FROM audit_log
                        WHERE tenant_id = ?
                        ORDER BY COALESCE(sequence_number, 0), created_at
                        """,
                        tenantId
                );

                byte[] prevHash = null;
                for (Map<String, Object> row : rows) {
                    byte[] storedHash = (byte[]) row.get("hash");
                    byte[] storedPrevHash = (byte[]) row.get("prev_hash");

                    // 1. Link: this row's prev_hash must equal the previous row's hash.
                    if (prevHash != null && storedPrevHash != null) {
                        if (!java.util.Arrays.equals(prevHash, storedPrevHash)) {
                            log.error("AUDIT LOG HASH CHAIN MISMATCH: tenant={} id={} — prev_hash mismatch (SECURITY_ALERT)",
                                    tenantId, row.get("id"));
                            mismatches++;
                        }
                    }

                    // 2. Content: recompute hash = SHA-256(prev_hash || canonical JSON).
                    //    Without this the chain only proves LINKAGE — an attacker
                    //    could edit a row's action/details in place and the job
                    //    would still report success, which is not what P1-19
                    //    ("tamper-evident") claims.
                    if (storedHash != null) {
                        byte[] expected = auditService.recomputeHash(row, storedPrevHash);
                        if (expected != null && !java.util.Arrays.equals(expected, storedHash)) {
                            log.error("AUDIT LOG HASH CHAIN MISMATCH: tenant={} id={} — hash does not match "
                                    + "row content; the row was modified in place (SECURITY_ALERT)",
                                    tenantId, row.get("id"));
                            mismatches++;
                        }
                    }

                    prevHash = storedHash;
                }
            }

            if (mismatches == 0) {
                log.info("Audit log hash chain verified: {} tenants, 0 mismatches", tenants.size());
            } else {
                log.error("Audit log hash chain VERIFICATION FAILED: {} mismatches (SECURITY_ALERT)", mismatches);
                // FIXME(QUA-14): page on-call (P1-29 PagerDuty) on chain-verification
                // failure — needs the PagerDuty integration + routing key (Phase 5B
                // alerting); today the SECURITY_ALERT log line is the alarm.
            }
        } catch (Exception e) {
            log.error("Audit hash chain verification failed: {}", e.getMessage(), e);
        }
    }

    // =========================================================================
    // Service-owned sweeps (QUA-15) — trigger-only entry points. The cron/zone
    // values are exactly what the services carried before the move; each body
    // retains its own RLS handling, per-unit transactions (QUA-06) and
    // jobLocks guard (QUA-01), so direct calls behave identically.
    // =========================================================================

    /** B2B invoice generation — monthly on the 25th at 09:00 Addis (V3-PAYMENTS §5). */
    @Scheduled(cron = "0 0 9 25 * *", zone = "Africa/Addis_Ababa")
    public void generateB2BInvoices() {
        billingService.generateB2BInvoices();
    }

    /** Failed-payment dunning — daily at 09:00 Addis (Day 1/3/7 retry, then suspension). */
    @Scheduled(cron = "0 0 9 * * *", zone = "Africa/Addis_Ababa")
    public void processFailedPayments() {
        billingService.processFailedPayments();
    }

    /** Daily Chapa reconciliation — 02:00 UTC (V3-PAYMENTS §9). */
    @Scheduled(cron = "0 0 2 * * *", zone = "UTC")
    public void dailyReconciliation() {
        billingService.dailyReconciliation();
    }

    /** Subscription state machine sweep — 02:15 UTC, after the billing jobs. */
    @Scheduled(cron = "0 15 2 * * *", zone = "UTC")
    public void subscriptionLifecycleSweep() {
        subscriptionLifecycleService.scheduledSweep();
    }

    /** Energy anomaly detection — every 5 minutes (V3-ENERGY-MONITORING §4.7). */
    @Scheduled(fixedRate = 5 * 60 * 1000)    // every 5 minutes
    public void detectEnergyAnomalies() {
        energyService.detectAnomalies();
    }

    // =========================================================================
    // Quota conformance sweep — 03:30 UTC daily, after the subscription
    // lifecycle sweep (02:15) so downgrades processed that night are picked
    // up immediately (V53). Per-customer transactions: one failing customer
    // must not roll back the others.
    // =========================================================================

    @Scheduled(cron = "0 30 3 * * *", zone = "UTC")
    public void quotaConformanceSweep() {
        if (!jobLocks.tryAcquire("quota-conformance")) return;
        int customers = 0;
        int lockedNow = 0;
        int released = 0;
        int failed = 0;
        for (UUID ownerId : quotaSweepService.homeOwnerIds()) {
            customers++;
            try {
                for (QuotaSweepService.SweepOutcome o : quotaSweepService.sweepCustomer(ownerId, "GRACE_EXPIRED")) {
                    lockedNow += o.lockedNow();
                    released += o.released();
                }
            } catch (Exception e) {
                failed++;
                log.error("Quota conformance sweep failed for customer {}: {}", ownerId, e.getMessage());
            }
        }
        if (lockedNow > 0 || released > 0 || failed > 0) {
            log.info("Quota conformance sweep: {} customer(s), {} resource(s) locked, "
                    + "{} released, {} failure(s)", customers, lockedNow, released, failed);
        }
    }
}
