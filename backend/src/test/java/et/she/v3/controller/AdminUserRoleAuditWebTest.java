package et.she.v3.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.audit.AuditService;
import et.she.v3.config.SecurityConfig;
import et.she.v3.entity.User;
import et.she.v3.repository.AuditLogRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.JwtService;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.security.filters.RateLimitFilter;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.test.web.servlet.MockMvc;

import java.util.HashMap;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * Wave 3b regression tests: the role-change endpoint is the platform's most
 * dangerous unattended surface, and until this wave it was BOTH unaudited and
 * an open privilege-escalation path — any PLATFORM_ADMIN could set
 * SUPER_ADMIN on any account (including their own), and no audit_log row was
 * written for it, or for disable/enable/anonymize/reset-MFA either.
 *
 * <p>This slice runs the REAL SecurityConfig chain (only JwtService and Redis
 * are mocked, as in AdminAuthWebTest) against the REAL AdminUserController
 * (repositories and AuditService mocked). What is pinned here:</p>
 *
 * <ol>
 *   <li>Only SUPER_ADMIN may change platform_role (the escalation hole).</li>
 *   <li>The last active SUPER_ADMIN can never be demoted or disabled (409).</li>
 *   <li>Every actual role change writes exactly one hash-chained audit row
 *       per changed dimension, with from/to and the caller's reason.</li>
 *   <li>No-op requests are not audited; tenant_role-only changes remain
 *       available to PLATFORM_ADMIN.</li>
 * </ol>
 */
@WebMvcTest(controllers = AdminUserController.class)
@Import(SecurityConfig.class)
class AdminUserRoleAuditWebTest {

    @Autowired MockMvc mockMvc;
    @Autowired ObjectMapper objectMapper;

    @MockitoBean JwtService jwtService;
    // Real filter chain: the real RateLimitFilter runs against mocked Redis
    // (see AdminAuthWebTest for why these two mocks are needed).
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;

    @MockitoBean UserRepository userRepository;
    @MockitoBean AuditLogRepository auditLogRepository;
    @MockitoBean TenantContextInterceptor tenantContextInterceptor;
    @MockitoBean AuditService auditService;
    // SEC-01/SEC-02 fixes added these dependencies to SecurityConfig's
    // filter chain: InternalTokenFilter (needs SheProperties) and
    // JwtAuthenticationFilter (needs TokenBlacklistService).
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;


    private static final UUID ADMIN_ID  = UUID.fromString("33333333-3333-3333-3333-333333333333");
    private static final UUID TARGET_ID = UUID.fromString("55555555-5555-5555-5555-555555555555");
    private static final UUID TENANT_ID = UUID.fromString("44444444-4444-4444-4444-444444444444");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    // ── the escalation hole ─────────────────────────────────────────────────

    @Test
    @DisplayName("PLATFORM_ADMIN cannot change platform_role — the self-escalation path, closed (403)")
    void platformAdminCannotChangePlatformRole() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");
        givenTargetUser("USER", null);
        // The count never gets that far, but stub it so a bug cannot pass silently.
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(2L);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"SUPER_ADMIN\"}"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("RBAC_SUPER_ADMIN_REQUIRED"));

        verify(userRepository, never()).save(any(User.class));
        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("SUPER_ADMIN promotes USER → PLATFORM_ADMIN: audited with from/to and reason")
    void promotionIsAudited() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("USER", null);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"PLATFORM_ADMIN\",\"reason\":\"new ops hire\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.platform_role").value("PLATFORM_ADMIN"));

        ArgumentCaptor<Object> details = ArgumentCaptor.forClass(Object.class);
        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.platform_role_changed"), eq("user"), eq(TARGET_ID),
                details.capture(), isNull(), isNull(), isNull());
        @SuppressWarnings("unchecked")
        Map<String, Object> d = (Map<String, Object>) details.getValue();
        assertEquals("USER", d.get("platform_role_from"));
        assertEquals("PLATFORM_ADMIN", d.get("platform_role_to"));
        assertEquals("new ops hire", d.get("reason"));
    }

    @Test
    @DisplayName("PLATFORM_ADMIN may still change tenant_role only (no escalation), audited")
    void tenantRoleChangeStaysWithPlatformAdmin() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");
        givenTargetUser("USER", null);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"tenant_role\":\"TENANT_ADMIN\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.tenant_role").value("TENANT_ADMIN"));

        verify(auditService).record(eq(TENANT_ID), eq("PLATFORM_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.tenant_role_changed"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    // ── the lockout guard ───────────────────────────────────────────────────

    @Test
    @DisplayName("Demoting the LAST active SUPER_ADMIN → 409, no save, no audit")
    void lastSuperAdminCannotBeDemoted() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("SUPER_ADMIN", null);
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(1L);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"USER\"}"))
                .andExpect(status().is(409))
                .andExpect(jsonPath("$.error.code").value("RBAC_LAST_SUPER_ADMIN"));

        verify(userRepository, never()).save(any(User.class));
        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Demoting a SUPER_ADMIN while another one is active → allowed, audited")
    void demoteAllowedWhenAnotherSuperAdminExists() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("SUPER_ADMIN", null);
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(2L);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"USER\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.platform_role").value("USER"));

        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.platform_role_changed"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    @Test
    @DisplayName("Disabling the last active SUPER_ADMIN is the same lockout → 409")
    void lastSuperAdminCannotBeDisabled() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("SUPER_ADMIN", null);
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(1L);

        mockMvc.perform(post("/api/admin/users/{id}/disable", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN"))
                .andExpect(status().is(409))
                .andExpect(jsonPath("$.error.code").value("RBAC_LAST_SUPER_ADMIN"));

        verify(userRepository, never()).save(any(User.class));
    }

    // ── audit shape ─────────────────────────────────────────────────────────

    @Test
    @DisplayName("Changing BOTH roles in one request writes two audit rows, one per dimension")
    void bothRolesChangedWriteTwoAuditRows() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("USER", "TENANT_VIEWER");

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"PLATFORM_ADMIN\",\"tenant_role\":\"TENANT_ADMIN\"}"))
                .andExpect(status().isOk());

        verify(auditService).record(any(), any(), any(),
                eq("admin.user.platform_role_changed"), any(), any(),
                any(), any(), any(), any());
        verify(auditService).record(any(), any(), any(),
                eq("admin.user.tenant_role_changed"), any(), any(),
                any(), any(), any(), any());
    }

    @Test
    @DisplayName("A no-op request (same role re-sent) succeeds and writes NO audit row")
    void noOpChangeIsNotAudited() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("PLATFORM_ADMIN", null);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"PLATFORM_ADMIN\"}"))
                .andExpect(status().isOk());

        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    // ── validation ──────────────────────────────────────────────────────────

    @Test
    @DisplayName("Garbage platform_role → 422 VALIDATION_FAILED")
    void garbageRoleRejected() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("USER", null);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"OVERLORD\"}"))
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.error.code").value("VALIDATION_FAILED"));
    }

    @Test
    @DisplayName("Neither role in the body → 422 (PATCH semantics: send what changes)")
    void emptyBodyRejected() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        givenTargetUser("USER", null);

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{}"))
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.error.code").value("VALIDATION_FAILED"));
    }

    @Test
    @DisplayName("Unknown target user → 404 before any guard or audit runs")
    void unknownUserIs404() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        when(userRepository.findActiveById(TARGET_ID)).thenReturn(Optional.empty());

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"USER\"}"))
                .andExpect(status().isNotFound());

        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Disable of an ordinary user is allowed and audited")
    void disableOrdinaryUserAudited() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");
        givenTargetUser("USER", null);

        mockMvc.perform(post("/api/admin/users/{id}/disable", TARGET_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"reason\":\"offboarded\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.status").value("disabled"));

        verify(auditService).record(eq(TENANT_ID), eq("PLATFORM_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.disabled"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    // ── fixtures ────────────────────────────────────────────────────────────

    /** Makes jwtService.decode("tok-<role>") return claims for that platform_role. */
    private void givenTokenRole(String platformRole) {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", ADMIN_ID.toString());
        claims.put("email", "admin@she.et");
        claims.put("platform_role", platformRole);
        claims.put("tenant_id", TENANT_ID.toString());
        claims.put("tenant_role", "TENANT_ADMIN");
        claims.put("jti", "jti-test");
        claims.put("type", "access");
        claims.put("token_version", 0L);
        when(jwtService.decode("tok-" + platformRole)).thenReturn(claims);
    }

    private void givenTargetUser(String platformRole, String tenantRole) {
        User u = new User();
        u.setId(TARGET_ID);
        u.setEmail("target@she.et");
        u.setTenantId(TENANT_ID);
        u.setPlatformRole(platformRole);
        u.setTenantRole(tenantRole);
        when(userRepository.findActiveById(TARGET_ID)).thenReturn(Optional.of(u));
        when(userRepository.findById(TARGET_ID)).thenReturn(Optional.of(u));
    }
}
