package et.she.v3.payment;

import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.audit.AuditService;
import et.she.v3.notification.NotificationService;
import et.she.v3.repository.PaymentRepository;
import et.she.v3.repository.SubscriptionRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.websocket.WsEventBus;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.web.reactive.function.client.WebClientException;

import javax.crypto.Mac;
import javax.crypto.spec.SecretKeySpec;
import java.math.BigDecimal;
import java.security.MessageDigest;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

/**
 * Payment service — Chapa integration + subscription management.
 *
 * V3-PAYMENTS §3-6. ADR-005: Chapa aggregator for Telebirr/CBE Birr.
 *
 * Idempotency (P2-4): Postgres UNIQUE(idempotency_key, tenant_id) is source of truth.
 * Redis cache (24h TTL) for fast de-dup of webhook calls.
 *
 * Subscription plans (V3-PAYMENTS §4):
 *   B2C_FREE (0 ETB), B2C_PREMIUM (150 ETB), B2C_FAMILY (300 ETB)
 *   B2B_100 ($100/mo), B2B_1000 ($800/mo), B2B_UNLIMITED ($2000+/mo)
 *
 * Webhook flow (V3-PAYMENTS §3.2):
 *   1. Verify HMAC-SHA256 (constant-time compare)
 *   2. Idempotency check (Redis + Postgres UNIQUE)
 *   3. Verify amount matches payment record
 *   4. UPDATE payments SET status='SUCCESS'
 *   5. INSERT or extend subscription (+30 days)
 *   6. WebSocket push: subscription_activated
 *   7. Audit log: payment.completed
 */
@Service
@Transactional
public class PaymentService {

    private static final Logger log = LoggerFactory.getLogger(PaymentService.class);

    private static final String REDIS_IDEMPOTENCY_PREFIX = "payment:idem:";
    private static final String REDIS_JTI_BLACKLIST_PREFIX = "jwt:jti:revoked:";

    private final ChapaClient chapaClient;
    private final PaymentRepository paymentRepository;
    private final SubscriptionRepository subscriptionRepository;
    private final et.she.v3.billing.SubscriptionLifecycleService lifecycle;
    private final org.springframework.jdbc.core.JdbcTemplate jdbc;
    private final UserRepository userRepository;
    private final StringRedisTemplate redis;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final WsEventBus wsEventBus;
    private final NotificationService notificationService;
    private final et.she.v3.billing.PlanPricingService planPricing;
    private final org.springframework.transaction.support.TransactionTemplate txTemplate;
    private final AuditService auditService;
    private final et.she.v3.entitlement.QuotaSweepService quotaSweepService;
    /** QUA-11 fix — one shared mapper; the webhook body used to build a new one per call. */
    private final com.fasterxml.jackson.databind.ObjectMapper mapper = new com.fasterxml.jackson.databind.ObjectMapper();

    @org.springframework.beans.factory.annotation.Value("${she.payment.chapa.webhook-secret:}")
    private String webhookSecret;

    @org.springframework.beans.factory.annotation.Value("${she.payment.chapa.callback-url:http://localhost:8080/api/v3/payments/webhook}")
    private String callbackUrl;

    @org.springframework.beans.factory.annotation.Value("${she.payment.chapa.return-url:she-app://payments/success}")
    private String returnUrl;

    // Plan prices in ETB (V3-PAYMENTS §4)
    public PaymentService(ChapaClient chapaClient,
                          PaymentRepository paymentRepository,
                          SubscriptionRepository subscriptionRepository,
                          et.she.v3.billing.SubscriptionLifecycleService lifecycle,
                          org.springframework.jdbc.core.JdbcTemplate jdbc,
                          UserRepository userRepository,
                          StringRedisTemplate redis,
                          TenantContextInterceptor tenantContextInterceptor,
                          WsEventBus wsEventBus,
                          NotificationService notificationService,
                          et.she.v3.billing.PlanPricingService planPricing,
                          org.springframework.transaction.PlatformTransactionManager txManager,
                          AuditService auditService,
                          et.she.v3.entitlement.QuotaSweepService quotaSweepService) {
        this.chapaClient = chapaClient;
        this.paymentRepository = paymentRepository;
        this.subscriptionRepository = subscriptionRepository;
        this.lifecycle = lifecycle;
        this.jdbc = jdbc;
        this.userRepository = userRepository;
        this.redis = redis;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.wsEventBus = wsEventBus;
        this.notificationService = notificationService;
        this.planPricing = planPricing;
        this.auditService = auditService;
        this.quotaSweepService = quotaSweepService;
        this.txTemplate = new org.springframework.transaction.support.TransactionTemplate(txManager);
    }

    /**
     * Release quota locks the moment a payment lands (the "I paid, why are my
     * devices still paused" gap).
     *
     * <p>Every completion path (webhook, verify, manual mark) grants the period
     * and then returns — the quota sweep that re-reconciles the customer's
     * paused devices runs nightly at 03:30 UTC. Until then the customer sees
     * exactly what they reported: a paid Premium subscription and 13 devices
     * still paused. Reconciling here makes the upgrade visible the instant the
     * payment is claimed. The manual-activation path already did this (see
     * ManualActivationService); this closes the self-service gap.
     *
     * <p>Deliberately best-effort: the payment and its subscription are already
     * committed, so a failed reconciliation is logged and retried by the nightly
     * sweep — it must never fail the webhook response Chapa expects.
     */
    private void reconcileQuotasAfterPayment(Payment payment) {
        try {
            quotaSweepService.reconcileAfterPlanChange(payment.getUserId());
        } catch (Exception e) {
            log.error("quota reconcile after payment {} FAILED — the nightly sweep "
                    + "will retry: {}", payment.getId(), e.getMessage());
        }
    }

    // =========================================================================
    // INITIATE — POST /api/v3/payments/initiate
    // =========================================================================

    public InitiatePaymentResponse initiatePayment(InitiatePaymentRequest req) {
        AuthenticatedUser user = currentUser();
        User userEntity = userRepository.findActiveById(user.userId())
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));

        // Server-side amount resolution (V3-PAYMENTS §11 — never trust client amount).
        // The price comes from the PUBLISHED PLAN, not a constant. The constant map
        // that used to live here said B2C_PREMIUM was 150 ETB while the published
        // plan says 900 — every checkout would have undercharged by 750/month and
        // no test would have noticed, because both numbers are "the price".
        String cycle = (req.billing_cycle() == null || req.billing_cycle().isBlank())
                ? "MONTHLY"
                : req.billing_cycle().trim().toUpperCase();
        if (!"MONTHLY".equals(cycle) && !"ANNUAL".equals(cycle)) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "billing_cycle must be MONTHLY or ANNUAL", 422);
        }
        BigDecimal expectedAmount = planPricing.sellablePrice(req.plan(), cycle);

        // Generate idempotency key (UUID v4)
        UUID idempotencyKey = req.idempotency_key() != null ?
                UUID.fromString(req.idempotency_key()) : UUID.randomUUID();

        // Idempotency pre-check — if client retries with same key, return existing payment
        if (paymentRepository.existsByIdempotencyKeyAndTenantId(idempotencyKey, user.tenantId())) {
            // QUA-11 fix — single-row lookup with an indexable finder, not
            // load-the-whole-tenant-then-filter.
            Payment existing = paymentRepository.findByTenantIdAndIdempotencyKey(user.tenantId(), idempotencyKey)
                    .orElseThrow(() -> new SheException("INTERNAL_ERROR", "Idempotency check passed but lookup failed", 500));
            log.info("Idempotent retry: returning existing payment id={}", existing.getId());
            return new InitiatePaymentResponse(
                    existing.getId(),
                    existing.getCheckoutUrl(),
                    existing.getAmountEtb().toPlainString(),
                    "ETB",
                    existing.getPlan()
            );
        }

        // Create payment record (status=PENDING)
        Payment payment = new Payment();
        payment.setTenantId(user.tenantId());
        payment.setUserId(user.userId());
        payment.setIdempotencyKey(idempotencyKey);
        payment.setAmountEtb(expectedAmount);   // server-validated, not client-supplied
        payment.setPlan(req.plan());
        payment.setBillingCycle(cycle);
        payment.setStatus("PENDING");
        payment = paymentRepository.save(payment);

        // Call Chapa to initialize
        ChapaClient.InitRequest chapaReq = new ChapaClient.InitRequest(
                expectedAmount.setScale(2).toPlainString(),
                "ETB",
                userEntity.getEmail(),
                userEntity.getFullName() != null ? userEntity.getFullName().split(" ")[0] : "User",
                userEntity.getFullName() != null && userEntity.getFullName().contains(" ") ?
                        userEntity.getFullName().split(" ", 2)[1] : "",
                payment.getId().toString(),      // tx_ref = payment.id
                callbackUrl,
                returnUrl,
                Map.of("title", "SHE " + req.plan(),
                        "description", "ANNUAL".equals(cycle) ? "Annual subscription" : "Monthly subscription")
        );

        ChapaClient.InitResponse chapaResp;
        try {
            chapaResp = chapaClient.initialize(chapaReq);
        } catch (WebClientException e) {
            // Chapa unreachable / unconfigured (e.g. missing CHAPA_SECRET_KEY → 401).
            // Fail closed with 502 Bad Gateway rather than leaking a 500. Per
            // PHASE3-SIGNOFF §5 the local-dev path is "502 = Chapa not configured".
            throw new SheException("PAYMENT_PROVIDER_UNAVAILABLE",
                    "Chapa payment provider unreachable: " + e.getMessage(), 502, e);
        }

        // Store checkout_url for the Flutter app
        payment.setCheckoutUrl(chapaResp.checkout_url());
        paymentRepository.save(payment);

        log.info("Payment initiated: id={} plan={} amount={}ETB tx_ref={}",
                payment.getId(), req.plan(), expectedAmount, payment.getId());

        return new InitiatePaymentResponse(
                payment.getId(),
                chapaResp.checkout_url(),
                expectedAmount.toPlainString(),
                "ETB",
                req.plan()
        );
    }

    // =========================================================================
    // WEBHOOK — POST /api/v3/payments/webhook
    // =========================================================================

    /**
     * Process Chapa webhook.
     *
     * V3-PAYMENTS §3.2 — 7-step sequence:
     *   1. Verify HMAC-SHA256 (constant-time compare)
     *   2. Idempotency check (Redis + Postgres UNIQUE)
     *   3. Verify amount matches payment record
     *   4. UPDATE payments SET status='SUCCESS'
     *   5. INSERT or extend subscription (+30 days)
     *   6. WebSocket push: subscription_activated
     *   7. Audit log: payment.completed
     */
    public WebhookResponse processWebhook(String rawBody, String signatureHeader) {
        // Step 1: Verify HMAC-SHA256 signature (constant-time compare)
        if (webhookSecret == null || webhookSecret.isBlank()) {
            log.error("CHAPA_WEBHOOK_SECRET not set — cannot verify webhook");
            throw new SheException("INTERNAL_ERROR", "Webhook secret not configured", 500);
        }
        if (!verifySignature(rawBody, signatureHeader)) {
            log.warn("Webhook signature verification FAILED");
            throw new SheException("PAYMENT_WEBHOOK_INVALID_SIGNATURE",
                    "Invalid webhook signature", 401);
        }

        // Parse webhook body (QUA-11: shared mapper, not one per call)
        com.fasterxml.jackson.databind.JsonNode body;
        try {
            body = mapper.readTree(rawBody);
        } catch (Exception e) {
            throw new SheException("VALIDATION_INVALID_JSON", "Malformed webhook body", 400);
        }

        String event = body.path("event").asText();
        String txRef = body.path("tx_ref").asText();
        String amount = body.path("amount").asText();
        String chapaRef = body.path("reference").asText();
        String status = body.path("status").asText();

        // A failed charge is the event that matters most and used to be dropped on
        // the floor: the customer stayed ACTIVE forever and kept their entitlements.
        if ("charge.failed".equals(event) || "charge.failure".equals(event)) {
            return handleFailedCharge(txRef, chapaRef);
        }

        if (!"charge.success".equals(event)) {
            log.info("Ignoring webhook event: {}", event);
            return new WebhookResponse("ignored", "Event: " + event);
        }

        // Step 2: Idempotency check — Redis first (fast path). This is only a
        // fast path; correctness comes from the atomic DB claim inside
        // completePaymentFromGateway (B-01): the key used to be written only
        // AFTER processing, so a concurrent webhook + verify both passed it.
        String idemKey = REDIS_IDEMPOTENCY_PREFIX + txRef;
        if (Boolean.TRUE.equals(redis.hasKey(idemKey))) {
            log.info("Webhook already processed (Redis cache hit): tx_ref={}", txRef);
            return new WebhookResponse("duplicate", "Payment already processed");
        }

        // Look up the payment record
        UUID paymentId;
        try {
            paymentId = UUID.fromString(txRef);
        } catch (IllegalArgumentException e) {
            throw new SheException("VALIDATION_FAILED", "Invalid tx_ref: " + txRef, 400);
        }

        // Steps 3-5: verify amount, claim the payment, grant the period — one
        // transaction, advisory-locked against the verify endpoint.
        BigDecimal receivedAmount = parseAmount(amount);
        ClaimResult result = completePaymentFromGateway(paymentId, receivedAmount, chapaRef);

        switch (result.outcome()) {
            case NOT_FOUND -> throw new SheException("PAYMENT_NOT_FOUND",
                    "Payment " + txRef + " not found", 404);
            case ALREADY_PAID -> {
                // Set Redis cache for future webhooks
                redis.opsForValue().set(idemKey, paymentId.toString(), 24, TimeUnit.HOURS);
                return new WebhookResponse("duplicate", "Payment already processed");
            }
            case CLAIMED -> { /* side effects below */ }
        }

        Payment payment = result.payment();

        // Step 6: WebSocket push
        wsEventBus.publishSubscriptionActivated(payment.getTenantId(), payment.getUserId(), payment.getPlan());

        // Step 6b: the customer just paid — un-pause what the old plan locked,
        // now, not at the 03:30 UTC sweep.
        reconcileQuotasAfterPayment(payment);

        // Design sheet #15: record the payment in the user's notification inbox.
        try {
            String plan = payment.getPlan();
            notificationService.record(payment.getTenantId(), payment.getUserId(),
                    "subscription", "SYSTEM", "Payment successful",
                    (plan == null || plan.isBlank())
                            ? "Your subscription is now active."
                            : plan + " is now active.",
                    null, null);
        } catch (Exception e) {
            log.debug("subscription notification failed: {}", e.getMessage());
        }

        // Step 7 (SEC-06/QUA-11 fix): the audit row the design sheet promised.
        // payment.completed is a privileged business outcome — money moved and a
        // subscription activated — and it was only a log line: the audit chain
        // (the one place an operator can trust) never saw it.
        try {
            auditService.record(payment.getTenantId(), "USER", payment.getUserId(),
                    "payment.completed", "payment", payment.getId(),
                    java.util.Map.of(
                            "plan", String.valueOf(payment.getPlan()),
                            "amount_etb", payment.getAmountEtb().toPlainString(),
                            "chapa_ref", String.valueOf(chapaRef)),
                    null, null, null);
        } catch (Exception e) {
            // The payment itself is committed; a failed audit row must not
            // roll it back. Re-throw inside the catch would revert an
            // already-processed charge — record the failure loudly instead.
            log.error("payment.completed audit row FAILED for payment {} — chain gap", payment.getId(), e);
        }
        log.info("Payment completed: id={} plan={} amount={}ETB chapa_ref={}",
                payment.getId(), payment.getPlan(), payment.getAmountEtb(), chapaRef);

        // Set Redis idempotency cache (24h TTL)
        redis.opsForValue().set(idemKey, payment.getId().toString(), 24, TimeUnit.HOURS);

        return new WebhookResponse("success", "Payment processed");
    }

    // =========================================================================
    // VERIFY — GET /api/v3/payments/verify/{txRef}
    // =========================================================================

    /**
     * Ask Chapa what happened to a payment — and, when it says success, COMPLETE
     * the payment here.
     *
     * <p>Activation used to depend entirely on the inbound webhook. That is fine in
     * production, where Chapa can reach a public URL, and impossible on a dev
     * machine: the callback is {@code http://localhost:8080/...}, which Chapa's
     * servers cannot reach. A test-mode payment would sit PENDING forever and the
     * subscription would never activate, with nothing visibly wrong.
     *
     * <p>So verification finishes the job the webhook would have done. It is safe
     * to call repeatedly — and to call while the webhook is mid-flight: both
     * paths claim the payment through the same advisory-locked transaction, so
     * exactly one of them grants the period (B-01).
     */
    public VerifyPaymentResponse verifyPayment(String txRef, UUID callerUserId) {
        ChapaClient.VerifyResponse chapaResp = chapaClient.verify(txRef);

        UUID paymentId = UUID.fromString(txRef);

        // SEC-12 fix — ownership check: verify used to accept ANY authenticated
        // caller for ANY txRef (reading — and on success completing — another
        // user's payment). 404 rather than 403 so the existence of someone
        // else's payment id is not confirmed.
        readPaymentCrossTenant(paymentId).ifPresent(p -> {
            if (!callerUserId.equals(p.getUserId())) {
                throw new SheException("PAYMENT_NOT_FOUND", "No such payment", 404);
            }
        });

        BigDecimal reported = chapaResp.amount() == null
                ? null : new BigDecimal(chapaResp.amount());

        // Same claim as the webhook: a webhook and a verify that race used to
        // both see PENDING and both extend (B-01). Now one of them wins the
        // claim and the other becomes a no-op.
        boolean success = "success".equalsIgnoreCase(chapaResp.status());
        ClaimResult result = success
                ? completePaymentFromGateway(paymentId, reported, null)
                : null;

        // The response is built from the payment row read inside the claim
        // transaction — a later re-read would be outside the RLS window.
        Payment payment = result != null ? result.payment() : null;
        if (result == null) {
            // Chapa did not say success — read the row for the response fields.
            payment = readPaymentCrossTenant(paymentId).orElse(null);
        } else if (result.outcome() == ClaimOutcome.CLAIMED) {
            log.info("verify completed a pending payment: tx_ref={}", txRef);
            // The webhook never arrived (test mode, dev host) — the upgrade is
            // only visible to the user once the quota locks release.
            reconcileQuotasAfterPayment(result.payment());
        }

        return new VerifyPaymentResponse(
                chapaResp.status(),
                chapaResp.amount(),
                chapaResp.currency(),
                payment != null ? payment.getPlan() : null,
                payment != null ? payment.getStatus() : null
        );
    }

    /** What a plan costs right now — no payment started, nothing charged. */
    public record Quote(String plan, String billingCycle, String amount, String currency) {}

    public Quote quote(String plan, String billingCycle) {
        String cycle = (billingCycle == null || billingCycle.isBlank())
                ? "MONTHLY" : billingCycle.trim().toUpperCase();
        BigDecimal amount = planPricing.sellablePrice(plan, cycle);
        return new Quote(plan, cycle, amount.setScale(2).toPlainString(), "ETB");
    }

    // =========================================================================
    // Claim: the payment-completion critical section (B-01, Wave 1)
    // =========================================================================

    /** What happened when a payment path tried to claim a payment. */
    private enum ClaimOutcome { CLAIMED, ALREADY_PAID, NOT_FOUND }

    /** The claim verdict plus the payment row as seen inside the transaction. */
    private record ClaimResult(ClaimOutcome outcome, Payment payment) {
        static ClaimResult notFound() { return new ClaimResult(ClaimOutcome.NOT_FOUND, null); }
        static ClaimResult alreadyPaid(Payment p) { return new ClaimResult(ClaimOutcome.ALREADY_PAID, p); }
    }

    /**
     * Claim a payment and grant the period, exactly once, under concurrency.
     *
     * <p>The read-check-write that used to live in the webhook and in verify
     * ("findById, if PENDING then save PAID, then activate") had a hole: a
     * webhook and a verify arriving together both read PENDING, both saved,
     * and both extended the subscription — the customer paid once and was
     * granted twice (B-01).
     *
     * <p>Both paths now go through this method, which runs in ONE transaction:
     *
     * <ol>
     *   <li>a transaction-scoped advisory lock keyed on the payment id, so a
     *       webhook and a verify serialize before either reads state (the
     *       same pattern {@code EntitlementGuard} uses for device claims);</li>
     *   <li>the amount check, BEFORE any side effect, so a bad amount never
     *       leaves a half-processed payment;</li>
     *   <li>an atomic claim — {@code UPDATE payments SET status='PAID' … WHERE
     *       id=? AND status='PENDING'} — whose row count IS the idempotency
     *       decision. The loser of a race sees 0 rows and returns
     *       {@code ALREADY_PAID} without touching the subscription.</li>
     * </ol>
     *
     * <p>The RLS GUCs are set inside the transaction ({@code SET LOCAL} is
     * discarded outside one), so the cross-tenant platform-admin window
     * covers exactly this critical section.
     */
    private ClaimResult completePaymentFromGateway(UUID paymentId, BigDecimal reportedAmount,
                                                   String chapaRef) {
        ClaimResult result = txTemplate.execute(txStatus -> {
            // Cross-tenant lookup: the payment can belong to any tenant.
            tenantContextInterceptor.setRlsGucs(
                    UUID.fromString("00000000-0000-0000-0000-000000000000"), true);

            // Serialize webhook / verify / mark-paid on this payment.
            jdbc.query("SELECT pg_advisory_xact_lock(hashtext(?))",
                    rs -> { }, "pay:" + paymentId);

            Payment payment = paymentRepository.findById(paymentId).orElse(null);
            if (payment == null) {
                return ClaimResult.notFound();
            }
            if ("PAID".equals(payment.getStatus())) {
                return ClaimResult.alreadyPaid(payment);
            }

            // Never complete on an amount we did not expect. V3.4 review M10 —
            // a gateway response with NO amount is refused too: completing a
            // payment whose value was never confirmed is how a wrong (or zero)
            // amount becomes a granted subscription.
            if (reportedAmount == null) {
                log.error("payment completion for {} refused: gateway reported no amount", paymentId);
                throw new SheException("PAYMENT_AMOUNT_INVALID",
                        "Gateway returned no amount for this payment — refusing to complete", 400);
            }
            if (payment.getAmountEtb() != null
                    && reportedAmount.compareTo(payment.getAmountEtb()) != 0) {
                log.error("payment amount mismatch for {} — expected {} got {}",
                        paymentId, payment.getAmountEtb(), reportedAmount);
                throw new SheException("PAYMENT_AMOUNT_INVALID",
                        "Amount mismatch: expected " + payment.getAmountEtb()
                                + " got " + reportedAmount, 400);
            }

            // Claim BEFORE the side effect. The row count is the decision.
            // V3.4 review M10 — claim from FAILED as well: when a charge.failed
            // arrives before charge.success, the failure path has already set
            // FAILED + PAST_DUE; a PENDING-only claim then reported the real
            // payment as a duplicate and the customer stayed stranded. The
            // revive path below restores ACTIVE and clears the grace markers.
            int claimed = (chapaRef != null && !chapaRef.isBlank())
                    ? jdbc.update("UPDATE payments SET status = 'PAID', paid_at = now(), "
                            + "chapa_ref = ?, updated_at = now() "
                            + "WHERE id = ? AND status IN ('PENDING', 'FAILED')", chapaRef, paymentId)
                    : jdbc.update("UPDATE payments SET status = 'PAID', paid_at = now(), "
                            + "updated_at = now() WHERE id = ? AND status IN ('PENDING', 'FAILED')",
                            paymentId);
            if (claimed == 0) {
                return ClaimResult.alreadyPaid(payment);
            }

            // Re-read so the entity reflects the claimed state, then grant.
            payment = paymentRepository.findById(paymentId).orElseThrow();
            activateOrExtendSubscription(payment);
            return new ClaimResult(ClaimOutcome.CLAIMED, payment);
        });
        return result != null ? result : ClaimResult.notFound();
    }

    /**
     * Manual completion ("mark invoice paid"): the same claim discipline for a
     * payment completed outside the gateway. A second admin click — or a click
     * racing the webhook — grants nothing the second time.
     *
     * @return true when this call transitioned the payment to PAID.
     */
    public boolean completeManuallyMarkedPayment(UUID paymentId, String chapaRef) {
        Boolean claimed = txTemplate.execute(txStatus -> {
            tenantContextInterceptor.setRlsGucs(
                    UUID.fromString("00000000-0000-0000-0000-000000000000"), true);

            jdbc.query("SELECT pg_advisory_xact_lock(hashtext(?))",
                    rs -> { }, "pay:" + paymentId);

            // A manual mark can complete a PENDING invoice or reverse a FAILED
            // charge (money arrived by transfer after the card declined) — but
            // never re-complete a PAID one.
            int claimed1 = (chapaRef != null && !chapaRef.isBlank())
                    ? jdbc.update("UPDATE payments SET status = 'PAID', paid_at = now(), "
                            + "chapa_ref = ?, updated_at = now() "
                            + "WHERE id = ? AND status IN ('PENDING', 'FAILED')", chapaRef, paymentId)
                    : jdbc.update("UPDATE payments SET status = 'PAID', paid_at = now(), "
                            + "updated_at = now() WHERE id = ? AND status IN ('PENDING', 'FAILED')",
                            paymentId);
            if (claimed1 == 0) {
                return Boolean.FALSE;
            }

            Payment payment = paymentRepository.findById(paymentId).orElseThrow();
            activateOrExtendSubscription(payment);
            return Boolean.TRUE;
        });
        if (Boolean.TRUE.equals(claimed)) {
            // "Mark paid" grants the period; the locks must follow it immediately.
            readPaymentCrossTenant(paymentId)
                    .ifPresent(this::reconcileQuotasAfterPayment);
        }
        return Boolean.TRUE.equals(claimed);
    }

    /** Read one payment across tenants, inside its own short RLS window. */
    private java.util.Optional<Payment> readPaymentCrossTenant(UUID paymentId) {
        return txTemplate.execute(txStatus -> {
            tenantContextInterceptor.setRlsGucs(
                    UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
            return paymentRepository.findById(paymentId);
        });
    }

    /** Webhook amounts are strings; blank or malformed is a 400, not a 500. */
    private static BigDecimal parseAmount(String amount) {
        if (amount == null || amount.isBlank()) {
            throw new SheException("PAYMENT_AMOUNT_INVALID",
                    "Missing amount in webhook body", 422);
        }
        try {
            return new BigDecimal(amount.trim());
        } catch (NumberFormatException e) {
            throw new SheException("PAYMENT_AMOUNT_INVALID",
                    "Malformed amount in webhook body: " + amount, 400);
        }
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    /**
     * A charge failed: mark the payment and start the dunning window.
     *
     * <p>The subscription moves to PAST_DUE with {@code grace_until = now +
     * she.billing.grace-days}. The engine keeps the paid tier until then and falls
     * to Free afterwards, so the customer is not cut off by a single declined
     * card — that is the entire purpose of the grace state.
     */
    private WebhookResponse handleFailedCharge(String txRef, String chapaRef) {
        UUID paymentId;
        try {
            paymentId = UUID.fromString(txRef);
        } catch (IllegalArgumentException e) {
            throw new SheException("VALIDATION_FAILED", "Invalid tx_ref: " + txRef, 400);
        }

        // Same advisory lock as the success path: a charge.failed racing a
        // charge.success for the same tx_ref must not interleave a FAILED write
        // between the claim and the grant.
        Payment payment = txTemplate.execute(txStatus -> {
            tenantContextInterceptor.setRlsGucs(
                    UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
            jdbc.query("SELECT pg_advisory_xact_lock(hashtext(?))",
                    rs -> { }, "pay:" + paymentId);
            return paymentRepository.findById(paymentId).orElse(null);
        });

        if (payment == null) {
            throw new SheException("PAYMENT_NOT_FOUND",
                    "Payment " + txRef + " not found", 404);
        }

        // A failure for an already-paid payment is a late duplicate, not a reversal.
        if ("PAID".equals(payment.getStatus())) {
            log.info("Ignoring charge.failed for already-paid payment {}", txRef);
            return new WebhookResponse("ignored", "Payment already paid");
        }

        payment.setStatus("FAILED");
        if (chapaRef != null && !chapaRef.isBlank()) {
            payment.setChapaRef(chapaRef);
        }
        paymentRepository.save(payment);

        java.time.Instant graceUntil = lifecycle.markPastDue(payment.getUserId());
        log.info("Charge failed: payment={} graceUntil={}", txRef, graceUntil);

        // Dunning message. The transition is only half the job: the customer has to
        // be told their card failed and how long they have, or the first they hear
        // of it is their automations stopping.
        if (graceUntil != null) {
            try {
                notificationService.record(payment.getTenantId(), payment.getUserId(),
                        "subscription", "BILLING", "Payment failed",
                        "We couldn't charge your card for "
                                + (payment.getPlan() == null ? "your plan" : payment.getPlan())
                                + ". Your features stay on until "
                                + graceUntil.atZone(java.time.ZoneOffset.UTC)
                                        .toLocalDate()
                                + " — update your payment method before then.",
                        null, null);
            } catch (Exception e) {
                log.debug("dunning notification failed: {}", e.getMessage());
            }
        }

        return new WebhookResponse(graceUntil != null ? "processed" : "processed_no_subscription",
                graceUntil != null ? "Payment failed; subscription moved to PAST_DUE"
                                   : "Payment failed; no active subscription to update");
    }

    /** 365 for an annual payment, 30 otherwise. */
    private static long periodDays(Payment payment) {
        return "ANNUAL".equals(payment.getBillingCycle()) ? 365L : 30L;
    }

    /** States a payment can revive: the sweep's destinations (and dunning). */
    private static final java.util.Set<String> REVIVABLE =
            java.util.Set.of("EXPIRED", "PAST_DUE", "CANCELED", "CANCELLED",
                             "SUSPENDED", "PAUSED");

    /**
     * Apply a completed payment to the payer's subscription.
     *
     * <p>Three defects fixed here (Wave 1, 2026-11-30):
     *
     * <p><b>P0-2 — the extend branch never changed the plan.</b> Every
     * pre-V46 customer was backfilled to an ACTIVE subscription on the
     * tenant's plan (B2C_FREE for most). When such a customer paid 900 ETB
     * for Premium, this method took the extend branch and granted thirty more
     * days of <em>Free</em>. The extend branch now sets the plan and
     * plan_version the payment was for.
     *
     * <p><b>P0-3 — renewal after expiry crashed.</b> The lookups only matched
     * ACTIVE rows. A subscription swept to EXPIRED by the 02:15 job (or
     * PAST_DUE / CANCELED — same sweep) matched neither lookup, the create
     * branch INSERTed a second row for the same customer, and the partial
     * unique index {@code uq_subscription_customer} rolled the whole
     * transaction back — the webhook 500'd and every Chapa retry failed the
     * same way. The row is now found whatever its state and revived.
     *
     * <p>Callers must have claimed the payment (B-01) — this method grants,
     * it does not decide.
     */
    private void activateOrExtendSubscription(Payment payment) {
        // The payer's own row first, WHATEVER its state (P0-3): reviving is
        // always safer than creating, because the partial unique index allows
        // exactly one row per customer. The tenant lookup stays as a fallback
        // for pre-V46 rows that have no customer.
        var existing = (payment.getUserId() == null
                        ? java.util.Optional.<Subscription>empty()
                        : subscriptionRepository.findByCustomerUserId(payment.getUserId()))
                // V3.4 review H4 — the tenant fallback is restricted to true
                // tenant-level rows (customer_user_id IS NULL). The old lookup
                // returned any customer's row — in the shared B2C tenant it
                // threw with two active rows and rolled back the grant the
                // customer had just paid for.
                .or(() -> subscriptionRepository.findTenantLevelActive(
                        payment.getTenantId(), "ACTIVE").stream().findFirst());

        // What the customer just bought, from the plan matrix the checkout
        // itself used. Null plan (legacy data) keeps whatever the row has.
        String purchasedPlan = payment.getPlan();
        Integer purchasedVersion = purchasedPlan == null || purchasedPlan.isBlank()
                ? null
                : planPricing.publishedPrice(purchasedPlan)
                        .map(et.she.v3.billing.PlanPricingService.PublishedPrice::version)
                        .orElse(null);

        Subscription sub;
        boolean revived = false;
        if (existing.isPresent()) {
            sub = existing.get();
            revived = REVIVABLE.contains(sub.getStatus());

            if (revived) {
                // P0-3: the row was swept to a terminal/dunning state and the
                // customer has now paid again. Revive it in place — a fresh
                // INSERT would violate uq_subscription_customer.
                sub.setStatus("ACTIVE");
                sub.setStartedAt(Instant.now());
                sub.setExpiresAt(Instant.now().plus(periodDays(payment), ChronoUnit.DAYS));
                // A revived row must not carry the old row's dunning or
                // cancellation markers, or the next sweep re-expires it at the
                // stale grace_until / period_end.
                sub.setPeriodEnd(sub.getExpiresAt());
                sub.setCancelledAt(null);
                sub.setGraceUntil(null);
                log.info("Subscription revived: customer={} old_status={} new_expiry={}",
                        sub.getCustomerUserId(), existing.get().getStatus(), sub.getExpiresAt());
            } else {
                Instant currentExpiry = sub.getExpiresAt() != null ? sub.getExpiresAt() : Instant.now();
                // If already expired, extend from now
                if (currentExpiry.isBefore(Instant.now())) {
                    currentExpiry = Instant.now();
                }
                sub.setExpiresAt(currentExpiry.plus(periodDays(payment), ChronoUnit.DAYS));
                sub.setPeriodEnd(sub.getExpiresAt());   // keep the engine's column in step
            }

            // A legacy tenant-level row that predates V46: attribute it to the
            // payer now that we know who paid.
            if (sub.getCustomerUserId() == null && payment.getUserId() != null) {
                sub.setCustomerUserId(payment.getUserId());
            }

            // P0-2: the payment is FOR a plan — grant that plan, even on the
            // extend path. A backfilled Free customer paying for Premium must
            // land on Premium, not on Free with a later expiry. Same for a
            // renewal of the same plan (no-op) and a downgrade (the customer
            // bought the lower tier — that is what they get).
            if (purchasedPlan != null && !purchasedPlan.isBlank()) {
                sub.setPlan(purchasedPlan);
            }
            if (purchasedVersion != null) {
                sub.setPlanVersion(purchasedVersion);
            }
            sub.setPaymentId(payment.getId());
            log.info("Subscription {}: tenant={} customer={} plan={} v{} new_expiry={}",
                    revived ? "revived" : "extended",
                    payment.getTenantId(), sub.getCustomerUserId(), sub.getPlan(),
                    sub.getPlanVersion(), sub.getExpiresAt());
        } else {
            // Create new subscription
            sub = new Subscription();
            sub.setTenantId(payment.getTenantId());
            sub.setPlan(purchasedPlan != null ? purchasedPlan : "B2C_FREE");
            if (purchasedVersion != null) sub.setPlanVersion(purchasedVersion);
            sub.setStatus("ACTIVE");
            sub.setStartedAt(Instant.now());
            sub.setExpiresAt(Instant.now().plus(periodDays(payment), ChronoUnit.DAYS));
            sub.setPeriodEnd(sub.getExpiresAt());
            // The entitlement engine keys on the customer; a payment knows the
            // payer, so record it. Without this a paid subscription is invisible
            // to evaluation and the customer stays on Free (found 2026-11-29).
            sub.setCustomerUserId(payment.getUserId());
            sub.setPaymentId(payment.getId());
            log.info("Subscription activated: tenant={} plan={} v{} expires={}",
                    payment.getTenantId(), sub.getPlan(), sub.getPlanVersion(), sub.getExpiresAt());
        }
        subscriptionRepository.save(sub);
    }

    /**
     * Verify HMAC-SHA256 webhook signature (constant-time compare per V3-PAYMENTS §3.2).
     */
    private boolean verifySignature(String body, String signature) {
        if (signature == null || signature.isBlank()) return false;
        try {
            Mac mac = Mac.getInstance("HmacSHA256");
            mac.init(new SecretKeySpec(webhookSecret.getBytes(), "HmacSHA256"));
            byte[] computed = mac.doFinal(body.getBytes());
            // Encode as hex
            StringBuilder sb = new StringBuilder();
            for (byte b : computed) sb.append(String.format("%02x", b));
            String computedHex = sb.toString();

            // Constant-time compare
            return MessageDigest.isEqual(computedHex.getBytes(), signature.trim().getBytes());
        } catch (Exception e) {
            log.error("Signature verification error: {}", e.getMessage());
            return false;
        }
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }

    // =========================================================================
    // DTOs
    // =========================================================================

    public record InitiatePaymentRequest(
            String plan,                // B2C_PREMIUM | B2C_FAMILY | B2B_*
            String idempotency_key,     // optional UUID v4
            String billing_cycle        // MONTHLY (default) | ANNUAL
    ) {}

    public record InitiatePaymentResponse(
            UUID payment_id,
            String checkout_url,
            String amount,
            String currency,
            String plan
    ) {}

    public record WebhookResponse(String status, String message) {}

    public record VerifyPaymentResponse(
            String chapa_status,
            String amount,
            String currency,
            String plan,
            String payment_status
    ) {}
}
