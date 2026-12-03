package et.she.v3.controller;

import et.she.v3.config.SecurityConfig;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.security.JwtService;
import et.she.v3.service.UserService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.util.HashMap;
import java.util.Map;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.patch;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * HTTP-layer pins for the admin user console after QUA-12 moved the
 * privileged mutations into {@code UserServiceImpl}.
 *
 * <p>This slice runs the REAL SecurityConfig chain (only JwtService and Redis
 * are mocked, as in AdminAuthWebTest) against the REAL AdminUserController
 * with a MOCKED UserService. What is pinned here:</p>
 *
 * <ol>
 *   <li>The controller delegates and shapes: a successful role change returns
 *       the exact response envelope the console consumes.</li>
 *   <li>Service-thrown SheExceptions surface with their exact codes (the
 *       escalation and lockout guards now live in the service).</li>
 *   <li>The reset-mfa SUPER_ADMIN gate moved to SecurityConfig: a
 *       PLATFORM_ADMIN gets the exact old 403 envelope
 *       (RBAC_SUPER_ADMIN_REQUIRED), a SUPER_ADMIN passes.</li>
 * </ol>
 *
 * <p>The mutation rules themselves (guards, audit rows, token revocation) are
 * unit-pinned 1:1 in {@code UserServiceAdminOpsTest}.</p>
 */
@WebMvcTest(controllers = AdminUserController.class)
@Import(SecurityConfig.class)
class AdminUserRoleAuditWebTest {

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    // Real filter chain: the real RateLimitFilter runs against mocked Redis
    // (see AdminAuthWebTest for why these two mocks are needed).
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    // SEC-01/SEC-02 fixes added these dependencies to SecurityConfig's
    // filter chain: InternalTokenFilter (needs SheProperties) and
    // JwtAuthenticationFilter (needs TokenBlacklistService).
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    @MockitoBean UserService userService;


    private static final UUID ADMIN_ID  = UUID.fromString("33333333-3333-3333-3333-333333333333");
    private static final UUID TARGET_ID = UUID.fromString("55555555-5555-5555-5555-555555555555");
    private static final UUID TENANT_ID = UUID.fromString("44444444-4444-4444-4444-444444444444");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    // ── delegation + response shape ──────────────────────────────────────────

    @Test
    @DisplayName("Successful role change: controller delegates and returns the exact data envelope")
    void roleChangeDelegatesAndShapes() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        when(userService.updateUserRoles(eq(TARGET_ID), eq("PLATFORM_ADMIN"), any(), any(), any()))
                .thenReturn(targetUser("PLATFORM_ADMIN", null));

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"PLATFORM_ADMIN\",\"reason\":\"new ops hire\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.id").value(TARGET_ID.toString()))
                .andExpect(jsonPath("$.data.email").value("target@she.et"))
                .andExpect(jsonPath("$.data.platform_role").value("PLATFORM_ADMIN"))
                .andExpect(jsonPath("$.data.tenant_role").value(""))
                .andExpect(jsonPath("$.data.full_name").value(""))
                .andExpect(jsonPath("$.data.phone_number").value(""))
                .andExpect(jsonPath("$.data.mfa_enabled").value(false));
    }

    @Test
    @DisplayName("Service guard surfaces: PLATFORM_ADMIN changing platform_role → 403 RBAC_SUPER_ADMIN_REQUIRED")
    void serviceEscalationGuardSurfaces() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");
        when(userService.updateUserRoles(eq(TARGET_ID), eq("SUPER_ADMIN"), any(), any(), any()))
                .thenThrow(new SheException("RBAC_SUPER_ADMIN_REQUIRED",
                        "Only SUPER_ADMIN can change platform_role", 403));

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"SUPER_ADMIN\"}"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("RBAC_SUPER_ADMIN_REQUIRED"));
    }

    @Test
    @DisplayName("Lockout guard surfaces: demoting the last SUPER_ADMIN → 409 RBAC_LAST_SUPER_ADMIN")
    void lockoutGuardSurfaces() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        when(userService.updateUserRoles(eq(TARGET_ID), eq("USER"), any(), any(), any()))
                .thenThrow(new SheException("RBAC_LAST_SUPER_ADMIN",
                        "Cannot demote the last active SUPER_ADMIN — promote another admin first", 409));

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"USER\"}"))
                .andExpect(status().is(409))
                .andExpect(jsonPath("$.error.code").value("RBAC_LAST_SUPER_ADMIN"));
    }

    @Test
    @DisplayName("Unknown target user → 404 USER_NOT_FOUND from the service")
    void unknownUserIs404() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        when(userService.updateUserRoles(eq(TARGET_ID), any(), any(), any(), any()))
                .thenThrow(new SheException("USER_NOT_FOUND", "User not found", 404));

        mockMvc.perform(patch("/api/admin/users/{id}/role", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"platform_role\":\"USER\"}"))
                .andExpect(status().isNotFound());
    }

    @Test
    @DisplayName("Disable delegates and returns the fixed status envelope")
    void disableDelegates() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(post("/api/admin/users/{id}/disable", TARGET_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"reason\":\"offboarded\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.id").value(TARGET_ID.toString()))
                .andExpect(jsonPath("$.data.status").value("disabled"));

        verify(userService).disableUser(eq(TARGET_ID), eq("offboarded"), any());
    }

    // ── the moved reset-mfa gate (SecurityConfig) ────────────────────────────

    @Test
    @DisplayName("reset-mfa: PLATFORM_ADMIN gets the exact old 403 envelope — the gate moved to SecurityConfig")
    void resetMfaGateDeniesPlatformAdmin() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(post("/api/admin/users/{id}/reset-mfa", TARGET_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("RBAC_SUPER_ADMIN_REQUIRED"))
                .andExpect(jsonPath("$.error.message").value("Only SUPER_ADMIN can reset MFA"));

        verify(userService, never()).resetMfa(any(), any());
    }

    @Test
    @DisplayName("reset-mfa: SUPER_ADMIN passes the SecurityConfig gate and reaches the service")
    void resetMfaAllowsSuperAdmin() throws Exception {
        givenTokenRole("SUPER_ADMIN");
        when(userService.resetMfa(eq(TARGET_ID), any())).thenReturn(targetUser("USER", null));

        mockMvc.perform(post("/api/admin/users/{id}/reset-mfa", TARGET_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.id").value(TARGET_ID.toString()))
                .andExpect(jsonPath("$.data.mfa_enabled").value(false))
                .andExpect(jsonPath("$.data.message").value("MFA reset — user must re-enroll on next login"));

        verify(userService).resetMfa(eq(TARGET_ID), any());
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

    private User targetUser(String platformRole, String tenantRole) {
        User u = new User();
        u.setId(TARGET_ID);
        u.setEmail("target@she.et");
        u.setTenantId(TENANT_ID);
        u.setPlatformRole(platformRole);
        u.setTenantRole(tenantRole);
        return u;
    }
}
