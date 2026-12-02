package et.she.v3.billing;

import et.she.v3.entity.Payment;
import et.she.v3.entity.Tenant;
import et.she.v3.repository.PaymentRepository;
import et.she.v3.repository.SubscriptionRepository;
import et.she.v3.repository.TenantRepository;
import et.she.v3.scheduled.JobLocks;
import et.she.v3.security.TenantContextInterceptor;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;

import java.math.BigDecimal;
import java.util.List;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doReturn;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.times;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * QUA-02 (2026-12) — behavioural test for the Wave 11 / QUA-06 sweep structure:
 * one tenant's failure must not stop the other tenants' invoices.
 *
 * <p>Before the restructure the sweep ran as ONE class-level transaction: a
 * single poisoned tenant marked the whole sweep rollback-only while the
 * per-tenant catch made it LOOK like the rest had committed — every tenant
 * silently lost that month's invoice. The restructure (short list transaction
 * + per-tenant {@code TransactionTemplate} commits) makes each tenant's
 * failure independent. This test pins exactly that behaviour: tenant A's
 * per-tenant work throws, and tenant B still gets its invoice in the same
 * sweep.</p>
 *
 * <p>It also pins the per-tenant RLS context: the tenant list is read with a
 * platform-admin GUC (setRlsGucs(zero-uuid, true)), and each tenant's own
 * invoice transaction re-scopes to that tenant (setRlsGucs(tenant, false)).</p>
 */
class BillingServicePoisonTenantSweepTest {

    private TenantRepository tenantRepository;
    private PaymentRepository paymentRepository;
    private PlanPricingService planPricing;
    private TenantContextInterceptor tenantContextInterceptor;
    private BillingService billingService;

    private final UUID poisonTenantId = UUID.fromString("aaaaaaaa-0000-0000-0000-00000000000a");
    private final UUID healthyTenantId = UUID.fromString("bbbbbbbb-0000-0000-0000-00000000000b");

    @BeforeEach
    void setUp() {
        tenantRepository = mock(TenantRepository.class);
        paymentRepository = mock(PaymentRepository.class);
        planPricing = mock(PlanPricingService.class);
        tenantContextInterceptor = mock(TenantContextInterceptor.class);
        JobLocks jobLocks = mock(JobLocks.class);
        when(jobLocks.tryAcquire(anyString())).thenReturn(true);

        // Real TransactionTemplate over a no-op PlatformTransactionManager, so
        // the per-tenant callbacks actually execute (same idiom as
        // BillingServiceNullPlanInvoiceTest).
        billingService = new BillingService(
                tenantRepository,
                paymentRepository,
                mock(SubscriptionRepository.class),
                tenantContextInterceptor,
                planPricing,
                jobLocks,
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

        Tenant poison = new Tenant();
        poison.setId(poisonTenantId);
        poison.setPlan("B2B_POISON");
        poison.setStatus("ACTIVE");

        Tenant healthy = new Tenant();
        healthy.setId(healthyTenantId);
        healthy.setPlan("B2B_STANDARD");
        healthy.setStatus("ACTIVE");

        // Sweep order matters for the assertion "the poison comes first and the
        // sweep still continues past it".
        when(tenantRepository.findAll()).thenReturn(List.of(poison, healthy));

        // The poison: tenant A blows up inside its own per-tenant transaction
        // (pricing lookup throws — any per-tenant failure shape is equivalent).
        when(planPricing.monthlyPrice("B2B_POISON"))
                .thenThrow(new IllegalStateException("pricing source down"));
        when(planPricing.monthlyPrice("B2B_STANDARD"))
                .thenReturn(Optional.of(new BigDecimal("900")));
    }

    @Test
    @DisplayName("One poisoned tenant must not stop the other tenants' invoices (QUA-06 structure)")
    void poisonTenantDoesNotStopTheSweep() {
        billingService.generateB2BInvoices();

        // The healthy tenant still got its invoice, despite the poison tenant
        // being processed FIRST and throwing inside its own transaction.
        ArgumentCaptor<Payment> saved = ArgumentCaptor.forClass(Payment.class);
        verify(paymentRepository, times(1)).save(saved.capture());
        assertEquals(healthyTenantId, saved.getValue().getTenantId(),
                "only the healthy tenant may be invoiced");
        assertEquals("B2B_STANDARD", saved.getValue().getPlan());
    }

    @Test
    @DisplayName("Per-tenant RLS context: list read as platform admin, each invoice scoped to its tenant")
    void perTenantRlsContextIsApplied() {
        billingService.generateB2BInvoices();

        // The tenant LIST is read inside the platform-admin window...
        verify(tenantContextInterceptor, times(1))
                .setRlsGucs(UUID.fromString("00000000-0000-0000-0000-000000000000"), true);
        // ...and BOTH tenants' invoice transactions re-scope to the tenant
        // itself — including the poisoned one (the re-scope happens before the
        // work that throws).
        verify(tenantContextInterceptor, times(1)).setRlsGucs(poisonTenantId, false);
        verify(tenantContextInterceptor, times(1)).setRlsGucs(healthyTenantId, false);
        // Total: 1 platform-admin window + 2 per-tenant scopes = 3 — nothing else.
        verify(tenantContextInterceptor, times(3)).setRlsGucs(any(), org.mockito.ArgumentMatchers.anyBoolean());
    }

    @Test
    @DisplayName("A tenant whose plan has no published price is skipped, not a sweep failure")
    void unpublishedPlanIsSkippedQuietly() {
        // Healthy tenant switches to a custom-priced plan: skipped with a
        // warning by design (B-04), no exception, and no other tenant affected.
        // doReturn style: the @BeforeEach stub for B2B_POISON throws, and
        // when(...) would trigger it during re-stubbing.
        doReturn(Optional.empty()).when(planPricing).monthlyPrice("B2B_POISON");
        doReturn(Optional.empty()).when(planPricing).monthlyPrice("B2B_STANDARD");

        org.junit.jupiter.api.Assertions.assertDoesNotThrow(
                () -> billingService.generateB2BInvoices());
        verify(paymentRepository, org.mockito.Mockito.never()).save(any(Payment.class));
    }
}
