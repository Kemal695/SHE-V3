package et.she.v3.security;

import et.she.v3.config.SecurityConfig;
import et.she.v3.config.SheProperties;
import et.she.v3.security.filters.RateLimitFilter;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.util.Map;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.*;

/**
 * SEC-01 regression — the /internal/** prefix must be unreachable without the
 * internal token, and must fail CLOSED when the token is not configured.
 *
 * <p>Before the fix, {@code /internal/**} was {@code permitAll()} with a comment
 * claiming a network ACL existed. No document stated that ACL, and the backend
 * binds every interface — so anything that could reach port 8080 could mint
 * CA-signed device certificates, revoke certificates by serial, insert
 * {@code device_certs} rows and evaluate entitlements.
 *
 * <p>This test loads the REAL {@link SecurityConfig} chain (only
 * {@link JwtService} and Redis are mocked) and drives the real
 * {@code InternalTokenFilter}. A probe controller stands in for the internal
 * endpoints: the unit under test is the gate, not the endpoint logic.
 */
@WebMvcTest(controllers = InternalTokenWebTest.ProbeController.class)
@Import({SecurityConfig.class, InternalTokenWebTest.ProbeController.class})
class InternalTokenWebTest {

    private static final String TOKEN = "test-internal-token";

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    @MockitoBean SheProperties sheProperties;
    @MockitoBean TokenBlacklistService tokenBlacklistService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean SheProperties.Mqtt mqtt;

    /** Stands in for the internal controllers (CaController, FactoryService…). */
    @org.springframework.web.bind.annotation.RestController
    static class ProbeController {
        @org.springframework.web.bind.annotation.GetMapping("/internal/certs")
        public Map<String, Object> certs() { return Map.of("probe", "certs"); }
    }

    @org.junit.jupiter.api.BeforeEach
    void wire() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
        when(sheProperties.mqtt()).thenReturn(mqtt);
    }

    @Test
    @DisplayName("No X-Internal-Token on /internal/** → 401 AUTH_TOKEN_INVALID")
    void missingTokenIsUnauthorized() throws Exception {
        when(mqtt.internalToken()).thenReturn(TOKEN);

        mockMvc.perform(get("/internal/certs"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error.code").value("AUTH_TOKEN_INVALID"));
    }

    @Test
    @DisplayName("A wrong X-Internal-Token → 401, constant-time compare")
    void wrongTokenIsUnauthorized() throws Exception {
        when(mqtt.internalToken()).thenReturn(TOKEN);

        mockMvc.perform(get("/internal/certs").header("X-Internal-Token", "not-the-token"))
                .andExpect(status().isUnauthorized())
                .andExpect(jsonPath("$.error.code").value("AUTH_TOKEN_INVALID"));
    }

    @Test
    @DisplayName("The configured token reaches the internal endpoint")
    void correctTokenIsAllowed() throws Exception {
        when(mqtt.internalToken()).thenReturn(TOKEN);

        mockMvc.perform(get("/internal/certs").header("X-Internal-Token", TOKEN))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.probe").value("certs"));
    }

    @Test
    @DisplayName("Unset token → 500 fail-closed, never 'open'")
    void unsetTokenFailsClosed() throws Exception {
        when(mqtt.internalToken()).thenReturn(null);

        mockMvc.perform(get("/internal/certs").header("X-Internal-Token", "anything"))
                .andExpect(status().is5xxServerError())
                .andExpect(jsonPath("$.error.code").value("INTERNAL_ERROR"));
    }

    @Test
    @DisplayName("Blank token → 500 fail-closed too")
    void blankTokenFailsClosed() throws Exception {
        when(mqtt.internalToken()).thenReturn("   ");

        mockMvc.perform(get("/internal/certs").header("X-Internal-Token", "   "))
                .andExpect(status().is5xxServerError())
                .andExpect(jsonPath("$.error.code").value("INTERNAL_ERROR"));
    }
}
