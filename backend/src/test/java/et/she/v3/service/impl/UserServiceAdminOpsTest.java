package et.she.v3.service.impl;

import et.she.v3.audit.AuditService;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.repository.AuditLogRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.security.TokenBlacklistService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * QUA-12 — the admin user mutations (role changes, disable/enable, anonymize,
 * reset-MFA) moved from AdminUserController into UserServiceImpl. Their rules
 * are pinned here 1:1, exactly as the old controller-level web test pinned
 * them:
 *
 * <ol>
 *   <li>Only SUPER_ADMIN may change platform_role (the escalation hole).</li>
 *   <li>The last active SUPER_ADMIN can never be demoted or disabled (409).</li>
 *   <li>Every actual role change writes exactly one hash-chained audit row
 *       per changed dimension, with from/to and the caller's reason.</li>
 *   <li>No-op requests are not audited; tenant_role-only changes remain
 *       available to PLATFORM_ADMIN.</li>
 *   <li>Role changes / disable / anonymize revoke the target's sessions
 *       (SEC-03: token_version bump + blacklist publish).</li>
 * </ol>
 */
class UserServiceAdminOpsTest {

    private UserRepository userRepository;
    private AuditService auditService;
    private TokenBlacklistService tokenBlacklist;
    private AuditLogRepository auditLogRepository;
    private UserServiceImpl userService;

    private static final UUID ADMIN_ID  = UUID.fromString("33333333-3333-3333-3333-333333333333");
    private static final UUID TARGET_ID = UUID.fromString("55555555-5555-5555-5555-555555555555");
    private static final UUID TENANT_ID = UUID.fromString("44444444-4444-4444-4444-444444444444");

    @BeforeEach
    void setUp() {
        userRepository = mock(UserRepository.class);
        auditService = mock(AuditService.class);
        tokenBlacklist = mock(TokenBlacklistService.class);
        auditLogRepository = mock(AuditLogRepository.class);
        userService = new UserServiceImpl(
                userRepository,
                mock(PasswordEncoder.class),
                mock(TenantContextInterceptor.class),
                auditService,
                tokenBlacklist,
                auditLogRepository);
    }

    // ── the escalation hole ─────────────────────────────────────────────────

    @Test
    @DisplayName("PLATFORM_ADMIN cannot change platform_role — the self-escalation path, closed (403)")
    void platformAdminCannotChangePlatformRole() {
        givenTargetUser("USER", null);
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(2L);

        SheException ex = assertThrows(SheException.class, () ->
                userService.updateUserRoles(TARGET_ID, "SUPER_ADMIN", null, null, actor("PLATFORM_ADMIN")));

        assertEquals("RBAC_SUPER_ADMIN_REQUIRED", ex.getCode());
        verify(userRepository, never()).save(any(User.class));
        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("SUPER_ADMIN promotes USER → PLATFORM_ADMIN: audited with from/to and reason")
    void promotionIsAudited() {
        givenTargetUser("USER", null);

        User updated = userService.updateUserRoles(TARGET_ID, "PLATFORM_ADMIN", null,
                "new ops hire", actor("SUPER_ADMIN"));

        assertEquals("PLATFORM_ADMIN", updated.getPlatformRole());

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
    void tenantRoleChangeStaysWithPlatformAdmin() {
        givenTargetUser("USER", null);

        userService.updateUserRoles(TARGET_ID, null, "TENANT_ADMIN", null, actor("PLATFORM_ADMIN"));

        verify(auditService).record(eq(TENANT_ID), eq("PLATFORM_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.tenant_role_changed"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    // ── the lockout guard ───────────────────────────────────────────────────

    @Test
    @DisplayName("Demoting the LAST active SUPER_ADMIN → 409, no save, no audit")
    void lastSuperAdminCannotBeDemoted() {
        givenTargetUser("SUPER_ADMIN", null);
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(1L);

        SheException ex = assertThrows(SheException.class, () ->
                userService.updateUserRoles(TARGET_ID, "USER", null, null, actor("SUPER_ADMIN")));

        assertEquals("RBAC_LAST_SUPER_ADMIN", ex.getCode());
        verify(userRepository, never()).save(any(User.class));
        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("Demoting a SUPER_ADMIN while another one is active → allowed, audited")
    void demoteAllowedWhenAnotherSuperAdminExists() {
        givenTargetUser("SUPER_ADMIN", null);
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(2L);

        User updated = userService.updateUserRoles(TARGET_ID, "USER", null, null, actor("SUPER_ADMIN"));

        assertEquals("USER", updated.getPlatformRole());
        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.platform_role_changed"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    @Test
    @DisplayName("Disabling the last active SUPER_ADMIN is the same lockout → 409")
    void lastSuperAdminCannotBeDisabled() {
        givenTargetUser("SUPER_ADMIN", null);
        when(userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN")).thenReturn(1L);

        SheException ex = assertThrows(SheException.class, () ->
                userService.disableUser(TARGET_ID, null, actor("SUPER_ADMIN")));

        assertEquals("RBAC_LAST_SUPER_ADMIN", ex.getCode());
        verify(userRepository, never()).save(any(User.class));
    }

    // ── audit shape ─────────────────────────────────────────────────────────

    @Test
    @DisplayName("Changing BOTH roles in one request writes two audit rows, one per dimension")
    void bothRolesChangedWriteTwoAuditRows() {
        givenTargetUser("USER", "TENANT_VIEWER");

        userService.updateUserRoles(TARGET_ID, "PLATFORM_ADMIN", "TENANT_ADMIN", null, actor("SUPER_ADMIN"));

        verify(auditService).record(any(), any(), any(),
                eq("admin.user.platform_role_changed"), any(), any(),
                any(), any(), any(), any());
        verify(auditService).record(any(), any(), any(),
                eq("admin.user.tenant_role_changed"), any(), any(),
                any(), any(), any(), any());
    }

    @Test
    @DisplayName("A no-op request (same role re-sent) succeeds and writes NO audit row")
    void noOpChangeIsNotAudited() {
        givenTargetUser("PLATFORM_ADMIN", null);

        User updated = userService.updateUserRoles(TARGET_ID, "PLATFORM_ADMIN", null, null, actor("SUPER_ADMIN"));

        assertEquals("PLATFORM_ADMIN", updated.getPlatformRole());
        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
        verify(tokenBlacklist, never()).publishTokenVersion(anyString(), org.mockito.ArgumentMatchers.anyLong());
    }

    // ── validation ──────────────────────────────────────────────────────────

    @Test
    @DisplayName("Garbage platform_role → 422 VALIDATION_FAILED")
    void garbageRoleRejected() {
        givenTargetUser("USER", null);

        SheException ex = assertThrows(SheException.class, () ->
                userService.updateUserRoles(TARGET_ID, "OVERLORD", null, null, actor("SUPER_ADMIN")));

        assertEquals("VALIDATION_FAILED", ex.getCode());
        assertEquals(422, ex.getHttpStatus());
    }

    @Test
    @DisplayName("Neither role in the request → 422 (PATCH semantics: send what changes)")
    void emptyRequestRejected() {
        givenTargetUser("USER", null);

        SheException ex = assertThrows(SheException.class, () ->
                userService.updateUserRoles(TARGET_ID, null, "  ", null, actor("SUPER_ADMIN")));

        assertEquals("VALIDATION_FAILED", ex.getCode());
    }

    @Test
    @DisplayName("Unknown target user → 404 before any guard or audit runs")
    void unknownUserIs404() {
        when(userRepository.findActiveById(TARGET_ID)).thenReturn(Optional.empty());

        SheException ex = assertThrows(SheException.class, () ->
                userService.updateUserRoles(TARGET_ID, "USER", null, null, actor("SUPER_ADMIN")));

        assertEquals("USER_NOT_FOUND", ex.getCode());
        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    // ── session revocation (SEC-03) ─────────────────────────────────────────

    @Test
    @DisplayName("A real role change bumps token_version and publishes the revocation")
    void roleChangeRevokesSessions() {
        givenTargetUser("USER", null);

        userService.updateUserRoles(TARGET_ID, "PLATFORM_ADMIN", null, null, actor("SUPER_ADMIN"));

        verify(tokenBlacklist).publishTokenVersion(eq(TARGET_ID.toString()), eq(1L));
    }

    @Test
    @DisplayName("Disable bumps token_version, sets deleted_at and is audited")
    void disableOrdinaryUserAudited() {
        givenTargetUser("USER", null);

        User disabled = userService.disableUser(TARGET_ID, "offboarded", actor("PLATFORM_ADMIN"));

        assertEquals(1L, disabled.getTokenVersion());
        assertTrue(disabled.getDeletedAt() != null);
        verify(tokenBlacklist).publishTokenVersion(eq(TARGET_ID.toString()), eq(1L));
        verify(auditService).record(eq(TENANT_ID), eq("PLATFORM_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.disabled"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    // ── anonymize ───────────────────────────────────────────────────────────

    @Test
    @DisplayName("Anonymize wipes personal data, clears audit actor refs and is audited")
    void anonymizeWipesAndAudits() {
        User u = givenTargetUser("USER", null);
        u.setFullName("Target User");
        u.setPhoneNumber("+251900000000");

        User wiped = userService.anonymizeUser(TARGET_ID, actor("SUPER_ADMIN"));

        assertTrue(wiped.getEmail().startsWith("deleted-"));
        assertNull(wiped.getFullName());
        assertNull(wiped.getPhoneNumber());
        assertNull(wiped.getTotpSecretEncrypted());
        assertEquals("USER", wiped.getPlatformRole());
        assertTrue(wiped.getDeletedAt() != null);
        verify(auditLogRepository).clearActorUserId(TARGET_ID);
        verify(tokenBlacklist).publishTokenVersion(eq(TARGET_ID.toString()), eq(1L));
        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.anonymized"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    @Test
    @DisplayName("Anonymizing your own account → 422")
    void cannotAnonymizeSelf() {
        givenTargetUser("USER", null);

        SheException ex = assertThrows(SheException.class, () ->
                userService.anonymizeUser(ADMIN_ID, actor("SUPER_ADMIN")));

        assertEquals("VALIDATION_FAILED", ex.getCode());
        verify(userRepository, never()).save(any(User.class));
    }

    // ── reset-mfa (service-level belt-and-braces; HTTP gate is SecurityConfig) ──

    @Test
    @DisplayName("resetMfa refuses non-SUPER_ADMIN callers even when invoked directly")
    void resetMfaRefusesNonSuperAdmin() {
        givenTargetUser("USER", null);

        SheException ex = assertThrows(SheException.class, () ->
                userService.resetMfa(TARGET_ID, actor("PLATFORM_ADMIN")));

        assertEquals("RBAC_SUPER_ADMIN_REQUIRED", ex.getCode());
        verify(userRepository, never()).save(any(User.class));
    }

    @Test
    @DisplayName("resetMfa clears MFA state and is audited for SUPER_ADMIN")
    void resetMfaClearsAndAudits() {
        User u = givenTargetUser("USER", null);
        u.setMfaEnabled(true);

        User reset = userService.resetMfa(TARGET_ID, actor("SUPER_ADMIN"));

        org.junit.jupiter.api.Assertions.assertFalse(reset.isMfaEnabled());
        assertNull(reset.getTotpSecretEncrypted());
        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.user.mfa_reset"), eq("user"), eq(TARGET_ID),
                any(), isNull(), isNull(), isNull());
    }

    // ── fixtures ────────────────────────────────────────────────────────────

    private User givenTargetUser(String platformRole, String tenantRole) {
        User u = new User();
        u.setId(TARGET_ID);
        u.setEmail("target@she.et");
        u.setTenantId(TENANT_ID);
        u.setPlatformRole(platformRole);
        u.setTenantRole(tenantRole);
        u.setTokenVersion(0L);
        when(userRepository.findActiveById(TARGET_ID)).thenReturn(Optional.of(u));
        when(userRepository.findById(TARGET_ID)).thenReturn(Optional.of(u));
        return u;
    }

    private AuthenticatedUser actor(String platformRole) {
        return new AuthenticatedUser(ADMIN_ID, "admin@she.et", platformRole,
                TENANT_ID, "TENANT_ADMIN", Map.of(), "jti-test");
    }
}
