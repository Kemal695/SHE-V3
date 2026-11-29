package et.she.v3.payment;

import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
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
import java.util.List;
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
                          NotificationService notificationService) {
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
                    "billing_cycle must be MONTHLY or ANNUAL", 400);
        }
        BigDecimal expectedAmount = resolvePlanPrice(req.plan(), cycle);

        // Generate idempotency key (UUID v4)
        UUID idempotencyKey = req.idempotency_key() != null ?
                UUID.fromString(req.idempotency_key()) : UUID.randomUUID();

        // Idempotency pre-check — if client retries with same key, return existing payment
        if (paymentRepository.existsByIdempotencyKeyAndTenantId(idempotencyKey, user.tenantId())) {
            // Find existing payment + return its checkout_url
            Payment existing = paymentRepository.findAllByTenantId(user.tenantId()).stream()
                    .filter(p -> idempotencyKey.equals(p.getIdempotencyKey()))
                    .findFirst()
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

        // Parse webhook body
        com.fasterxml.jackson.databind.ObjectMapper mapper = new com.fasterxml.jackson.databind.ObjectMapper();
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

        // Step 2: Idempotency check — Redis first (fast path)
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

        // Set platform-admin GUC for cross-tenant lookup (payment could be any tenant)
        tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);

        Payment payment = paymentRepository.findById(paymentId)
                .orElseThrow(() -> new SheException("PAYMENT_NOT_FOUND",
                        "Payment " + txRef + " not found", 404));

        // Already processed?
        if ("PAID".equals(payment.getStatus())) {
            log.info("Webhook already processed (DB status=SUCCESS): tx_ref={}", txRef);
            // Set Redis cache for future webhooks
            redis.opsForValue().set(idemKey, payment.getId().toString(), 24, TimeUnit.HOURS);
            return new WebhookResponse("duplicate", "Payment already processed");
        }

        // Step 3: Verify amount matches
        BigDecimal expectedAmount = payment.getAmountEtb();
        BigDecimal receivedAmount = new BigDecimal(amount);
        if (receivedAmount.compareTo(expectedAmount) != 0) {
            log.error("Webhook amount mismatch: expected={} received={}", expectedAmount, receivedAmount);
            throw new SheException("PAYMENT_AMOUNT_INVALID",
                    "Amount mismatch: expected " + expectedAmount + " got " + receivedAmount, 400);
        }

        // Step 4: Update payment status
        payment.setStatus("PAID");
        payment.setChapaRef(chapaRef);
        payment.setPaidAt(Instant.now());
        paymentRepository.save(payment);

        // Step 5: Activate or extend subscription (+30 days)
        activateOrExtendSubscription(payment);

        // Step 6: WebSocket push
        wsEventBus.publishSubscriptionActivated(payment.getTenantId(), payment.getUserId(), payment.getPlan());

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

        // Step 7: Audit log (TODO: write to audit_log table)
        log.info("Payment completed: id={} plan={} amount={}ETB chapa_ref={}",
                payment.getId(), payment.getPlan(), expectedAmount, chapaRef);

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
     * to call repeatedly: the same {@code status == PENDING} guard the webhook uses
     * means a second call cannot double-extend the subscription.
     */
    public VerifyPaymentResponse verifyPayment(String txRef) {
        ChapaClient.VerifyResponse chapaResp = chapaClient.verify(txRef);

        UUID paymentId = UUID.fromString(txRef);
        tenantContextInterceptor.setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
        Payment payment = paymentRepository.findById(paymentId).orElse(null);

        if (payment != null
                && "success".equalsIgnoreCase(chapaResp.status())
                && "PENDING".equals(payment.getStatus())) {

            // Never activate on an amount we did not expect.
            BigDecimal reported = chapaResp.amount() == null
                    ? null : new BigDecimal(chapaResp.amount());
            if (reported != null && payment.getAmountEtb() != null
                    && reported.compareTo(payment.getAmountEtb()) != 0) {
                log.error("verify: amount mismatch for {} — expected {} got {}",
                        txRef, payment.getAmountEtb(), reported);
                throw new SheException("PAYMENT_AMOUNT_INVALID",
                        "Amount mismatch on verification", 400);
            }

            payment.setStatus("PAID");
            payment.setPaidAt(Instant.now());
            paymentRepository.save(payment);
            activateOrExtendSubscription(payment);
            log.info("verify completed a pending payment: tx_ref={}", txRef);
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
        if (!"MONTHLY".equals(cycle) && !"ANNUAL".equals(cycle)) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "billing_cycle must be MONTHLY or ANNUAL", 400);
        }
        BigDecimal amount = resolvePlanPrice(plan, cycle);
        return new Quote(plan, cycle, amount.setScale(2).toPlainString(), "ETB");
    }

    /**
     * The price of a plan, taken from its newest PUBLISHED version.
     *
     * @param legacyPlan the tenants.plan value the caller is buying, e.g. B2C_PREMIUM
     * @param cycle      MONTHLY uses price_etb, ANNUAL uses price_etb_annual
     */
    private BigDecimal resolvePlanPrice(String legacyPlan, String cycle) {
        List<Map<String, Object>> rows = jdbc.queryForList("""
                SELECT v.price_etb, v.price_etb_annual
                  FROM plans p
                  JOIN plan_versions v ON v.plan_id = p.id
                 WHERE p.legacy_plan = ? AND v.published_at IS NOT NULL
                 ORDER BY v.version DESC
                 LIMIT 1
                """, legacyPlan);

        if (rows.isEmpty()) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "No published plan for " + legacyPlan + " — it cannot be sold yet", 400);
        }

        Object raw = "ANNUAL".equals(cycle)
                ? rows.get(0).get("price_etb_annual")
                : rows.get(0).get("price_etb");

        if (raw == null) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "ANNUAL".equals(cycle)
                            ? legacyPlan + " is not sold annually"
                            : legacyPlan + " has no published price (custom pricing?)", 400);
        }

        BigDecimal price = (BigDecimal) raw;
        if (price.compareTo(BigDecimal.ZERO) <= 0) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "Cannot initiate payment for " + legacyPlan, 400);
        }
        return price;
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

        tenantContextInterceptor.setRlsGucs(
                UUID.fromString("00000000-0000-0000-0000-000000000000"), true);

        Payment payment = paymentRepository.findById(paymentId)
                .orElseThrow(() -> new SheException("PAYMENT_NOT_FOUND",
                        "Payment " + txRef + " not found", 404));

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

    /**
     * Activate or extend a subscription by 30 days.
     */
    /**
     * Grant the period for a payment that was completed outside the gateway —
     * an admin marking an invoice paid because the money arrived by transfer.
     *
     * <p>Without this, "mark paid" only flipped a flag: the payment read PAID,
     * the admin believed the plan was granted, and the customer stayed on Free.
     * Found on 2026-11-29 after five invoices were marked paid and no
     * subscription moved.
     *
     * <p>Callers must check the payment was not already PAID, or a second click
     * would extend the period again.
     */
    public void activateForExistingPayment(Payment payment) {
        activateOrExtendSubscription(payment);
    }

    /** 365 for an annual payment, 30 otherwise. */
    private static long periodDays(Payment payment) {
        return "ANNUAL".equals(payment.getBillingCycle()) ? 365L : 30L;
    }

    private void activateOrExtendSubscription(Payment payment) {
        // The payer's own row first. A tenant can hold several customers, so
        // "the tenant's ACTIVE subscription" is ambiguous — extending it could
        // renew somebody who did not pay. The tenant lookup stays as a fallback
        // for pre-V46 rows that have no customer.
        var existing = (payment.getUserId() == null
                        ? java.util.Optional.<Subscription>empty()
                        : subscriptionRepository.findByCustomerUserIdAndStatus(
                                payment.getUserId(), "ACTIVE"))
                .or(() -> subscriptionRepository.findByTenantIdAndStatus(
                        payment.getTenantId(), "ACTIVE"));

        Subscription sub;
        if (existing.isPresent()) {
            // Extend existing subscription
            sub = existing.get();
            Instant currentExpiry = sub.getExpiresAt() != null ? sub.getExpiresAt() : Instant.now();
            // If already expired, extend from now
            if (currentExpiry.isBefore(Instant.now())) {
                currentExpiry = Instant.now();
            }
            sub.setExpiresAt(currentExpiry.plus(periodDays(payment), ChronoUnit.DAYS));
            sub.setPeriodEnd(sub.getExpiresAt());   // keep the engine's column in step
            // A legacy tenant-level row that predates V46: attribute it to the
            // payer now that we know who paid.
            if (sub.getCustomerUserId() == null && payment.getUserId() != null) {
                sub.setCustomerUserId(payment.getUserId());
            }
            sub.setPaymentId(payment.getId());
            log.info("Subscription extended: tenant={} new_expiry={}", payment.getTenantId(), sub.getExpiresAt());
        } else {
            // Create new subscription
            sub = new Subscription();
            sub.setTenantId(payment.getTenantId());
            sub.setPlan(payment.getPlan());
            sub.setStatus("ACTIVE");
            sub.setStartedAt(Instant.now());
            sub.setExpiresAt(Instant.now().plus(periodDays(payment), ChronoUnit.DAYS));
            sub.setPeriodEnd(sub.getExpiresAt());
            // The entitlement engine keys on the customer; a payment knows the
            // payer, so record it. Without this a paid subscription is invisible
            // to evaluation and the customer stays on Free (found 2026-11-29).
            sub.setCustomerUserId(payment.getUserId());
            sub.setPaymentId(payment.getId());
            log.info("Subscription activated: tenant={} plan={} expires={}",
                    payment.getTenantId(), payment.getPlan(), sub.getExpiresAt());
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
