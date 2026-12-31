package et.she.v3.billing;

import et.she.v3.entity.Payment;
import et.she.v3.entity.Tenant;
import et.she.v3.repository.PaymentRepository;
import et.she.v3.repository.SubscriptionRepository;
import et.she.v3.repository.TenantRepository;
import et.she.v3.security.TenantContextInterceptor;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.lang.reflect.Field;
import java.math.BigDecimal;
import java.time.Instant;
import java.time.ZoneId;
import java.time.ZonedDateTime;
import java.time.temporal.ChronoUnit;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.*;
import static org.mockito.Mockito.*;

/**
 * Regression test for the Wave 1 mop-up fix (2026-11-30).
 *
 * <p>BillingService.generateInvoiceForTenant() used to do
 * {@code p.getPlan().substring(0, 3)} inside its anyMatch idempotency check.
 * A single payment row with a NULL plan (or a plan name shorter than three
 * characters) would throw there, the loop's try/catch would log
 * "Invoice generation failed", and that tenant would get NO invoice — every
 * month, forever, until the bad row was cleaned by hand. There are zero such
 * rows today; this test keeps it that way.
 *
 * <p>It also pins the two behaviors the guard must NOT change: a B2B payment
 * from this month still blocks a second invoice, and one from last month
 * still does not.
 */
class BillingServiceNullPlanInvoiceTest {

    private TenantRepository tenantRepository;
    private PaymentRepository paymentRepository;
    private PlanPricingService planPricing;
    private BillingService billingService;

    private final UUID tenantId = UUID.fromString("11111111-2222-3333-4444-555555555555");
    private final Instant now = Instant.now();

    @BeforeEach
    void setUp() {
        tenantRepository = mock(TenantRepository.class);
        paymentRepository = mock(PaymentRepository.class);
        planPricing = mock(PlanPricingService.class);
        // JobLocks mock added with the QUA-01 distributed-lock fix.
        et.she.v3.scheduled.JobLocks jobLocks = mock(et.she.v3.scheduled.JobLocks.class);
        when(jobLocks.tryAcquire(org.mockito.ArgumentMatchers.anyString())).thenReturn(true);
        billingService = new BillingService(
                tenantRepository,
                paymentRepository,
                mock(SubscriptionRepository.class),
                mock(TenantContextInterceptor.class),
                planPricing,
                jobLocks,
                // QUA-06 — per-tenant TransactionTemplate. A REAL template over
                // a no-op PlatformTransactionManager: the tests call the public
                // sweep generateB2BInvoices(), so the callbacks must actually
                // run (a Mockito mock would silently skip all the work).
                new org.springframework.transaction.support.TransactionTemplate(
                        new org.springframework.transaction.PlatformTransactionManager() {
                            @Override public org.springframework.transaction.TransactionStatus getTransaction(
                                    org.springframework.transaction.TransactionDefinition definition) {
                                return new org.springframework.transaction.support.SimpleTransactionStatus();
                            }
                            @Override public void commit(
                                    org.springframework.transaction.TransactionStatus status) { }
                            @Override public void rollback(
                                    org.springframework.transaction.TransactionStatus status) { }
                        }));

        Tenant tenant = new Tenant();
        tenant.setId(tenantId);
        tenant.setPlan("B2B_STANDARD");
        tenant.setStatus("ACTIVE");
        when(tenantRepository.findAll()).thenReturn(List.of(tenant));

        // B2B_STANDARD has a published list price, so the B-04 skip does not fire
        when(planPricing.monthlyPrice("B2B_STANDARD")).thenReturn(Optional.of(new BigDecimal("900")));
    }

    private Payment historyRow(String plan, Instant createdAt) throws Exception {
        Payment p = new Payment();
        p.setId(UUID.randomUUID());
        p.setTenantId(tenantId);
        p.setUserId(null);
        p.setPlan(plan);
        p.setStatus("PAID");
        p.setAmountEtb(new BigDecimal("900"));
        setField(p, "createdAt", createdAt);
        return p;
    }

    @Test
    @DisplayName("A NULL-plan payment row in history must not break invoice generation")
    void nullPlanRowDoesNotStopInvoicing() throws Exception {
        // The landmine: a payment with plan=NULL created this month.
        when(paymentRepository.findAllByTenantId(tenantId))
                .thenReturn(List.of(historyRow(null, now.minus(1, ChronoUnit.HOURS))));

        billingService.generateB2BInvoices();

        // Old code: NPE inside anyMatch -> caught by the loop -> no invoice,
        // month after month. New code: the row is ignored and the invoice is
        // still generated.
        ArgumentCaptor<Payment> saved = ArgumentCaptor.forClass(Payment.class);
        verify(paymentRepository, times(1)).save(saved.capture());
        assertEquals("PENDING", saved.getValue().getStatus());
        assertEquals("B2B_STANDARD", saved.getValue().getPlan());
        assertEquals(0, new BigDecimal("900").compareTo(saved.getValue().getAmountEtb()));
        assertNull(saved.getValue().getUserId(), "B2B invoice is tenant-level: userId must stay NULL");
    }

    @Test
    @DisplayName("A short plan name ('B2') must not throw out of bounds either")
    void shortPlanNameDoesNotStopInvoicing() throws Exception {
        when(paymentRepository.findAllByTenantId(tenantId))
                .thenReturn(List.of(historyRow("B2", now.minus(1, ChronoUnit.HOURS))));

        assertDoesNotThrow(() -> billingService.generateB2BInvoices());
        verify(paymentRepository, times(1)).save(any(Payment.class));
    }

    private static final ZoneId ADDIS_ZONE = ZoneId.of("Africa/Addis_Ababa");

    /** Start of the current billing month in the service's Addis Ababa zone. */
    private static Instant addisMonthStart(Instant ref) {
        return ZonedDateTime.ofInstant(ref, ADDIS_ZONE)
                .withDayOfMonth(1).withHour(0).withMinute(0).withSecond(0).withNano(0)
                .toInstant();
    }

    @Test
    @DisplayName("A B2B payment from THIS month still blocks a second invoice (idempotency kept)")
    void b2bPaymentThisMonthStillBlocks() throws Exception {
        // Anchor to the Addis month boundary, not a fixed "2 hours ago": in the
        // first ~3 hours after month rollover in Addis (UTC+3), now.minus(2h)
        // lands in the PREVIOUS month and fails this test even though the
        // idempotency logic is correct. monthStart + 1s is always inside the
        // current billing month and after monthStart.
        Instant thisMonth = addisMonthStart(now).plusSeconds(1);
        when(paymentRepository.findAllByTenantId(tenantId))
                .thenReturn(List.of(historyRow("B2B_STANDARD", thisMonth)));

        billingService.generateB2BInvoices();

        verify(paymentRepository, never()).save(any(Payment.class));
    }

    @Test
    @DisplayName("A B2B payment from LAST month does not block this month's invoice")
    void b2bPaymentLastMonthDoesNotBlock() throws Exception {
        // 1 second before the Addis month boundary is always the previous month,
        // regardless of the day-of-month or wall-clock hour.
        Instant lastMonth = addisMonthStart(now).minusSeconds(1);
        when(paymentRepository.findAllByTenantId(tenantId))
                .thenReturn(List.of(historyRow("B2B_STANDARD", lastMonth)));

        billingService.generateB2BInvoices();

        verify(paymentRepository, times(1)).save(any(Payment.class));
    }

    @Test
    @DisplayName("A B2C user payment this month does not block the tenant invoice")
    void b2cUserPaymentDoesNotBlock() throws Exception {
        // User-level payments under the same tenant carry B2C_* plans and a
        // userId; they must not be mistaken for tenant-level B2B invoices.
        Payment b2c = historyRow("B2C_PREMIUM", now.minus(1, ChronoUnit.HOURS));
        b2c.setUserId(UUID.randomUUID());
        when(paymentRepository.findAllByTenantId(tenantId)).thenReturn(List.of(b2c));

        billingService.generateB2BInvoices();

        verify(paymentRepository, times(1)).save(any(Payment.class));
    }

    private static void setField(Object target, String name, Object value) throws Exception {
        Field f = target.getClass().getDeclaredField(name);
        f.setAccessible(true);
        f.set(target, value);
    }
}
