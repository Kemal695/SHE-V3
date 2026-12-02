package et.she.v3.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.config.SecurityConfig;
import et.she.v3.security.filters.RateLimitFilter;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.test.web.servlet.MockMvc;

import java.util.HashMap;
import java.util.Map;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * P0-6 regression test (V3.4 review): the admin console must be gated by
 * platform role, not just "has any JWT".
 *
 * <p>Before this fix, {@code SecurityConfig} ended at
 * {@code anyRequest().authenticated()}: every logged-in USER could call
 * user-disable, reset-MFA, the billing overview, feature flags, the audit
 * log, impersonation, and the cross-tenant views — all six admin controllers
 * plus ImpersonationController live under {@code /api/admin/**}.
 *
 * <p>This test loads the REAL {@link SecurityConfig} chain (only
 * {@link JwtService} is mocked, so the filter runs as production code) and
 * drives it with crafted claims per role. A probe controller stands in for
 * the admin endpoints: the unit under test is the authorization rule, not
 * any controller's business logic.
 */
@WebMvcTest(controllers = AdminAuthWebTest.ProbeController.class)
@Import({SecurityConfig.class, AdminAuthWebTest.ProbeController.class})
class AdminAuthWebTest {

    @Autowired MockMvc mockMvc;
    @Autowired ObjectMapper objectMapper;

    @MockitoBean JwtService jwtService;
    // SEC-01/SEC-02 fixes added these dependencies to SecurityConfig's
    // filter chain: InternalTokenFilter (needs SheProperties) and
    // JwtAuthenticationFilter (needs TokenBlacklistService).
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    // The slice instantiates every @Component filter and MockMvc runs the REAL
    // chain (unlike AuthControllerWebTest, which disables filters) — so the
    // real RateLimitFilter runs against a mocked Redis. ValueOperations is
    // stubbed to return null from increment(), which the filter treats as
    // "no count available" and allows the request.
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean org.springframework.data.redis.core.ValueOperations<String, String> valueOperations;

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    /** Stands in for the admin controllers — the matcher is what's under test. */
    @org.springframework.web.bind.annotation.RestController
    static class ProbeController {
        @org.springframework.web.bind.annotation.GetMapping("/api/admin/users")
        public Map<String, Object> users() { return Map.of("probe", "admin-users"); }

        @org.springframework.web.bind.annotation.GetMapping("/api/admin/tenants/{id}/billing")
        public Map<String, Object> tenantBilling() { return Map.of("probe", "tenant-billing"); }

        @org.springframework.web.bind.annotation.GetMapping("/api/admin/impersonate/{userId}")
        public Map<String, Object> impersonate() { return Map.of("probe", "impersonate"); }

        @org.springframework.web.bind.annotation.GetMapping("/api/v3/me")
        public Map<String, Object> me() { return Map.of("probe", "me"); }
    }

    // ── the P0-6 pins ─────────────────────────────────────────────────────────

    @Test
    @DisplayName("A plain USER token gets 403 RBAC_FORBIDDEN on /api/admin/** — the P0-6 hole, closed")
    void plainUserIsForbiddenFromAdminConsole() throws Exception {
        givenTokenRole("USER");

        mockMvc.perform(get("/api/admin/users").header("Authorization", "Bearer tok-USER"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("RBAC_FORBIDDEN"));
    }

    @Test
    @DisplayName("No token at all gets 401 on /api/admin/** (authenticated, still not authorized)")
    void anonymousIsUnauthorized() throws Exception {
        mockMvc.perform(get("/api/admin/users"))
                .andExpect(status().isUnauthorized());
    }

    @Test
    @DisplayName("An invalid token gets the 401 JSON envelope from the filter")
    void invalidTokenGetsUnauthorizedEnvelope() throws Exception {
        when(jwtService.decode("tok-bad")).thenThrow(
                new et.she.v3.errors.SheException("AUTH_TOKEN_INVALID", "bad", 401));

        mockMvc.perform(get("/api/admin/users").header("Authorization", "Bearer tok-bad"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error.code").value("AUTH_TOKEN_INVALID"));
    }

    @Test
    @DisplayName("PLATFORM_ADMIN reaches the console (users/billing/flags/audit-log/devices)")
    void platformAdminAllowed() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(get("/api/admin/users").header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.probe").value("admin-users"));
    }

    @Test
    @DisplayName("SUPER_ADMIN reaches the console too")
    void superAdminAllowed() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        mockMvc.perform(get("/api/admin/users").header("Authorization", "Bearer tok-SUPER_ADMIN"))
                .andExpect(status().isOk());
    }

    @Test
    @DisplayName("PLATFORM_ADMIN is STILL locked out of cross-tenant views (SUPER_ADMIN-only by design)")
    void platformAdminLockedOutOfTenantScopedViews() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(get("/api/admin/tenants/11111111-1111-1111-1111-111111111111/billing")
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("RBAC_FORBIDDEN"));
    }

    @Test
    @DisplayName("SUPER_ADMIN reaches the cross-tenant views")
    void superAdminReachesTenantScopedViews() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        mockMvc.perform(get("/api/admin/tenants/11111111-1111-1111-1111-111111111111/billing")
                        .header("Authorization", "Bearer tok-SUPER_ADMIN"))
                .andExpect(status().isOk());
    }

    @Test
    @DisplayName("Impersonation is SUPER_ADMIN-only — PLATFORM_ADMIN gets 403")
    void platformAdminCannotImpersonate() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(get("/api/admin/impersonate/22222222-2222-2222-2222-222222222222")
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isForbidden());
    }

    @Test
    @DisplayName("Impersonation works for SUPER_ADMIN")
    void superAdminCanImpersonate() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        mockMvc.perform(get("/api/admin/impersonate/22222222-2222-2222-2222-222222222222")
                        .header("Authorization", "Bearer tok-SUPER_ADMIN"))
                .andExpect(status().isOk());
    }

    // ── the guard must not over-block ─────────────────────────────────────────

    @Test
    @DisplayName("A plain USER still reaches ordinary /api/v3 endpoints (no over-blocking)")
    void plainUserStillReachesOrdinaryEndpoints() throws Exception {
        givenTokenRole("USER");

        mockMvc.perform(get("/api/v3/me").header("Authorization", "Bearer tok-USER"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.probe").value("me"));
    }

    // ── fixtures ──────────────────────────────────────────────────────────────

    /** Makes jwtService.decode("tok-<role>") return claims for that platform_role. */
    private void givenTokenRole(String platformRole) {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "33333333-3333-3333-3333-333333333333");
        claims.put("email", "probe@she.et");
        claims.put("platform_role", platformRole);
        claims.put("tenant_id", "44444444-4444-4444-4444-444444444444");
        claims.put("tenant_role", "TENANT_ADMIN");
        claims.put("jti", "jti-probe");
        claims.put("type", "access");
        claims.put("token_version", 0L);
        when(jwtService.decode("tok-" + platformRole)).thenReturn(claims);
    }
}
