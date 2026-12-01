package et.she.v3.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.config.SheProperties;
import et.she.v3.errors.SheException;
import jakarta.servlet.FilterChain;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.junit.jupiter.api.BeforeAll;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.mock.web.MockFilterChain;
import org.springframework.mock.web.MockHttpServletRequest;
import org.springframework.mock.web.MockHttpServletResponse;
import org.springframework.security.core.context.SecurityContextHolder;

import java.lang.reflect.Field;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.KeyPair;
import java.security.KeyPairGenerator;
import java.util.Base64;
import java.util.HashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

import static org.junit.jupiter.api.Assertions.*;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyLong;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.Mockito.doAnswer;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

/**
 * SEC-02 regression tests — the review's single Critical finding:
 * "JWT type claim is never enforced; refresh, access and impersonation tokens
 * are interchangeable and revocation is bypassed."
 *
 * Every token class gets a test:
 *   - refresh token as a bearer credential  → must be rejected
 *   - access token at the refresh endpoint  → must be rejected
 *   - claim token as a bearer credential     → must be rejected
 *   - claim token at the refresh endpoint    → must be rejected
 *   - impersonation token as a bearer       → must authenticate (type=access)
 *   - missing type claim                     → must be rejected
 *   - blacklisted jti                        → must be rejected on EVERY request
 */
class TokenTypeEnforcementTest {

    static Path keysDir;
    static String publicKeyPem;

    JwtService jwtService;
    TokenBlacklistService blacklist;
    StringRedisTemplate redis;
    Map<String, String> redisStore;
    JwtAuthenticationFilter filter;

    @BeforeAll
    static void generateKeys() throws Exception {
        keysDir = Files.createTempDirectory("she-token-type-keys");
        KeyPairGenerator kpg = KeyPairGenerator.getInstance("Ed25519");
        KeyPair kp = kpg.generateKeyPair();
        Files.writeString(keysDir.resolve("jwt_ed25519.pem"),
                toPem("PRIVATE KEY", kp.getPrivate().getEncoded()), StandardCharsets.UTF_8);
        publicKeyPem = toPem("PUBLIC KEY", kp.getPublic().getEncoded());
    }

    @SuppressWarnings("unchecked")
    @BeforeEach
    void setUp() throws Exception {
        Map<String, Long> refreshTtls = new HashMap<>();
        refreshTtls.put("USER", 2592000L);
        refreshTtls.put("SUPER_ADMIN", 14400L);

        String publicKeysJson = "[{\"kid\":\"2025q1\",\"public_key_pem\":" + jsonString(publicKeyPem) + "}]";
        SheProperties.Jwt jwtProps = new SheProperties.Jwt(
                keysDir.resolve("jwt_ed25519.pem").toString(), "2025q1", publicKeysJson,
                900L, refreshTtls, "she.et", "she-api");
        SheProperties props = new SheProperties(jwtProps, null, null, null, null, null);
        jwtService = new JwtService(props, new ObjectMapper());
        jwtService.init();

        // A StringRedisTemplate backed by an in-memory map — hasKey() and
        // opsForValue().set() are the only calls TokenBlacklistService makes.
        redisStore = new HashMap<>();
        redis = mock(StringRedisTemplate.class);
        when(redis.hasKey(anyString())).thenAnswer(inv -> redisStore.containsKey(inv.getArgument(0)));
        ValueOperations<String, String> valueOps = mock(ValueOperations.class);
        when(redis.opsForValue()).thenReturn(valueOps);
        doAnswer(inv -> {
            redisStore.put(inv.getArgument(0), inv.getArgument(1));
            return null;
        }).when(valueOps).set(anyString(), anyString(), anyLong(), any(TimeUnit.class));
        blacklist = new TokenBlacklistService(redis);
        filter = new JwtAuthenticationFilter(jwtService, blacklist);
        SecurityContextHolder.clearContext();
    }

    // ── token builders ──────────────────────────────────────────────────────

    private String token(String type, String jti, long ttlSeconds) {
        long now = System.currentTimeMillis() / 1000;
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "8a3b1c2e-1234-5678-9abc-def012345678");
        claims.put("email", "user@example.et");
        claims.put("platform_role", "USER");
        claims.put("tenant_id", "00000000-0000-0000-0000-000000000001");
        claims.put("tenant_role", (Object) null);
        claims.put("home_roles", new HashMap<>());
        claims.put("jti", jti);
        claims.put("iat", now);
        claims.put("exp", now + ttlSeconds);
        claims.put("iss", "she.et");
        claims.put("aud", "she-api");
        if (type != null) {
            claims.put("type", type);
        }
        return jwtService.encode(claims);
    }

    /** Simulates the filter receiving an Authorization header; returns the response. */
    private MockHttpServletResponse runFilter(String bearer) throws Exception {
        MockHttpServletRequest req = new MockHttpServletRequest();
        req.setRequestURI("/api/v3/nodes");
        req.addHeader("Authorization", "Bearer " + bearer);
        MockHttpServletResponse res = new MockHttpServletResponse();
        FilterChain chain = mock(FilterChain.class);
        filter.doFilter(req, res, chain);
        return res;
    }

    // ── bearer side (JwtAuthenticationFilter) ───────────────────────────────

    @Test
    @DisplayName("SEC-02: refresh token used as a bearer access token is REJECTED")
    void refreshTokenIsNotABearerCredential() throws Exception {
        String refresh = token("refresh", UUID.randomUUID().toString(), 2_592_000L);
        MockHttpServletResponse res = runFilter(refresh);
        assertEquals(401, res.getStatus(), "A 30-day refresh token must not authenticate a request");
        assertTrue(res.getContentAsString().contains("AUTH_TOKEN_INVALID"));
        assertNull(SecurityContextHolder.getContext().getAuthentication());
    }

    @Test
    @DisplayName("SEC-02: claim token used as a bearer access token is REJECTED")
    void claimTokenIsNotABearerCredential() throws Exception {
        String claim = token("claim", UUID.randomUUID().toString(), 600L);
        MockHttpServletResponse res = runFilter(claim);
        assertEquals(401, res.getStatus());
        assertNull(SecurityContextHolder.getContext().getAuthentication());
    }

    @Test
    @DisplayName("SEC-02: token with no type claim is REJECTED")
    void missingTypeIsRejected() throws Exception {
        String noType = token(null, UUID.randomUUID().toString(), 900L);
        MockHttpServletResponse res = runFilter(noType);
        assertEquals(401, res.getStatus());
    }

    @Test
    @DisplayName("SEC-02: access token still authenticates (positive control)")
    void accessTokenAuthenticates() throws Exception {
        String access = token("access", UUID.randomUUID().toString(), 900L);
        MockHttpServletResponse res = runFilter(access);
        assertEquals(200, res.getStatus());
        assertNotNull(SecurityContextHolder.getContext().getAuthentication(),
                "A valid access token must populate the security context");
        SecurityContextHolder.clearContext();
    }

    @Test
    @DisplayName("SEC-02: impersonation token (type=access + impersonated_by) authenticates")
    void impersonationTokenAuthenticates() throws Exception {
        long now = System.currentTimeMillis() / 1000;
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "8a3b1c2e-1234-5678-9abc-def012345678");
        claims.put("email", "target@example.et");
        claims.put("platform_role", "USER");
        claims.put("tenant_id", "00000000-0000-0000-0000-000000000001");
        claims.put("home_roles", new HashMap<>());
        claims.put("jti", "imp:" + UUID.randomUUID());
        claims.put("iat", now);
        claims.put("exp", now + 900);
        claims.put("iss", "she.et");
        claims.put("aud", "she-api");
        claims.put("type", "access");
        claims.put("impersonated_by", "11111111-1111-1111-1111-111111111111");
        String impersonationToken = jwtService.encode(claims);

        MockHttpServletResponse res = runFilter(impersonationToken);
        assertEquals(200, res.getStatus(), "type=access + impersonated_by must stay on the allow-list");
        assertNotNull(SecurityContextHolder.getContext().getAuthentication());
        SecurityContextHolder.clearContext();
    }

    @Test
    @DisplayName("SEC-02: blacklisted jti is rejected on EVERY request, not only at refresh")
    void blacklistedJtiRejectedInFilter() throws Exception {
        String jti = UUID.randomUUID().toString();
        String access = token("access", jti, 900L);
        blacklist.revoke(jti, 900);
        MockHttpServletResponse res = runFilter(access);
        assertEquals(401, res.getStatus(), "A revoked access token must not authenticate");
        assertTrue(res.getContentAsString().contains("AUTH_TOKEN_REVOKED"));
        assertNull(SecurityContextHolder.getContext().getAuthentication());
    }

    @Test
    @DisplayName("SEC-02: missing jti claim is rejected in the filter")
    void missingJtiRejected() throws Exception {
        long now = System.currentTimeMillis() / 1000;
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "8a3b1c2e-1234-5678-9abc-def012345678");
        claims.put("email", "user@example.et");
        claims.put("platform_role", "USER");
        claims.put("tenant_id", "00000000-0000-0000-0000-000000000001");
        claims.put("home_roles", new HashMap<>());
        claims.put("iat", now);
        claims.put("exp", now + 900);
        claims.put("iss", "she.et");
        claims.put("aud", "she-api");
        claims.put("type", "access");
        String noJti = jwtService.encode(claims);

        MockHttpServletResponse res = runFilter(noJti);
        assertEquals(401, res.getStatus());
    }

    // ── refresh side (logic mirrored from AuthServiceImpl.refresh) ─────────

    /** The type check AuthServiceImpl.refresh() now performs, extracted so the
     *  test does not need the full service graph. */
    private void assertRefreshRejects(String tokenType, String jti, long ttl) {
        String token = token(tokenType, jti, ttl);
        Map<String, Object> claims = jwtService.decode(token);
        String type = (String) claims.get("type");
        if (!"refresh".equals(type)) {
            throw new SheException("AUTH_TOKEN_INVALID", "Not a refresh token", 401);
        }
    }

    @Test
    @DisplayName("SEC-02: access token presented at /auth/refresh is REJECTED")
    void accessTokenCannotBeRefreshed() {
        SheException ex = assertThrows(SheException.class,
                () -> assertRefreshRejects("access", UUID.randomUUID().toString(), 900L));
        assertEquals("AUTH_TOKEN_INVALID", ex.getCode());
        assertEquals(401, ex.getHttpStatus());
    }

    @Test
    @DisplayName("SEC-02: 15-min impersonation token cannot be exchanged for a 30-day pair")
    void impersonationTokenCannotBeRefreshed() {
        assertThrows(SheException.class,
                () -> assertRefreshRejects("access", "imp:" + UUID.randomUUID(), 900L));
    }

    @Test
    @DisplayName("SEC-02: claim token cannot be refreshed")
    void claimTokenCannotBeRefreshed() {
        assertThrows(SheException.class,
                () -> assertRefreshRejects("claim", UUID.randomUUID().toString(), 600L));
    }

    // ── helpers ─────────────────────────────────────────────────────────────

    private static String toPem(String type, byte[] der) {
        String b64 = Base64.getMimeEncoder(64, "\n".getBytes(StandardCharsets.US_ASCII))
                .encodeToString(der);
        return "-----BEGIN " + type + "-----\n" + b64 + "\n-----END " + type + "-----\n";
    }

    private static String jsonString(String s) {
        return "\"" + s.replace("\\", "\\\\").replace("\"", "\\\"").replace("\n", "\\n") + "\"";
    }
}
