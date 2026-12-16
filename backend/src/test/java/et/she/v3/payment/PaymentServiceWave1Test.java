package et.she.v3.payment;

import et.she.v3.billing.PlanPricingService;
import et.she.v3.billing.SubscriptionLifecycleService;
import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.errors.SheException;
import et.she.v3.notification.NotificationService;
import et.she.v3.repository.PaymentRepository;
import et.she.v3.repository.SubscriptionRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.websocket.WsEventBus;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.jdbc.core.RowCallbackHandler;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionStatus;
import org.springframework.transaction.support.TransactionTemplate;

import java.lang.reflect.Field;
import java.math.BigDecimal;
import java.time.Instant;
import java.time.temporal.ChronoUnit;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * Wave 1 regression tests for the payment-completion path (2026-11-30).
 *
 * <p>These encode the three revenue-loop P0s from the V3.4 repo review as
 * executable facts, so a regression is a red test instead of a lost sale:
 *
 * <ul>
 *   <li><b>P0-2</b> — a backfilled Free customer who pays for Premium must
 *       land on Premium (plan AND plan_version), not Free-with-more-days.</li>
 *   <li><b>P0-3</b> — a renewal after the lifecycle sweep (EXPIRED / PAST_DUE
 *       row) must revive that row, not INSERT a second one that dies on
 *       uq_subscription_customer.</li>
 *   <li><b>B-01</b> — a second completion of the same payment (double admin
 *       click, or verify racing the webhook) must grant nothing.</li>
 * </ul>
 *
 * <p>The advisory-lock serialization itself is a Postgres behavior and is
 * exercised on staging (the W1 acceptance run); these tests pin the logic that
 * runs inside the lock.
 */
class PaymentServiceWave1Test {

    private ChapaClient chapaClient;
    private PaymentRepository paymentRepository;
    private SubscriptionRepository subscriptionRepository;
    private SubscriptionLifecycleService lifecycle;
    private JdbcTemplate jdbc;
    private UserRepository userRepository;
    private StringRedisTemplate redis;
    private TenantContextInterceptor tenantContext;
    private WsEventBus wsEventBus;
    private NotificationService notificationService;
    private PlanPricingService planPricing;
    private et.she.v3.audit.AuditService auditService;
    private et.she.v3.entitlement.QuotaSweepService quotaSweep;
    private PaymentService service;

    private final UUID paymentId = UUID.randomUUID();
    private final UUID tenantId = UUID.randomUUID();
    private final UUID customerId = UUID.randomUUID();

    @BeforeEach
    void setUp() throws Exception {
        chapaClient = mock(ChapaClient.class);
        paymentRepository = mock(PaymentRepository.class);
        subscriptionRepository = mock(SubscriptionRepository.class);
        lifecycle = mock(SubscriptionLifecycleService.class);
        jdbc = mock(JdbcTemplate.class);
        userRepository = mock(UserRepository.class);
        redis = mock(StringRedisTemplate.class);
        tenantContext = mock(TenantContextInterceptor.class);
        wsEventBus = mock(WsEventBus.class);
        notificationService = mock(NotificationService.class);
        planPricing = mock(PlanPricingService.class);

        // A TransactionTemplate over a no-op manager: the callback runs
        // synchronously, which is exactly what the logic-under-test needs.
        PlatformTransactionManager ptm = mock(PlatformTransactionManager.class);
        when(ptm.getTransaction(any(TransactionTemplate.class)))
                .thenReturn(mock(TransactionStatus.class));

        // AuditService mock added with the SEC-06/QUA-11 fix (payment.completed row).
        auditService = mock(et.she.v3.audit.AuditService.class);
        // QuotaSweepService mock (the "paid but devices still paused" fix):
        // a completed payment must reconcile the customer's quota locks NOW,
        // not at the 03:30 UTC nightly sweep.
        quotaSweep = mock(et.she.v3.entitlement.QuotaSweepService.class);
        service = new PaymentService(chapaClient, paymentRepository, subscriptionRepository,
                lifecycle, jdbc, userRepository, redis, tenantContext, wsEventBus,
                notificationService, planPricing, ptm, auditService, quotaSweep);

        @SuppressWarnings("unchecked")
        ValueOperations<String, String> ops = mock(ValueOperations.class);
        when(redis.opsForValue()).thenReturn(ops);

        setField(service, "webhookSecret", "test-secret");
    }

    private static void setField(Object target, String name, Object value) throws Exception {
        Field f = target.getClass().getDeclaredField(name);
        f.setAccessible(true);
        f.set(target, value);
    }

    private Payment pendingPaymentFor(String plan) {
        Payment p = new Payment();
        p.setId(paymentId);
        p.setTenantId(tenantId);
        p.setUserId(customerId);
        p.setIdempotencyKey(UUID.randomUUID());
        p.setAmountEtb(new BigDecimal("900.00"));
        p.setPlan(plan);
        p.setBillingCycle("MONTHLY");
        p.setStatus("PENDING");
        return p;
    }

    private Subscription subscription(String plan, String status) {
        Subscription s = new Subscription();
        s.setTenantId(tenantId);
        s.setCustomerUserId(customerId);
        s.setPlan(plan);
        s.setStatus(status);
        s.setStartedAt(Instant.now().minus(60, ChronoUnit.DAYS));
        s.setExpiresAt(Instant.now().minus(2, ChronoUnit.DAYS));
        s.setPeriodEnd(Instant.now().minus(2, ChronoUnit.DAYS));
        return s;
    }

    /** Route a manual completion through the public claim method. */
    private boolean completeManually(Payment payment) {
        when(paymentRepository.findById(paymentId)).thenReturn(Optional.of(payment));
        return service.completeManuallyMarkedPayment(paymentId, "manual:bank:" + paymentId);
    }

    // =========================================================================
    // P0-2 — the extend branch must set the plan the customer paid for
    // =========================================================================

    @Test
    @DisplayName("P0-2: backfilled Free customer pays for Premium -> plan and plan_version change")
    void upgradeSetsPlanAndVersion() {
        Payment payment = pendingPaymentFor("B2C_PREMIUM");
        Subscription free = subscription("B2C_FREE", "ACTIVE");
        free.setExpiresAt(Instant.now().plus(10, ChronoUnit.DAYS));   // still running
        free.setPeriodEnd(free.getExpiresAt());

        when(subscriptionRepository.findByCustomerUserId(customerId))
                .thenReturn(Optional.of(free));
        when(planPricing.publishedPrice("B2C_PREMIUM"))
                .thenReturn(Optional.of(new PlanPricingService.PublishedPrice(
                        2, new BigDecimal("900.00"), new BigDecimal("7560.00"))));
        when(jdbc.update(anyString(), any(Object[].class))).thenReturn(1);

        assertTrue(completeManually(payment));

        ArgumentCaptor<Subscription> cap = ArgumentCaptor.forClass(Subscription.class);
        verify(subscriptionRepository).save(cap.capture());
        Subscription saved = cap.getValue();

        assertSame(free, saved, "the existing row must be extended, not replaced");
        assertEquals("B2C_PREMIUM", saved.getPlan(), "P0-2: the paid plan must be granted");
        assertEquals(2, saved.getPlanVersion(), "P0-2: the published plan_version must be granted");
        assertEquals("ACTIVE", saved.getStatus());
        assertTrue(saved.getExpiresAt().isAfter(Instant.now().plus(39, ChronoUnit.DAYS)),
                "extension = remaining 10 days + 30 paid days");
    }

    @Test
    @DisplayName("P0-2: renewal of the same plan is a no-op on plan but still extends")
    void samePlanRenewalKeepsPlan() {
        Payment payment = pendingPaymentFor("B2C_PREMIUM");
        Subscription premium = subscription("B2C_PREMIUM", "ACTIVE");
        premium.setExpiresAt(Instant.now().plus(5, ChronoUnit.DAYS));

        when(subscriptionRepository.findByCustomerUserId(customerId))
                .thenReturn(Optional.of(premium));
        when(planPricing.publishedPrice("B2C_PREMIUM"))
                .thenReturn(Optional.of(new PlanPricingService.PublishedPrice(
                        1, new BigDecimal("900.00"), new BigDecimal("7560.00"))));
        when(jdbc.update(anyString(), any(Object[].class))).thenReturn(1);

        assertTrue(completeManually(payment));

        ArgumentCaptor<Subscription> cap = ArgumentCaptor.forClass(Subscription.class);
        verify(subscriptionRepository).save(cap.capture());
        assertEquals("B2C_PREMIUM", cap.getValue().getPlan());
        assertEquals(1, cap.getValue().getPlanVersion());
        assertTrue(cap.getValue().getExpiresAt().isAfter(Instant.now().plus(34, ChronoUnit.DAYS)));
    }

    // =========================================================================
    // P0-3 — renewal after the sweep must revive the swept row
    // =========================================================================

    @Test
    @DisplayName("P0-3: EXPIRED subscription is revived in place, not duplicated")
    void expiredRenewalRevivesRow() {
        Payment payment = pendingPaymentFor("B2C_PREMIUM");
        Subscription expired = subscription("B2C_PREMIUM", "EXPIRED");
        expired.setCancelledAt(Instant.now().minus(1, ChronoUnit.DAYS));
        expired.setGraceUntil(Instant.now().minus(1, ChronoUnit.DAYS));

        when(subscriptionRepository.findByCustomerUserId(customerId))
                .thenReturn(Optional.of(expired));
        when(planPricing.publishedPrice("B2C_PREMIUM"))
                .thenReturn(Optional.of(new PlanPricingService.PublishedPrice(
                        1, new BigDecimal("900.00"), new BigDecimal("7560.00"))));
        when(jdbc.update(anyString(), any(Object[].class))).thenReturn(1);

        assertTrue(completeManually(payment));

        // The lookup must be state-agnostic: the ACTIVE-only lookup is what
        // made the old code fall into the INSERT branch.
        verify(subscriptionRepository).findByCustomerUserId(customerId);
        verify(subscriptionRepository, never())
                .findByCustomerUserIdAndStatus(any(), anyString());

        ArgumentCaptor<Subscription> cap = ArgumentCaptor.forClass(Subscription.class);
        verify(subscriptionRepository, times(1)).save(cap.capture());
        Subscription saved = cap.getValue();

        assertSame(expired, saved, "P0-3: the EXPIRED row must be revived, not replaced by a new row");
        assertEquals("ACTIVE", saved.getStatus());
        assertTrue(saved.getExpiresAt().isAfter(Instant.now().plus(29, ChronoUnit.DAYS)),
                "revival grants a fresh period from now");
        assertEquals(saved.getExpiresAt(), saved.getPeriodEnd(),
                "a stale period_end would let the sweep re-expire the revived row");
        assertNull(saved.getCancelledAt(), "cancellation marker must be cleared");
        assertNull(saved.getGraceUntil(), "dunning marker must be cleared");
        assertEquals("B2C_PREMIUM", saved.getPlan());
    }

    @Test
    @DisplayName("P0-3: PAST_DUE subscription (dunning) is revived by a successful payment")
    void pastDueRenewalRevivesRow() {
        Payment payment = pendingPaymentFor("B2C_PREMIUM");
        Subscription pastDue = subscription("B2C_PREMIUM", "PAST_DUE");
        pastDue.setGraceUntil(Instant.now().plus(3, ChronoUnit.DAYS));

        when(subscriptionRepository.findByCustomerUserId(customerId))
                .thenReturn(Optional.of(pastDue));
        when(planPricing.publishedPrice("B2C_PREMIUM"))
                .thenReturn(Optional.of(new PlanPricingService.PublishedPrice(
                        1, new BigDecimal("900.00"), new BigDecimal("7560.00"))));
        when(jdbc.update(anyString(), any(Object[].class))).thenReturn(1);

        assertTrue(completeManually(payment));

        ArgumentCaptor<Subscription> cap = ArgumentCaptor.forClass(Subscription.class);
        verify(subscriptionRepository).save(cap.capture());
        assertEquals("ACTIVE", cap.getValue().getStatus());
        assertNull(cap.getValue().getGraceUntil());
    }

    // =========================================================================
    // B-01 — a second completion grants nothing
    // =========================================================================

    @Test
    @DisplayName("B-01: manual claim that loses the race (0 rows updated) grants nothing")
    void losingClaimGrantsNothing() {
        Payment payment = pendingPaymentFor("B2C_PREMIUM");
        payment.setStatus("PAID");
        when(paymentRepository.findById(paymentId)).thenReturn(Optional.of(payment));

        // The atomic claim matches 0 rows: somebody else already completed it.
        when(jdbc.update(anyString(), any(Object[].class))).thenReturn(0);

        assertFalse(completeManually(payment), "a completed payment must not grant again");
        verify(subscriptionRepository, never()).save(any());
        verify(planPricing, never()).publishedPrice(anyString());
    }

    @Test
    @DisplayName("B-01: webhook duplicate (payment already PAID) returns duplicate without granting")
    void webhookDuplicateGrantsNothing() throws Exception {
        Payment paid = pendingPaymentFor("B2C_PREMIUM");
        paid.setStatus("PAID");
        when(paymentRepository.findById(paymentId)).thenReturn(Optional.of(paid));
        when(redis.hasKey(anyString())).thenReturn(false);

        String body = "{\"event\":\"charge.success\",\"tx_ref\":\"" + paymentId
                + "\",\"amount\":\"900.00\",\"reference\":\"ch-ref\",\"status\":\"success\"}";
        String signature = hmac(body);

        PaymentService.WebhookResponse resp = service.processWebhook(body, signature);

        assertEquals("duplicate", resp.status());
        verify(subscriptionRepository, never()).save(any());
        verify(wsEventBus, never()).publishSubscriptionActivated(any(), any(), anyString());
    }

    @Test
    @DisplayName("webhook amount mismatch is rejected before any side effect")
    void amountMismatchRejectsBeforeGranting() throws Exception {
        Payment payment = pendingPaymentFor("B2C_PREMIUM");
        when(paymentRepository.findById(paymentId)).thenReturn(Optional.of(payment));
        when(redis.hasKey(anyString())).thenReturn(false);

        String body = "{\"event\":\"charge.success\",\"tx_ref\":\"" + paymentId
                + "\",\"amount\":\"150.00\",\"reference\":\"ch-ref\",\"status\":\"success\"}";
        String signature = hmac(body);

        SheException ex = assertThrows(SheException.class,
                () -> service.processWebhook(body, signature));
        assertEquals("PAYMENT_AMOUNT_INVALID", ex.getCode());
        verify(jdbc, never()).update(anyString(), any(Object[].class));
        verify(subscriptionRepository, never()).save(any());
    }

    @Test
    @DisplayName("webhook success path: claims, grants, publishes, records the notification")
    void webhookSuccessClaimsAndGrants() throws Exception {
        Payment payment = pendingPaymentFor("B2C_PREMIUM");
        Subscription free = subscription("B2C_FREE", "ACTIVE");

        when(paymentRepository.findById(paymentId)).thenReturn(Optional.of(payment));
        when(subscriptionRepository.findByCustomerUserId(customerId))
                .thenReturn(Optional.of(free));
        when(planPricing.publishedPrice("B2C_PREMIUM"))
                .thenReturn(Optional.of(new PlanPricingService.PublishedPrice(
                        1, new BigDecimal("900.00"), new BigDecimal("7560.00"))));
        when(jdbc.update(anyString(), any(Object[].class))).thenReturn(1);
        when(redis.hasKey(anyString())).thenReturn(false);

        String body = "{\"event\":\"charge.success\",\"tx_ref\":\"" + paymentId
                + "\",\"amount\":\"900.00\",\"reference\":\"ch-ref\",\"status\":\"success\"}";
        String signature = hmac(body);

        PaymentService.WebhookResponse resp = service.processWebhook(body, signature);

        assertEquals("success", resp.status());
        verify(subscriptionRepository).save(any(Subscription.class));
        verify(wsEventBus).publishSubscriptionActivated(tenantId, customerId, "B2C_PREMIUM");
        // The advisory lock must be taken before the claim (serialization).
        verify(jdbc).query(eq("SELECT pg_advisory_xact_lock(hashtext(?))"),
                any(RowCallbackHandler.class), eq("pay:" + paymentId));
        // The "I paid, why are my devices still paused" regression: the webhook
        // must reconcile the customer's quota locks the moment the payment lands,
        // not at the 03:30 UTC nightly sweep.
        verify(quotaSweep).reconcileAfterPlanChange(customerId);
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    private String hmac(String body) throws Exception {
        javax.crypto.Mac mac = javax.crypto.Mac.getInstance("HmacSHA256");
        mac.init(new javax.crypto.spec.SecretKeySpec(
                "test-secret".getBytes(), "HmacSHA256"));
        byte[] raw = mac.doFinal(body.getBytes());
        StringBuilder sb = new StringBuilder();
        for (byte b : raw) sb.append(String.format("%02x", b));
        return sb.toString();
    }
}
