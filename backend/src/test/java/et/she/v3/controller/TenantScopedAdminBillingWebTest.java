package et.she.v3.controller;

import et.she.v3.billing.BillingService;
import et.she.v3.config.SecurityConfig;
import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.entity.Tenant;
import et.she.v3.security.JwtService;
import et.she.v3.tenant.ApiKeyService;
import et.she.v3.tenant.TenantService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * QUA-13 — exact JSON-shape pin for the cross-tenant billing tab after its
 * hand-built HashMap response was replaced with a DTO record. Field-compatible
 * with the caller-scoped AdminBillingController responses (that is the tab's
 * contract): summary + payments list in one round trip, explicit null
 * active_subscription when the tenant has no active plan.
 */
@WebMvcTest(controllers = TenantScopedAdminController.class)
@Import(SecurityConfig.class)
class TenantScopedAdminBillingWebTest {

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;
    @MockitoBean et.she.v3.security.TenantContextInterceptor tenantContextInterceptor;

    @MockitoBean TenantService tenantService;
    @MockitoBean BillingService billingService;
    @MockitoBean ApiKeyService apiKeyService;
    @MockitoBean et.she.v3.billing.PlanPricingService planPricing;

    private static final UUID TENANT_ID  = UUID.fromString("44444444-4444-4444-4444-444444444444");
    private static final UUID PAYMENT_ID = UUID.fromString("66666666-6666-6666-6666-666666666666");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    @Test
    @DisplayName("GET /api/admin/tenants/{id}/billing — summary + payments, no active plan → key omitted")
    void tenantBillingShape() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        when(tenantService.getTenant(TENANT_ID)).thenReturn(new Tenant());

        Payment p = new Payment();
        p.setId(PAYMENT_ID);
        p.setAmountEtb(new BigDecimal("300"));
        p.setPlan("B2C_FAMILY");
        p.setStatus("PENDING");
        p.setCreatedAt(Instant.parse("2026-11-30T09:00:00Z"));
        p.setPaidAt(null);
        p.setChapaRef(null);
        when(billingService.paymentsForTenant(TENANT_ID)).thenReturn(List.of(p));
        when(billingService.subscriptionsForTenant(TENANT_ID)).thenReturn(List.of());

        mockMvc.perform(get("/api/admin/tenants/{id}/billing", TENANT_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.mrr_etb").value("0"))
                .andExpect(jsonPath("$.data.outstanding_etb").value("300"))
                .andExpect(jsonPath("$.data.total_payments").value(1))
                // No active plan → key omitted by the app-wide non_null inclusion
                // (the old HashMap null serialized to the same omission).
                .andExpect(jsonPath("$.data.active_subscription").doesNotExist())
                .andExpect(jsonPath("$.data.payments.length()").value(1))
                .andExpect(jsonPath("$.data.payments[0].id").value(PAYMENT_ID.toString()))
                .andExpect(jsonPath("$.data.payments[0].amount_etb").value("300"))
                .andExpect(jsonPath("$.data.payments[0].plan").value("B2C_FAMILY"))
                .andExpect(jsonPath("$.data.payments[0].status").value("PENDING"))
                .andExpect(jsonPath("$.data.payments[0].created_at").value("2026-11-30T09:00:00Z"))
                .andExpect(jsonPath("$.data.payments[0].paid_at").value(""))
                .andExpect(jsonPath("$.data.payments[0].chapa_ref").value(""));
    }

    @Test
    @DisplayName("The tab stays SUPER_ADMIN-only — PLATFORM_ADMIN gets 403 (SecurityConfig matcher)")
    void platformAdminLockedOut() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(get("/api/admin/tenants/{id}/billing", TENANT_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isForbidden());
    }

    // ── fixtures ────────────────────────────────────────────────────────────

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
