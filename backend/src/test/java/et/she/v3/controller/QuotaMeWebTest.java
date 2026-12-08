package et.she.v3.controller;

import et.she.v3.config.SecurityConfig;
import et.she.v3.entitlement.QuotaController;
import et.she.v3.entitlement.QuotaSweepService;
import et.she.v3.security.JwtService;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.time.Instant;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.anyList;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * V53 quota conformance — the shape of GET /api/v3/me/quota (the banner /
 * keeper-picker feed) and PUT /api/v3/me/quota/keepers (the customer's
 * "keep these" choice).
 */
@WebMvcTest(controllers = QuotaController.class)
@Import(SecurityConfig.class)
class QuotaMeWebTest {

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    @MockitoBean QuotaSweepService quotaSweepService;

    private static final UUID USER = UUID.fromString("33333333-3333-3333-3333-333333333333");

    @BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
        et.she.v3.config.SheProperties.Mqtt mqtt =
                org.mockito.Mockito.mock(et.she.v3.config.SheProperties.Mqtt.class);
        when(mqtt.internalToken()).thenReturn("test-internal-token");
        when(sheProperties.mqtt()).thenReturn(mqtt);
    }

    private void givenToken() {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", USER.toString());
        claims.put("email", "user@she.et");
        claims.put("platform_role", "USER");
        claims.put("tenant_id", "44444444-4444-4444-4444-444444444444");
        claims.put("tenant_role", "TENANT_ADMIN");
        claims.put("jti", "jti-test");
        claims.put("type", "access");
        claims.put("token_version", 0L);
        when(jwtService.decode("tok")).thenReturn(claims);
    }

    private static QuotaSweepService.QuotaResource res(UUID id, String name,
                                                       boolean locked, boolean keeper) {
        return new QuotaSweepService.QuotaResource(id, name, locked, keeper);
    }

    @Test
    @DisplayName("quota snapshot: mode, grace window, per-key status and resources")
    void quotaSnapshot() throws Exception {
        givenToken();

        UUID lockedDevice = UUID.randomUUID();
        UUID keeperDevice = UUID.randomUUID();
        QuotaSweepService.KeyStatus devices = new QuotaSweepService.KeyStatus(
                "devices.total", "device", 5, 28, 5, 23, "ENFORCED",
                Instant.parse("2026-11-22T03:30:00Z"),
                Instant.parse("2026-12-06T03:30:00Z"), 0,
                List.of(res(lockedDevice, "Kitchen light", true, false),
                        res(keeperDevice, "Gate", false, true)));
        QuotaSweepService.KeyStatus scenes = new QuotaSweepService.KeyStatus(
                "scenes.max_scenes", "scene", 2, 2, 2, 0, "WITHIN",
                null, null, 0, List.of());
        when(quotaSweepService.status(USER)).thenReturn(new QuotaSweepService.QuotaSnapshot(
                "enforce", 14, false, List.of(devices, scenes)));

        mockMvc.perform(get("/api/v3/me/quota").header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.mode").value("enforce"))
                .andExpect(jsonPath("$.graceDays").value(14))
                .andExpect(jsonPath("$.keys.length()").value(2))
                .andExpect(jsonPath("$.keys[0].key").value("devices.total"))
                .andExpect(jsonPath("$.keys[0].limit").value(5))
                .andExpect(jsonPath("$.keys[0].total").value(28))
                .andExpect(jsonPath("$.keys[0].active").value(5))
                .andExpect(jsonPath("$.keys[0].locked").value(23))
                .andExpect(jsonPath("$.keys[0].state").value("ENFORCED"))
                .andExpect(jsonPath("$.keys[0].graceUntil").value("2026-12-06T03:30:00Z"))
                .andExpect(jsonPath("$.keys[0].resources[0].locked").value(true))
                .andExpect(jsonPath("$.keys[0].resources[1].keeper").value(true))
                .andExpect(jsonPath("$.keys[1].state").value("WITHIN"));
    }

    @Test
    @DisplayName("keepers PUT: the refreshed key status comes back under data")
    void keepersPut() throws Exception {
        givenToken();

        UUID keep = UUID.randomUUID();
        when(quotaSweepService.setKeepers(eq(USER), eq("devices.total"), anyList()))
                .thenReturn(new QuotaSweepService.KeyStatus(
                        "devices.total", "device", 5, 28, 5, 23, "ENFORCED",
                        null, null, 0, List.of(res(keep, "Gate", false, true))));

        mockMvc.perform(put("/api/v3/me/quota/keepers")
                        .header("Authorization", "Bearer tok")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"key\":\"devices.total\",\"keepIds\":[\"" + keep + "\"],\"bogus\":1}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.key").value("devices.total"))
                .andExpect(jsonPath("$.data.resources[0].name").value("Gate"))
                .andExpect(jsonPath("$.data.resources[0].keeper").value(true));
    }
}
