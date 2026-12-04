package et.she.v3.controller;

import et.she.v3.config.SecurityConfig;
import et.she.v3.entitlement.EntitlementController;
import et.she.v3.entitlement.EntitlementService;
import et.she.v3.entitlement.EntitlementValue;
import et.she.v3.security.JwtService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * Dynamic grants visibility (2026-12-05): {@code GET /api/v3/me/entitlements}
 * carries a {@code grants} array next to {@code data} and {@code plan}, so the
 * plan card can show what was given beyond the plan — a support boost
 * ("+5 devices, until Jan 5") or a campaign giveaway ("Holiday bundle") —
 * from the same source of truth the engine enforces from.
 *
 * <p>Backward compatibility is pinned both ways: consumers that ignore
 * {@code grants} keep working, and a customer with no grants sees an empty
 * array rather than a missing key.
 */
@WebMvcTest(controllers = EntitlementController.class)
@Import(SecurityConfig.class)
class MeGrantsWebTest {

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    @MockitoBean EntitlementService entitlementService;

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
        et.she.v3.config.SheProperties.Mqtt mqtt =
                org.mockito.Mockito.mock(et.she.v3.config.SheProperties.Mqtt.class);
        when(mqtt.internalToken()).thenReturn("test-internal-token");
        when(sheProperties.mqtt()).thenReturn(mqtt);
    }

    private static final UUID USER = UUID.fromString("33333333-3333-3333-3333-333333333333");

    @Test
    @DisplayName("grants array carries support overrides and campaign giveaways, per key")
    void grantsShape() throws Exception {
        givenToken();

        when(entitlementService.me(USER)).thenReturn(List.of(
                new EntitlementService.MeEntry("devices.total", EntitlementValue.num(10),
                        3, "count", null, null)));
        when(entitlementService.planOf(USER)).thenReturn(new EntitlementService.PlanView(
                "plan_free", "FREE", "Free", "B2C_FREE", "FREE_FALLBACK",
                null, null, null, new BigDecimal("0"), new BigDecimal("0"), "FREE"));
        when(entitlementService.activeGrants(USER)).thenReturn(List.of(
                new EntitlementService.GrantView("OVERRIDE", "devices.total", "INCREASE", 10,
                        Instant.parse("2026-12-05T10:00:00Z"),
                        Instant.parse("2027-01-04T00:00:00Z"),
                        "Apology for the outage", null),
                new EntitlementService.GrantView("CAMPAIGN", "energy.basic_monitoring", null, true,
                        Instant.parse("2026-12-05T10:00:00Z"),
                        Instant.parse("2027-01-04T00:00:00Z"),
                        null, "Holiday giveaway")));

        mockMvc.perform(get("/api/v3/me/entitlements")
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.grants.length()").value(2))
                .andExpect(jsonPath("$.grants[0].source").value("OVERRIDE"))
                .andExpect(jsonPath("$.grants[0].key").value("devices.total"))
                .andExpect(jsonPath("$.grants[0].operation").value("INCREASE"))
                .andExpect(jsonPath("$.grants[0].value").value(10))
                .andExpect(jsonPath("$.grants[0].expiresAt").value("2027-01-04T00:00:00Z"))
                .andExpect(jsonPath("$.grants[0].reason").value("Apology for the outage"))
                .andExpect(jsonPath("$.grants[1].source").value("CAMPAIGN"))
                .andExpect(jsonPath("$.grants[1].key").value("energy.basic_monitoring"))
                .andExpect(jsonPath("$.grants[1].value").value(true))
                .andExpect(jsonPath("$.grants[1].name").value("Holiday giveaway"))
                // the pre-existing halves are untouched
                .andExpect(jsonPath("$.data[0].key").value("devices.total"))
                .andExpect(jsonPath("$.plan.isFree").value(true));
    }

    @Test
    @DisplayName("no grants — empty array, never a missing key")
    void noGrantsIsEmptyArray() throws Exception {
        givenToken();

        when(entitlementService.me(USER)).thenReturn(List.of());
        when(entitlementService.planOf(USER)).thenReturn(new EntitlementService.PlanView(
                "plan_free", "FREE", "Free", "B2C_FREE", "FREE_FALLBACK",
                null, null, null, new BigDecimal("0"), new BigDecimal("0"), "FREE"));
        when(entitlementService.activeGrants(USER)).thenReturn(List.of());

        mockMvc.perform(get("/api/v3/me/entitlements")
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.grants").isArray())
                .andExpect(jsonPath("$.grants.length()").value(0))
                .andExpect(jsonPath("$.plan.effectiveTier").value("FREE"));
    }

    // ── fixtures ──────────────────────────────────────────────────────────────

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
}
