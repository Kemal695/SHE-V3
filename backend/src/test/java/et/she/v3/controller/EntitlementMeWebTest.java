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
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * SEC-06 closure — the shape of GET /api/v3/me/entitlements after the plan
 * block was added (product decision 2026-12-04: with every point enforcing,
 * "which plan am I on?" must be answerable from the same endpoint the app
 * already calls for limits).
 *
 * <p>Backward compatibility is the first pin: the key list stays under
 * {@code data} with the unchanged entry shape, so existing consumers (the
 * mobile entitlements client, the console inspector) keep working.
 */
@WebMvcTest(controllers = EntitlementController.class)
@Import(SecurityConfig.class)
class EntitlementMeWebTest {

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
        // InternalTokenFilter (fail-closed on /internal/**) reads the token
        // from SheProperties.mqtt(); the @MockitoBean mock returns null.
        et.she.v3.config.SheProperties.Mqtt mqtt =
                org.mockito.Mockito.mock(et.she.v3.config.SheProperties.Mqtt.class);
        when(mqtt.internalToken()).thenReturn("test-internal-token");
        when(sheProperties.mqtt()).thenReturn(mqtt);
    }

    private static final UUID USER = UUID.fromString("33333333-3333-3333-3333-333333333333");

    @Test
    @DisplayName("paid plan — data list unchanged + plan block with tier/status/renewal/prices")
    void paidPlanBlock() throws Exception {
        givenToken();

        when(entitlementService.me(USER)).thenReturn(List.of(
                new EntitlementService.MeEntry("devices.total", EntitlementValue.num(100),
                        12, "count", null, null),
                new EntitlementService.MeEntry("energy.basic_monitoring",
                        EntitlementValue.flag(true), null, "boolean", null, null),
                new EntitlementService.MeEntry("automations.max_rules",
                        EntitlementValue.num(-1), 4, "count", null, null)));
        when(entitlementService.planOf(USER)).thenReturn(new EntitlementService.PlanView(
                "plan_premium", "PREMIUM", "Premium", "B2C_PREMIUM", "SUBSCRIPTION",
                "ACTIVE", Instant.parse("2027-01-04T00:00:00Z"), null,
                new BigDecimal("900"), new BigDecimal("7560"), "PREMIUM"));

        mockMvc.perform(get("/api/v3/me/entitlements")
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                // the pre-existing key list — unchanged shape, same position
                .andExpect(jsonPath("$.data.length()").value(3))
                .andExpect(jsonPath("$.data[0].key").value("devices.total"))
                .andExpect(jsonPath("$.data[0].value").value(100))
                .andExpect(jsonPath("$.data[0].used").value(12))
                .andExpect(jsonPath("$.data[0].unit").value("count"))
                .andExpect(jsonPath("$.data[0].lockedReason").doesNotExist())
                .andExpect(jsonPath("$.data[2].value").value(-1))
                // the plan block — the new half
                .andExpect(jsonPath("$.plan.id").value("plan_premium"))
                .andExpect(jsonPath("$.plan.tier").value("PREMIUM"))
                .andExpect(jsonPath("$.plan.name").value("Premium"))
                .andExpect(jsonPath("$.plan.legacyPlan").value("B2C_PREMIUM"))
                .andExpect(jsonPath("$.plan.source").value("SUBSCRIPTION"))
                .andExpect(jsonPath("$.plan.status").value("ACTIVE"))
                .andExpect(jsonPath("$.plan.periodEnd").value("2027-01-04T00:00:00Z"))
                .andExpect(jsonPath("$.plan.priceEtb").value(900))
                .andExpect(jsonPath("$.plan.priceEtbAnnual").value(7560))
                .andExpect(jsonPath("$.plan.effectiveTier").value("PREMIUM"))
                .andExpect(jsonPath("$.plan.isFree").value(false));
    }

    @Test
    @DisplayName("no subscription — Free fallback: status/periodEnd omitted, isFree true")
    void freeFallbackBlock() throws Exception {
        givenToken();

        when(entitlementService.me(USER)).thenReturn(List.of(
                new EntitlementService.MeEntry("devices.total", EntitlementValue.num(5),
                        3, "count", null, null),
                new EntitlementService.MeEntry("automations.max_rules",
                        EntitlementValue.num(0), null, "count", "PLAN",
                        Map.of("feature", "automations.max_rules", "plan", "PREMIUM"))));
        when(entitlementService.planOf(USER)).thenReturn(new EntitlementService.PlanView(
                "plan_free", "FREE", "Free", "B2C_FREE", "FREE_FALLBACK",
                null, null, null, new BigDecimal("0"), new BigDecimal("0"), "FREE"));

        mockMvc.perform(get("/api/v3/me/entitlements")
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                // locked keys carry the upsell surface the app renders
                .andExpect(jsonPath("$.data[1].lockedReason").value("PLAN"))
                .andExpect(jsonPath("$.data[1].upsellHint.plan").value("PREMIUM"))
                // the plan block tells the truth: Free, nothing bought
                .andExpect(jsonPath("$.plan.id").value("plan_free"))
                .andExpect(jsonPath("$.plan.tier").value("FREE"))
                .andExpect(jsonPath("$.plan.source").value("FREE_FALLBACK"))
                .andExpect(jsonPath("$.plan.status").doesNotExist())
                .andExpect(jsonPath("$.plan.periodEnd").doesNotExist())
                .andExpect(jsonPath("$.plan.priceEtb").value(0))
                .andExpect(jsonPath("$.plan.effectiveTier").value("FREE"))
                .andExpect(jsonPath("$.plan.isFree").value(true));
    }

    @Test
    @DisplayName("expired paid plan — row still names the plan, effectiveTier says FREE")
    void expiredEffectiveTier() throws Exception {
        givenToken();

        when(entitlementService.me(USER)).thenReturn(List.of());
        when(entitlementService.planOf(USER)).thenReturn(new EntitlementService.PlanView(
                "plan_standard", "STANDARD", "Standard", "B2C_FAMILY", "SUBSCRIPTION",
                "EXPIRED", Instant.parse("2026-11-01T00:00:00Z"), null,
                new BigDecimal("700"), new BigDecimal("5880"), "FREE"));

        mockMvc.perform(get("/api/v3/me/entitlements")
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.plan.tier").value("STANDARD"))
                .andExpect(jsonPath("$.plan.status").value("EXPIRED"))
                .andExpect(jsonPath("$.plan.effectiveTier").value("FREE"))
                .andExpect(jsonPath("$.plan.isFree").value(true));
    }

    @Test
    @DisplayName("internal check endpoint — the standard denial body shape (06 §5)")
    void internalCheckShape() throws Exception {
        when(entitlementService.check(USER, "devices.total", 5))
                .thenReturn(new EntitlementService.CheckResult(false, "devices.total",
                        EntitlementValue.num(5), 5, 5, "LIMIT_REACHED",
                        Map.of("feature", "devices.total", "plan", "PREMIUM")));

        mockMvc.perform(post("/internal/v1/entitlements/check")
                        .header("X-Internal-Token", "test-internal-token")
                        .contentType("application/json")
                        .content("""
                                {"customerId": "%s", "key": "devices.total", "currentUsage": 5}
                                """.formatted(USER)))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.allowed").value(false))
                .andExpect(jsonPath("$.key").value("devices.total"))
                .andExpect(jsonPath("$.limit").value(5))
                .andExpect(jsonPath("$.used").value(5))
                .andExpect(jsonPath("$.reason").value("LIMIT_REACHED"))
                .andExpect(jsonPath("$.upsellHint.plan").value("PREMIUM"));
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
