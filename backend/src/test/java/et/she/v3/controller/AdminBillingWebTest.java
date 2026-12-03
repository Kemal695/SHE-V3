package et.she.v3.controller;

import et.she.v3.billing.BillingService;
import et.she.v3.config.SecurityConfig;
import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.payment.PaymentService;
import et.she.v3.security.JwtService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * QUA-13 — exact JSON-shape pins for the admin billing console endpoints after
 * their hand-built Map.of(...)/HashMap responses were replaced with DTO
 * records (and the mark-paid SUPER_ADMIN gate moved to SecurityConfig in
 * QUA-12). The wire format must stay identical: same fields, same nesting,
 * ""-defaults for null paid_at/chapa_ref, explicit null active_subscription.
 */
@WebMvcTest(controllers = AdminBillingController.class)
@Import(SecurityConfig.class)
class AdminBillingWebTest {

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;
    @MockitoBean et.she.v3.security.TenantContextInterceptor tenantContextInterceptor;

    @MockitoBean BillingService billingService;
    @MockitoBean et.she.v3.billing.PlanPricingService planPricing;
    @MockitoBean et.she.v3.billing.SubscriptionLifecycleService lifecycle;
    @MockitoBean et.she.v3.billing.ManualActivationService manualActivation;
    @MockitoBean PaymentService paymentService;

    private static final UUID TENANT_ID  = UUID.fromString("44444444-4444-4444-4444-444444444444");
    private static final UUID PAYMENT_ID = UUID.fromString("66666666-6666-6666-6666-666666666666");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    // ── invoice list ─────────────────────────────────────────────────────────

    @Test
    @DisplayName("GET invoices — exact row shape incl. \"\" defaults for null paid_at/chapa_ref")
    void invoiceListShape() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        when(billingService.paymentsForTenant(TENANT_ID)).thenReturn(List.of(
                payment("PENDING", null, null),
                payment("SUCCESS", Instant.parse("2026-12-01T08:00:00Z"), "chapa-xyz")));

        mockMvc.perform(get("/api/admin/billing/invoices").header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.length()").value(2))
                .andExpect(jsonPath("$.data[0].id").value(PAYMENT_ID.toString()))
                .andExpect(jsonPath("$.data[0].amount_etb").value("900"))
                .andExpect(jsonPath("$.data[0].plan").value("B2C_PREMIUM"))
                .andExpect(jsonPath("$.data[0].status").value("PENDING"))
                .andExpect(jsonPath("$.data[0].created_at").value("2026-11-30T09:00:00Z"))
                .andExpect(jsonPath("$.data[0].paid_at").value(""))
                .andExpect(jsonPath("$.data[0].chapa_ref").value(""))
                .andExpect(jsonPath("$.data[1].paid_at").value("2026-12-01T08:00:00Z"))
                .andExpect(jsonPath("$.data[1].chapa_ref").value("chapa-xyz"));
    }

    // ── invoice detail ───────────────────────────────────────────────────────

    @Test
    @DisplayName("GET invoice detail — exact shape incl. checkout_url")
    void invoiceDetailShape() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        Payment p = payment("PENDING", null, null);
        p.setCheckoutUrl("https://checkout.chapa.co/x");
        when(billingService.paymentById(PAYMENT_ID)).thenReturn(p);

        mockMvc.perform(get("/api/admin/billing/invoices/{id}", PAYMENT_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.id").value(PAYMENT_ID.toString()))
                .andExpect(jsonPath("$.data.amount_etb").value("900"))
                .andExpect(jsonPath("$.data.plan").value("B2C_PREMIUM"))
                .andExpect(jsonPath("$.data.status").value("PENDING"))
                .andExpect(jsonPath("$.data.created_at").value("2026-11-30T09:00:00Z"))
                .andExpect(jsonPath("$.data.paid_at").value(""))
                .andExpect(jsonPath("$.data.chapa_ref").value(""))
                .andExpect(jsonPath("$.data.checkout_url").value("https://checkout.chapa.co/x"));
    }

    // ── overview ─────────────────────────────────────────────────────────────

    @Test
    @DisplayName("GET overview — KPI shape; no active plan → active_subscription key omitted (non_null inclusion)")
    void overviewShapeWithNoActiveSubscription() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        when(billingService.paymentsForTenant(TENANT_ID)).thenReturn(List.of(payment("PENDING", null, null)));
        when(billingService.subscriptionsForTenant(TENANT_ID)).thenReturn(List.of());

        mockMvc.perform(get("/api/admin/billing/overview").header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.mrr_etb").value("0"))
                .andExpect(jsonPath("$.data.outstanding_etb").value("900"))
                .andExpect(jsonPath("$.data.next_invoice_date").isNotEmpty())
                .andExpect(jsonPath("$.data.total_payments").value(1))
                // No active plan → the key is ABSENT, not null: the app-wide
                // spring.jackson.default-property-inclusion: non_null (application.yml,
                // unchanged since P2) omits null values on the wire — the old
                // HashMap put("active_subscription", null) serialized to the same
                // omission, so this pins the pre-QUA-13 byte-level wire format.
                .andExpect(jsonPath("$.data.active_subscription").doesNotExist());
    }

    @Test
    @DisplayName("GET overview — active subscription embeds {plan, expires_at}")
    void overviewShapeWithActiveSubscription() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        Subscription sub = new Subscription();
        sub.setStatus("ACTIVE");
        sub.setPlan("B2C_FAMILY");
        sub.setExpiresAt(Instant.parse("2027-01-01T00:00:00Z"));
        when(billingService.paymentsForTenant(TENANT_ID)).thenReturn(List.of());
        when(billingService.subscriptionsForTenant(TENANT_ID)).thenReturn(List.of(sub));
        when(planPricing.monthlyPrice("B2C_FAMILY")).thenReturn(Optional.of(new BigDecimal("700")));

        mockMvc.perform(get("/api/admin/billing/overview").header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.mrr_etb").value("700"))
                .andExpect(jsonPath("$.data.outstanding_etb").value("0"))
                .andExpect(jsonPath("$.data.total_payments").value(0))
                .andExpect(jsonPath("$.data.active_subscription.plan").value("B2C_FAMILY"))
                .andExpect(jsonPath("$.data.active_subscription.expires_at").value("2027-01-01T00:00:00Z"));
    }

    // ── mark-paid (incl. the moved SUPER_ADMIN gate) ─────────────────────────

    @Test
    @DisplayName("mark-paid: PLATFORM_ADMIN gets the exact old 403 envelope — the gate moved to SecurityConfig")
    void markPaidGateDeniesPlatformAdmin() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(post("/api/admin/billing/invoices/{id}/mark-paid", PAYMENT_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"payment_method\":\"bank\"}"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("RBAC_SUPER_ADMIN_REQUIRED"))
                .andExpect(jsonPath("$.error.message").value("Only SUPER_ADMIN can manually mark invoices as paid"));

        verify(paymentService, never()).completeManuallyMarkedPayment(any(), any());
    }

    @Test
    @DisplayName("mark-paid: SUPER_ADMIN passes the gate — exact acknowledgement shape")
    void markPaidShape() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        Payment unpaid = payment("PENDING", null, null);
        Payment paid = payment("SUCCESS", Instant.parse("2026-12-02T10:00:00Z"), "manual:bank:" + PAYMENT_ID);
        // First lookup resolves the invoice, second re-reads it after granting.
        when(billingService.paymentById(PAYMENT_ID)).thenReturn(unpaid).thenReturn(paid);
        when(paymentService.completeManuallyMarkedPayment(eq(PAYMENT_ID), eq("manual:bank:" + PAYMENT_ID)))
                .thenReturn(true);

        mockMvc.perform(post("/api/admin/billing/invoices/{id}/mark-paid", PAYMENT_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"payment_method\":\"bank\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.id").value(PAYMENT_ID.toString()))
                .andExpect(jsonPath("$.data.status").value("SUCCESS"))
                .andExpect(jsonPath("$.data.paid_at").value("2026-12-02T10:00:00Z"))
                .andExpect(jsonPath("$.data.marked_by").value("admin@she.et"))
                .andExpect(jsonPath("$.data.granted").value(true));
    }

    // ── fixtures ────────────────────────────────────────────────────────────

    private Payment payment(String status, Instant paidAt, String chapaRef) {
        Payment p = new Payment();
        p.setId(PAYMENT_ID);
        p.setTenantId(TENANT_ID);
        p.setAmountEtb(new BigDecimal("900"));
        p.setPlan("B2C_PREMIUM");
        p.setStatus(status);
        p.setCreatedAt(Instant.parse("2026-11-30T09:00:00Z"));
        p.setPaidAt(paidAt);
        p.setChapaRef(chapaRef);
        return p;
    }

    private void givenTokenRole(String platformRole) {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "33333333-3333-3333-3333-333333333333");
        claims.put("email", "admin@she.et");
        claims.put("platform_role", platformRole);
        claims.put("tenant_id", TENANT_ID.toString());
        claims.put("tenant_role", "TENANT_ADMIN");
        claims.put("jti", "jti-test");
        claims.put("type", "access");
        claims.put("token_version", 0L);
        when(jwtService.decode("tok-" + platformRole)).thenReturn(claims);
    }
}
