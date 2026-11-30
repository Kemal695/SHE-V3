package et.she.v3.admin;

import et.she.v3.audit.AuditService;
import et.she.v3.entity.User;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.JwtService;
import et.she.v3.security.TenantContextInterceptor;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.context.SecurityContextHolder;

import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * Wave 3b: ImpersonationService's class docs have claimed "All actions
 * audit-logged with BOTH admin + target user IDs" since the file was written
 * — while the two write sites sat behind TODO comments. Impersonation is the
 * single most security-sensitive admin action (an admin BECOMES another
 * user for 15 minutes); it cannot stay invisible to the hash chain.
 *
 * <p>Plain unit test: the service is driven with a real AuthenticatedUser
 * principal and mocked collaborators; what is pinned is WHAT gets recorded.</p>
 */
@ExtendWith(MockitoExtension.class)
class ImpersonationAuditTest {

    private static final UUID ADMIN_ID  = UUID.fromString("33333333-3333-3333-3333-333333333333");
    private static final UUID TARGET_ID = UUID.fromString("55555555-5555-5555-5555-555555555555");
    private static final UUID TENANT_ID = UUID.fromString("44444444-4444-4444-4444-444444444444");

    @Mock UserRepository userRepository;
    @Mock JwtService jwtService;
    @Mock TenantContextInterceptor tenantContextInterceptor;
    @Mock AuditService auditService;

    @AfterEach
    void clearContext() {
        SecurityContextHolder.clearContext();
    }

    @Test
    @DisplayName("impersonate() writes admin.impersonate.started with BOTH admin and target IDs")
    void startedIsAudited() {
        ImpersonationService svc = new ImpersonationService(
                userRepository, jwtService, tenantContextInterceptor, auditService);
        givenSuperAdmin();
        User target = targetUser();
        when(userRepository.findActiveById(TARGET_ID)).thenReturn(Optional.of(target));
        when(jwtService.encode(anyMap())).thenReturn("imp-token");

        ImpersonationService.ImpersonationResponse resp = svc.impersonate(TARGET_ID);

        assertEquals("imp-token", resp.access_token());
        ArgumentCaptor<Object> details = ArgumentCaptor.forClass(Object.class);
        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.impersonate.started"), eq("user"), eq(TARGET_ID),
                details.capture(), isNull(), isNull(), isNull());
        @SuppressWarnings("unchecked")
        Map<String, Object> d = (Map<String, Object>) details.getValue();
        assertEquals("target@she.et", d.get("target_email"));
        assertEquals("admin@she.et", d.get("admin_email"));
        // The impersonation jti links the audit row to every request the
        // 15-minute token will authenticate.
        assertTrue(d.get("impersonation_jti").toString().startsWith("imp:"),
                "impersonation_jti must be recorded");
    }

    @Test
    @DisplayName("endImpersonation() writes admin.impersonate.ended (actor only — target unknowable by design)")
    void endedIsAudited() {
        ImpersonationService svc = new ImpersonationService(
                userRepository, jwtService, tenantContextInterceptor, auditService);
        givenSuperAdmin();

        svc.endImpersonation();

        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.impersonate.ended"), eq("user"), isNull(),
                any(), isNull(), isNull(), isNull());
    }

    // ── fixtures ────────────────────────────────────────────────────────────

    private void givenSuperAdmin() {
        AuthenticatedUser admin = new AuthenticatedUser(
                ADMIN_ID, "admin@she.et", "SUPER_ADMIN", TENANT_ID, null, Map.of(), "jti-admin");
        SecurityContextHolder.getContext().setAuthentication(
                new UsernamePasswordAuthenticationToken(admin, null));
    }

    private User targetUser() {
        User u = new User();
        u.setId(TARGET_ID);
        u.setEmail("target@she.et");
        u.setTenantId(TENANT_ID);
        u.setPlatformRole("USER");
        return u;
    }
}
