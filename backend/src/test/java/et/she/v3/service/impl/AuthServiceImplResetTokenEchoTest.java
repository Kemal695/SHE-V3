package et.she.v3.service.impl;

import et.she.v3.audit.AuditService;
import et.she.v3.config.SheProperties;
import et.she.v3.entity.Tenant;
import et.she.v3.entity.User;
import et.she.v3.repository.HomeMemberRepository;
import et.she.v3.repository.HomeRepository;
import et.she.v3.repository.TenantRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.JwtService;
import et.she.v3.security.OAuthTokenVerifier;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.security.TotpCryptoService;
import et.she.v3.security.TokenBlacklistService;
import java.util.Map;
import et.she.v3.service.TotpService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.junit.jupiter.api.extension.ExtendWith;
import org.mockito.Mock;
import org.mockito.junit.jupiter.MockitoExtension;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.security.crypto.password.PasswordEncoder;

import java.util.Optional;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.mockito.ArgumentMatchers.anyMap;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.ArgumentMatchers.startsWith;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.verifyNoInteractions;
import static org.mockito.Mockito.when;

/**
 * Wave 5: the password-reset token echo is OPT-IN.
 *
 * <p>Until this wave {@code requestPasswordReset} returned the raw reset token
 * in the 202 response body unconditionally — fine on a laptop, but on any
 * reachable deployment (staging!) it is a two-call takeover of ANY account,
 * including SUPER_ADMIN: request a reset for a known address, read the token
 * from the response, confirm with a new password. The 30 Nov 2026 local Path A
 * run proved the flow works end to end.</p>
 *
 * <p>What these tests pin: with {@code she.security.reset-token-echo} off (the
 * default — staging/prod) the token never leaves the process, but the reset is
 * still generated AND audited; with it on (the local profile) the dev flow
 * still works. There is no third outcome.</p>
 *
 * <p>Plain unit test with mocked collaborators, same style as
 * {@code SuperAdminBootstrapperTest}. The wiring-level proof (property bound,
 * local profile sets it) lives in application.yml / application-local.yml.</p>
 */
@ExtendWith(MockitoExtension.class)
class AuthServiceImplResetTokenEchoTest {

    private static final UUID TENANT_ID = UUID.fromString("11111111-1111-1111-1111-111111111111");
    private static final UUID USER_ID   = UUID.fromString("22222222-2222-2222-2222-222222222222");
    private static final String EMAIL   = "reset-echo@local.test";

    @Mock UserRepository userRepository;
    @Mock TenantRepository tenantRepository;
    @Mock HomeRepository homeRepository;
    @Mock HomeMemberRepository homeMemberRepository;
    @Mock PasswordEncoder passwordEncoder;
    @Mock JwtService jwtService;
    @Mock SheProperties props;
    @Mock StringRedisTemplate redis;
    @Mock TenantContextInterceptor tenantContextInterceptor;
    @Mock AuditService auditService;
    @Mock OAuthTokenVerifier oauthTokenVerifier;
    @Mock TotpService totpService;

    @SuppressWarnings("unchecked")
    private final ValueOperations<String, String> valueOperations =
            mock(ValueOperations.class);

    private AuthServiceImpl service(boolean resetTokenEcho) {
        TokenBlacklistService tokenBlacklist = new TokenBlacklistService(redis);
        // TotpCryptoService needs a real 32-byte KEK; generate one per test run.
        SheProperties.Security sec = new SheProperties.Security(12,
                java.util.Base64.getEncoder().encodeToString(new byte[32]),
                "SmartHomeEthiopia",
                new SheProperties.Security.LoginRateLimit(5, 15, 60), true);
        SheProperties realProps = new SheProperties(null, sec, null, null, null, null);
        TotpCryptoService totpCrypto = new TotpCryptoService(realProps);
        totpCrypto.init();
        return new AuthServiceImpl(userRepository, tenantRepository, homeRepository,
                homeMemberRepository, passwordEncoder, jwtService, props, redis,
                tokenBlacklist, tenantContextInterceptor, auditService, oauthTokenVerifier,
                totpService, totpCrypto, resetTokenEcho);
    }

    private void givenKnownAccount() {
        Tenant tenant = new Tenant();
        tenant.setId(TENANT_ID);
        tenant.setSubdomain("default");
        when(tenantRepository.findBySubdomain("default")).thenReturn(Optional.of(tenant));
        User user = new User();
        user.setId(USER_ID);
        user.setTenantId(TENANT_ID);
        user.setEmail(EMAIL);
        user.setPlatformRole("USER");
        when(userRepository.findActiveByEmail(TENANT_ID, EMAIL)).thenReturn(Optional.of(user));
        when(redis.opsForValue()).thenReturn(valueOperations);
    }

    @Test
    @DisplayName("echo OFF (default, staging/prod): token never leaves the process — null returned")
    void echoOffReturnsNull() {
        givenKnownAccount();

        String token = service(false).requestPasswordReset(EMAIL);

        assertNull(token, "the raw reset token must NOT be returned when the echo is off");
        // The reset was still generated (stored, hashed, 15-minute TTL) — only
        // DELIVERY is suppressed, so wiring a mailer later is the only change.
        verify(valueOperations).set(startsWith("pwdreset:"), eq(USER_ID.toString()),
                eq(15L), eq(TimeUnit.MINUTES));
        // ... and the request is still auditable — the fix must not blind the chain.
        verify(auditService).record(eq(TENANT_ID), eq("USER"), eq(USER_ID),
                eq("auth.password_reset.requested"), eq("user"), eq(USER_ID),
                anyMap(), isNull(), isNull(), isNull());
    }

    @Test
    @DisplayName("echo ON (local profile): the dev flow still works — token returned")
    void echoOnReturnsToken() {
        givenKnownAccount();

        String token = service(true).requestPasswordReset(EMAIL);

        assertNotNull(token, "local dev depends on the echo — no SMTP exists there");
        assertFalse(token.isBlank());
        verify(valueOperations).set(startsWith("pwdreset:"), eq(USER_ID.toString()),
                eq(15L), eq(TimeUnit.MINUTES));
    }

    @Test
    @DisplayName("unknown email: silent null either way — nothing stored, nothing audited")
    void unknownEmailIsSilentEitherWay() {
        Tenant tenant = new Tenant();
        tenant.setId(TENANT_ID);
        tenant.setSubdomain("default");
        when(tenantRepository.findBySubdomain("default")).thenReturn(Optional.of(tenant));
        when(userRepository.findActiveByEmail(TENANT_ID, EMAIL)).thenReturn(Optional.empty());

        assertNull(service(false).requestPasswordReset(EMAIL));
        assertNull(service(true).requestPasswordReset(EMAIL));

        verifyNoInteractions(valueOperations, auditService);
    }
}
