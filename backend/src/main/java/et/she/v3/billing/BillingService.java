package et.she.v3.billing;

import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.entity.Tenant;
import et.she.v3.repository.PaymentRepository;
import et.she.v3.repository.SubscriptionRepository;
import et.she.v3.repository.TenantRepository;
import et.she.v3.security.TenantContextInterceptor;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import et.she.v3.scheduled.JobLocks;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Propagation;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionTemplate;

import java.math.BigDecimal;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.util.List;
import java.util.UUID;

/**
 * Billing + invoice service.
 *
 * V3-PAYMENTS §5-9.
 *
 * Scheduled sweeps (triggers live in ScheduledJobs since QUA-15; each method
 * keeps its own QUA-01 advisory-lock guard so direct calls stay single-instance):
 *   - B2B invoice generation: monthly on 25th at 09:00 Addis
 *   - Failed payment retry: daily at 09:00 Addis (Day 1, 3, 7 retry schedule)
 *   - Daily reconciliation: 02:00 UTC (verify Chapa settlements)
 * Subscription suspension/expiry on the failed-payment path is handled here;
 * the time-driven subscription state machine (lapse/grace/cancel) is
 * SubscriptionLifecycleService, swept at 02:15 UTC.
 */
@Service
@Transactional
public class BillingService {

    private static final Logger log = LoggerFactory.getLogger(BillingService.class);
    private static final ZoneId ADDIS_ZONE = ZoneId.of("Africa/Addis_Ababa");

    private final TenantRepository tenantRepository;
    private final PaymentRepository paymentRepository;
    private final SubscriptionRepository subscriptionRepository;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final PlanPricingService planPricing;
    /** QUA-01 — one firing across instances. */
    private final et.she.v3.scheduled.JobLocks jobLocks;
    /** QUA-06 — per-unit transactions for the scheduled sweeps. */
    private final TransactionTemplate txTemplate;

    public BillingService(TenantRepository tenantRepository,
                         PaymentRepository paymentRepository,
                         SubscriptionRepository subscriptionRepository,
                         TenantContextInterceptor tenantContextInterceptor,
                         PlanPricingService planPricing,
                         et.she.v3.scheduled.JobLocks jobLocks,
                         TransactionTemplate txTemplate) {
        this.tenantRepository = tenantRepository;
        this.paymentRepository = paymentRepository;
        this.subscriptionRepository = subscriptionRepository;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.planPricing = planPricing;
        this.jobLocks = jobLocks;
        this.txTemplate = txTemplate;
    }

    // =========================================================================
    // Queries for the admin console (QUA-12 — the billing controllers used to
    // hit these repositories directly; RLS still scopes every read).
    // =========================================================================

    /** All payments recorded for a tenant (caller-scoped or target tenant). */
    public List<Payment> paymentsForTenant(UUID tenantId) {
        return paymentRepository.findAllByTenantId(tenantId);
    }

    /** All subscriptions for a tenant. */
    public List<Subscription> subscriptionsForTenant(UUID tenantId) {
        return subscriptionRepository.findAllByTenantId(tenantId);
    }

    /** One payment (invoice) by id. */
    public Payment paymentById(UUID id) {
        return paymentRepository.findById(id)
                .orElseThrow(() -> new et.she.v3.errors.SheException(
                        "INVOICE_NOT_FOUND", "Invoice not found", 404));
    }

    // =========================================================================
    // B2B invoice generation — monthly on 25th at 09:00 Addis
    // V3-PAYMENTS §5: "monthly, auto-invoiced on the 25th of each month"
    // =========================================================================

    // Triggered monthly by ScheduledJobs.generateB2BInvoices() (QUA-15).
    @Transactional(propagation = Propagation.NOT_SUPPORTED)
    public void generateB2BInvoices() {
        // QUA-01 — with two instances this sweep double-invoiced every B2B tenant.
        if (!jobLocks.tryAcquire("b2b-invoice-generation")) return;
        log.info("=== B2B invoice generation started ===");

        // QUA-06 — this sweep used to run as ONE long class-level transaction:
        // a slow tenant held locks for every other tenant, and one poisoned
        // row could mark the whole sweep rollback-only while the per-tenant
        // catch made it LOOK like the rest had committed. Now the tenant LIST
        // is read in one short transaction and each tenant's invoice commits
        // (or fails) on its own.
        List<Tenant> b2bTenants = txTemplate.execute(status -> {
            tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
            return tenantRepository.findAll().stream()
                    .filter(t -> "ACTIVE".equals(t.getStatus()))
                    .filter(t -> t.getPlan() != null && t.getPlan().startsWith("B2B"))
                    .toList();
        });
        if (b2bTenants == null) b2bTenants = List.of();

        int generated = 0;
        for (Tenant tenant : b2bTenants) {
            try {
                Boolean ok = txTemplate.execute(status -> {
                    // Per-tenant RLS context, inside this tenant's own transaction.
                    tenantContextInterceptor.setRlsGucs(tenant.getId(), false);
                    generateInvoiceForTenant(tenant);
                    return Boolean.TRUE;
                });
                if (Boolean.TRUE.equals(ok)) generated++;
            } catch (Exception e) {
                log.error("Invoice generation failed for tenant {}: {}", tenant.getId(), e.getMessage());
            }
        }

        log.info("=== B2B invoice generation complete: {}/{} invoices generated ===", generated, b2bTenants.size());
    }

    private void generateInvoiceForTenant(Tenant tenant) {
        // B-04 (Wave 1): the invoice amount is the PUBLISHED plan price, not a
        // constant. The old map said B2C_PREMIUM=150 against a published 900,
        // so B2B invoices billed numbers nobody agreed to. A custom-priced
        // plan (B2B contracts are published with a NULL list price on purpose)
        // is skipped here with a warning: invoicing a made-up number is worse
        // than not invoicing until product publishes the contract price.
        BigDecimal amount = planPricing.monthlyPrice(tenant.getPlan()).orElse(null);
        if (amount == null) {
            log.warn("Plan {} for tenant {} has no published list price "
                    + "(custom B2B pricing?) — invoice skipped; record the contract "
                    + "price or publish a list price for the plan", tenant.getPlan(), tenant.getId());
            return;
        }

        // Check if invoice already generated this month (idempotency)
        Instant monthStart = ZonedDateTime.now(ADDIS_ZONE).withDayOfMonth(1).withHour(0).withMinute(0).withSecond(0).toInstant();
        // Null- and bounds-safe: a payment row with a NULL or short plan (bad
        // backfill, partial write) must not throw here — this check runs for
        // the tenant EVERY month, so one bad row would silently stop that
        // tenant's invoices forever (caught by the loop's try/catch as
        // "generation failed"). Same idiom as the tenant filter above.
        boolean alreadyInvoiced = paymentRepository.findAllByTenantId(tenant.getId()).stream()
                .anyMatch(p -> p.getCreatedAt().isAfter(monthStart)
                        && p.getPlan() != null && p.getPlan().startsWith("B2B"));

        if (alreadyInvoiced) {
            log.debug("Tenant {} already invoiced this month — skipping", tenant.getId());
            return;
        }

        // Create payment record (status=PENDING)
        Payment payment = new Payment();
        payment.setTenantId(tenant.getId());
        payment.setUserId(null);   // B2B = tenant-level payment, no user
        // QUA-01 fix — deterministic idempotency key for the (tenant, month)
        // pair instead of a random UUID: two instances invoicing the same
        // tenant in the same month now collide on the unique constraint
        // (payments_idempotency_key, V52) and the second insert fails loudly,
        // instead of silently creating a duplicate invoice.
        payment.setIdempotencyKey(UUID.nameUUIDFromBytes(
                ("b2b-invoice:" + tenant.getId() + ":" + monthStart).getBytes(
                        java.nio.charset.StandardCharsets.UTF_8)));
        payment.setAmountEtb(amount);
        payment.setPlan(tenant.getPlan());
        payment.setStatus("PENDING");
        paymentRepository.save(payment);

        log.info("Invoice generated: tenant={} plan={} amount={}ETB payment_id={}",
                tenant.getId(), tenant.getPlan(), amount, payment.getId());

        // FIXME(QUA-14): PDF invoice + delivery — generate a PDF (Apache PDFBox,
        // a NEW dependency, out of scope for this wave) and email it to the
        // tenant admin (needs the email service), then upload it to
        // MinIO s3://she-invoices/{tenant_id}/{invoice_id}.pdf. The DB payment
        // row above IS the invoice of record until then; the admin JSON detail
        // endpoint renders it.
    }

    // =========================================================================
    // Failed payment retry + subscription suspension — daily at 09:00 Addis
    // V3-PAYMENTS §5: 3 retries over 7 days (Day 1, 3, 7), then SUSPENDED
    // =========================================================================

    // Triggered daily by ScheduledJobs.processFailedPayments() (QUA-15).
    @Transactional(propagation = Propagation.NOT_SUPPORTED)
    public void processFailedPayments() {
        if (!jobLocks.tryAcquire("failed-payment-retry")) return;
        log.info("=== Failed payment processing started ===");

        // QUA-06 — the queries run in one short transaction; each suspension /
        // expiration below commits (or fails) in its own per-tenant transaction,
        // so one tenant's bad row can no longer poison the sweep.
        record SweepLists(List<Payment> day1, List<Payment> day3, List<Payment> day7, List<Payment> day30) {}
        SweepLists lists = txTemplate.execute(status -> {
            tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
            Instant now = Instant.now();
            return new SweepLists(
                    paymentRepository.findPendingBefore("PENDING", now.minusSeconds(1 * 86400L)),
                    paymentRepository.findPendingBefore("PENDING", now.minusSeconds(3 * 86400L)),
                    paymentRepository.findPendingBefore("PENDING", now.minusSeconds(7 * 86400L)),
                    paymentRepository.findPendingBefore("PENDING", now.minusSeconds(30 * 86400L)));
        });
        if (lists == null) return;

        Instant day3 = Instant.now().minusSeconds(3 * 86400L);
        Instant day7 = Instant.now().minusSeconds(7 * 86400L);

        // Day 1: send reminder email
        // FIXME(QUA-14): the reminder needs the email service (none is wired);
        // the log line below is the operator-visible dunning trace until then.
        lists.day1().stream().filter(p -> p.getCreatedAt().isAfter(day3))
                .forEach(p -> log.info("Day 1 reminder: payment={}", p.getId()));

        // Day 3: send reminder + re-initiate payment
        // FIXME(QUA-14): re-initiation needs the Chapa re-initialize flow with a
        // fresh tx_ref tied to the same idempotency key (PaymentService today
        // only initiates NEW payments); reminder delivery same as Day 1.
        lists.day3().stream().filter(p -> p.getCreatedAt().isAfter(day7))
                .forEach(p -> log.info("Day 3 reminder: payment={}", p.getId()));

        // V3.4 review M7 — the dunning ladder must only fire for the rows that
        // actually represent an unpaid B2B invoice: a payment with no customer
        // attached. Every initiatePayment creates a PENDING row and nothing
        // expires an abandoned checkout, so "PENDING > 7 days" mostly means
        // "a customer opened checkout and left". The old unfiltered sweep set a
        // paying customer's subscription SUSPENDED a week later and TERMINATED
        // the tenant a month later — in the shared B2C tenant, for anyone's
        // abandoned checkout. Customer checkouts are not invoices; they are
        // left to their own lifecycle (the payment row simply stays PENDING).
        java.util.function.Predicate<Payment> unpaidInvoice =
                p -> p.getUserId() == null;
        for (Payment payment : lists.day7().stream().filter(unpaidInvoice).toList()) {
            log.warn("Day 7 SUSPENSION: payment={} tenant={}", payment.getId(), payment.getTenantId());
            runForTenant(payment.getTenantId(), () -> suspendSubscription(payment.getTenantId()));
        }

        // Day 30: expire/terminate
        for (Payment payment : lists.day30().stream().filter(unpaidInvoice).toList()) {
            log.warn("Day 30 EXPIRATION: payment={} tenant={}", payment.getId(), payment.getTenantId());
            runForTenant(payment.getTenantId(), () -> expireSubscription(payment.getTenantId()));
        }

        log.info("=== Failed payment processing complete ===");
    }

    /** QUA-06 — one short transaction per tenant action, with that tenant's RLS context. */
    private void runForTenant(UUID tenantId, Runnable action) {
        try {
            txTemplate.executeWithoutResult(status -> {
                tenantContextInterceptor.setRlsGucs(tenantId, false);
                action.run();
            });
        } catch (Exception e) {
            log.error("Sweep action failed for tenant {}: {}", tenantId, e.getMessage());
        }
    }

    private void suspendSubscription(UUID tenantId) {
        // V3.4 review M7/H4 — tenant-level rows only (customer_user_id IS NULL).
        // The shared B2C tenant holds one row per customer; the old lookup
        // suspended whichever customer's row the Optional returned.
        subscriptionRepository.findTenantLevelActive(tenantId, "ACTIVE")
                .stream().findFirst()
                .ifPresent(sub -> {
                    sub.setStatus("SUSPENDED");
                    subscriptionRepository.save(sub);
                    log.info("Subscription suspended: tenant={}", tenantId);
                    // V3-PAYMENTS §5: devices STILL WORK (safety — do not turn off lights)
                    // V3-B2B-WHITELABEL §2.8: users cannot login (frontend blocks)
                });
    }

    private void expireSubscription(UUID tenantId) {
        subscriptionRepository.findTenantLevelActive(tenantId, "SUSPENDED")
                .stream().findFirst()
                .ifPresent(sub -> {
                    sub.setStatus("EXPIRED");
                    subscriptionRepository.save(sub);
                    log.info("Subscription expired: tenant={}", tenantId);
                });
        // Also set tenant status to TERMINATED (B2B) — V3-B2B-WHITELABEL §2.8
        tenantRepository.findById(tenantId).ifPresent(tenant -> {
            tenant.setStatus("TERMINATED");
            tenantRepository.save(tenant);
        });
    }

    // =========================================================================
    // Daily reconciliation — 02:00 UTC
    // V3-PAYMENTS §9: verify all SUCCESS payments against Chapa
    // =========================================================================

    // Triggered daily by ScheduledJobs.dailyReconciliation() (QUA-15).
    public void dailyReconciliation() {
        if (!jobLocks.tryAcquire("daily-reconciliation")) return;
        log.info("=== Daily reconciliation started ===");

        // FIXME(QUA-14): the reconciliation body (Phase 5B) — for each payment
        // with status=SUCCESS and paid_at in last 24h:
        //   1. Call chapaClient.verify(payment.id)
        //   2. If verify status != "success" → log SEV-2 alert + audit_log
        //   3. Generate daily report → email to SUPER_ADMIN
        // ChapaClient.verify exists; what is missing is the mismatch/alerting
        // policy (which failures are SEV-2 vs provider lag) and the report.
        log.info("=== Daily reconciliation complete (stub — FIXME(QUA-14) above) ===");
    }
}
