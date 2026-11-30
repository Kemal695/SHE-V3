package et.she.v3.config;

import et.she.v3.audit.AuditService;
import et.she.v3.dto.RegisterRequest;
import et.she.v3.entity.Tenant;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.repository.TenantRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.service.AuthService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.ArgumentCaptor;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.time.Instant;
import java.util.Map;
import java.util.Optional;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.mockingDetails;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

/**
 * Wave 4b: the first SUPER_ADMIN can no longer be created by psql without a
 * trace — the bootstrapper replaces V3-DEVELOPER-SETUP §2.3's
 * {@code UPDATE users SET platform_role='SUPER_ADMIN'}. What these tests pin:
 * every path through the runner either changes something AND writes its
 * hash-chained audit row (actor SYSTEM), or changes nothing and writes
 * nothing. There is no third outcome.
 *
 * <p>Plain unit test with mocked collaborators, same style as
 * {@code ImpersonationAuditTest}. The container-based proof that the wiring
 * boots for real (GUCs, transactions, registration, login, memo) is
 * {@code SuperAdminBootstrapTest}, which runs in CI.</p>
 */
@ExtendWith(MockitoExtension.class)
class SuperAdminBootstrapperTest {

    private static final UUID TENANT_ID = UUID.fromString("11111111-1111-1111-1111-111111111111");
    private static final UUID USER_ID   = UUID.fromString("22222222-2222-2222-2222-222222222222");
    private static final String EMAIL   = "admin@local.test";
    private static final String PASSWORD = "ChangeMe!123";

    @Mock UserRepository userRepository;
    @Mock TenantRepository tenantRepository;
    @Mock AuthService authService;
    @Mock PasswordEncoder passwordEncoder;
    @Mock AuditService auditService;
    @Mock TenantContextInterceptor tenantContextInterceptor;

    private SuperAdminBootstrapper bootstrapper() {
        return new SuperAdminBootstrapper(
                new SheBootstrapProperties(new SheBootstrapProperties.SuperAdmin(EMAIL, PASSWORD)),
                userRepository, tenantRepository, authService,
                passwordEncoder, auditService, tenantContextInterceptor);
    }

    private Tenant defaultTenant() {
        Tenant t = new Tenant();
        t.setId(TENANT_ID);
        t.setSubdomain("default");
        return t;
    }

    private User user(String platformRole, String passwordHash, Instant deletedAt) {
        User u = new User();
        u.setId(USER_ID);
        u.setTenantId(TENANT_ID);
        u.setEmail(EMAIL);
        u.setPlatformRole(platformRole);
        u.setPasswordHash(passwordHash);
        u.setDeletedAt(deletedAt);
        return u;
    }

    @Test
    @DisplayName("missing account: created through real register(), then promoted — exactly one audit row, no password row")
    void missingAccountIsRegisteredThenPromoted() {
        SuperAdminBootstrapper b = bootstrapper();
        when(tenantRepository.findBySubdomain("default")).thenReturn(Optional.of(defaultTenant()));
        // First lookup: nothing. After register() has run: a fresh USER whose
        // password was hashed by the registration itself.
        User registered = user("USER", "registered-hash", null);
        when(userRepository.findByTenantIdAndEmail(TENANT_ID, EMAIL))
                .thenReturn(Optional.empty())
                .thenReturn(Optional.of(registered));
        when(passwordEncoder.matches(PASSWORD, "registered-hash")).thenReturn(true);

        b.run(null);

        // Created through the REAL registration path, not a hand-rolled insert.
        ArgumentCaptor<RegisterRequest> reg = ArgumentCaptor.forClass(RegisterRequest.class);
        verify(authService).register(reg.capture());
        assertEquals(EMAIL, reg.getValue().email());
        assertEquals(PASSWORD, reg.getValue().password());

        // Promoted, with the role-change audit row, actor SYSTEM, from USER.
        verify(userRepository).save(registered);
        assertEquals("SUPER_ADMIN", registered.getPlatformRole());
        ArgumentCaptor<Object> details = ArgumentCaptor.forClass(Object.class);
        verify(auditService).record(eq(TENANT_ID), eq("SYSTEM"), isNull(),
                eq("admin.user.platform_role_changed"), eq("user"), eq(USER_ID),
                details.capture(), isNull(), isNull(), isNull());
        @SuppressWarnings("unchecked")
        Map<String, Object> d = (Map<String, Object>) details.getValue();
        assertEquals(EMAIL, d.get("target_email"));
        assertEquals("USER", d.get("platform_role_from"));
        assertEquals("SUPER_ADMIN", d.get("platform_role_to"));
        // register() set the password, so there is NO password audit row —
        // the promotion row is the single audit write of this run.
        verify(auditService, never()).record(any(), any(), any(),
                eq("admin.user.password_bootstrapped"), any(), any(), anyMap(),
                any(), any(), any());
        assertEquals(1, mockingDetails(auditService).getInvocations().size());
    }

    @Test
    @DisplayName("existing USER with unknown password: promoted AND password set — both rows written")
    void existingUserIsPromotedAndPasswordReset() {
        SuperAdminBootstrapper b = bootstrapper();
        when(tenantRepository.findBySubdomain("default")).thenReturn(Optional.of(defaultTenant()));
        User existing = user("PLATFORM_ADMIN", "stale-hash", null);
        when(userRepository.findByTenantIdAndEmail(TENANT_ID, EMAIL))
                .thenReturn(Optional.of(existing));
        when(passwordEncoder.matches(PASSWORD, "stale-hash")).thenReturn(false);
        when(passwordEncoder.encode(PASSWORD)).thenReturn("new-hash");

        b.run(null);

        verify(authService, never()).register(any());
        verify(userRepository).save(existing);
        assertEquals("SUPER_ADMIN", existing.getPlatformRole());
        assertEquals("new-hash", existing.getPasswordHash());

        verify(auditService).record(eq(TENANT_ID), eq("SYSTEM"), isNull(),
                eq("admin.user.platform_role_changed"), eq("user"), eq(USER_ID),
                anyMap(), isNull(), isNull(), isNull());
        verify(auditService).record(eq(TENANT_ID), eq("SYSTEM"), isNull(),
                eq("admin.user.password_bootstrapped"), eq("user"), eq(USER_ID),
                anyMap(), isNull(), isNull(), isNull());
    }

    @Test
    @DisplayName("already SUPER_ADMIN with matching password: no writes, no audit rows, no register")
    void idempotentNoOp() {
        SuperAdminBootstrapper b = bootstrapper();
        when(tenantRepository.findBySubdomain("default")).thenReturn(Optional.of(defaultTenant()));
        when(userRepository.findByTenantIdAndEmail(TENANT_ID, EMAIL))
                .thenReturn(Optional.of(user("SUPER_ADMIN", "matching-hash", null)));
        when(passwordEncoder.matches(PASSWORD, "matching-hash")).thenReturn(true);

        b.run(null);

        verify(authService, never()).register(any());
        verify(userRepository, never()).save(any());
        verifyNoInteractions(auditService);
    }

    @Test
    @DisplayName("disabled/anonymized target: precise startup error, nothing written")
    void disabledTargetIsRefused() {
        SuperAdminBootstrapper b = bootstrapper();
        when(tenantRepository.findBySubdomain("default")).thenReturn(Optional.of(defaultTenant()));
        when(userRepository.findByTenantIdAndEmail(TENANT_ID, EMAIL))
                .thenReturn(Optional.of(user("USER", "hash", Instant.now())));

        SheException e = assertThrows(SheException.class, () -> b.run(null));
        assertEquals("BOOTSTRAP_MISCONFIGURED", e.getCode());
        assertTrue(e.getMessage().contains("disabled/anonymized"));
        verify(authService, never()).register(any());
        verify(userRepository, never()).save(any());
        verifyNoInteractions(auditService);
    }

    @Test
    @DisplayName("weak configured password: refused before anything touches the database")
    void weakPasswordIsRefusedBeforeAnyWork() {
        SuperAdminBootstrapper b = new SuperAdminBootstrapper(
                new SheBootstrapProperties(new SheBootstrapProperties.SuperAdmin(EMAIL, "short")),
                userRepository, tenantRepository, authService,
                passwordEncoder, auditService, tenantContextInterceptor);

        SheException e = assertThrows(SheException.class, () -> b.run(null));
        assertEquals("BOOTSTRAP_MISCONFIGURED", e.getCode());
        verifyNoInteractions(userRepository, tenantRepository, authService, auditService);
    }

    @Test
    @DisplayName("no default tenant: misconfiguration error, not an NPE")
    void missingDefaultTenantIsRefused() {
        SuperAdminBootstrapper b = bootstrapper();
        when(tenantRepository.findBySubdomain("default")).thenReturn(Optional.empty());

        SheException e = assertThrows(SheException.class, () -> b.run(null));
        assertEquals("BOOTSTRAP_MISCONFIGURED", e.getCode());
        verifyNoInteractions(authService, auditService);
    }
}
