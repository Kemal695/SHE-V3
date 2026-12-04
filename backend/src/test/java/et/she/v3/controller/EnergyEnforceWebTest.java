package et.she.v3.controller;

import et.she.v3.config.SecurityConfig;
import et.she.v3.entity.Node;
import et.she.v3.entitlement.EntitlementGuard;
import et.she.v3.entitlement.EntitlementService;
import et.she.v3.entitlement.EntitlementValue;
import et.she.v3.entitlement.UsageResolver;
import et.she.v3.security.JwtService;
import et.she.v3.service.NodeService;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.test.context.TestPropertySource;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * SEC-06 graduation — the end-to-end wiring proof that an ENFORCE point
 * actually blocks through the web layer: controller → real
 * {@link EntitlementGuard} → mocked {@link EntitlementService} (denied) →
 * {@code 403 ENTITLEMENT_LOCKED} in the standard error envelope.
 *
 * <p>The energy point is the right seam for this test: its gate is a feature
 * check, which (unlike quota checks) needs no advisory-lock transaction, so
 * the wiring is exercised exactly as production runs it without a database.
 *
 * <p>Properties flip this ONE point to enforce; the default in
 * application.yml is enforce since the 2026-12-04 product decision, but tests
 * must not depend on deployment config — the mode is stated here.
 */
@WebMvcTest(controllers = EnergyController.class)
@Import({SecurityConfig.class, EntitlementGuard.class})
@TestPropertySource(properties = "ent.check.energy.mode=enforce")
class EnergyEnforceWebTest {

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    @MockitoBean NodeService nodeService;
    @MockitoBean et.she.v3.energy.EnergyService energyService;
    @MockitoBean EntitlementService entitlementService;
    @MockitoBean UsageResolver usageResolver;
    @MockitoBean JdbcTemplate jdbcTemplate;

    /** The guard takes a MeterRegistry; WebMvcTest does not provide one. */
    @org.springframework.boot.test.context.TestConfiguration
    static class MeterConfig {
        @org.springframework.context.annotation.Bean
        io.micrometer.core.instrument.MeterRegistry meterRegistry() {
            return new io.micrometer.core.instrument.simple.SimpleMeterRegistry();
        }
    }

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    private static final UUID NODE_ID = UUID.fromString("55555555-5555-5555-5555-555555555555");
    private static final UUID HOME_ID = UUID.fromString("22222222-2222-2222-2222-222222222222");
    private static final UUID OWNER = UUID.fromString("11111111-1111-1111-1111-111111111111");

    @Test
    @DisplayName("enforce + plan without energy -> 403 ENTITLEMENT_LOCKED, service never queried")
    void enforceBlocksEnergyView() throws Exception {
        givenToken();

        Node node = new Node();
        node.setId(NODE_ID);
        node.setHomeId(HOME_ID);
        when(nodeService.requireActiveNode(NODE_ID, "GUEST")).thenReturn(node);
        when(jdbcTemplate.queryForObject(anyString(), eq(UUID.class), any()))
                .thenReturn(OWNER);                                  // ownerOf(home)
        when(entitlementService.check(OWNER, "energy.basic_monitoring", 0))
                .thenReturn(new EntitlementService.CheckResult(false, "energy.basic_monitoring",
                        EntitlementValue.flag(false), null, null, "PLAN",
                        Map.of("feature", "energy.basic_monitoring", "plan", "PREMIUM")));

        mockMvc.perform(get("/api/v3/nodes/{id}/energy", NODE_ID)
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("ENTITLEMENT_LOCKED"))
                .andExpect(jsonPath("$.error.http_status").value(403))
                .andExpect(jsonPath("$.error.details.key").value("energy.basic_monitoring"))
                .andExpect(jsonPath("$.error.details.lockedReason").value("PLAN"))
                .andExpect(jsonPath("$.error.details.upsellHint.plan").value("PREMIUM"));

        // the gate fired BEFORE the paid work: no energy query for a locked plan
        verify(energyService, never())
                .getEnergySummary(any(), any(), any(), any());
    }

    @Test
    @DisplayName("enforce + plan with energy -> 200, history window clamped to retention days")
    void enforceClampsHistoryWindow() throws Exception {
        givenToken();

        Node node = new Node();
        node.setId(NODE_ID);
        node.setHomeId(HOME_ID);
        when(nodeService.requireActiveNode(NODE_ID, "GUEST")).thenReturn(node);
        when(jdbcTemplate.queryForObject(anyString(), eq(UUID.class), any()))
                .thenReturn(OWNER);
        when(entitlementService.check(OWNER, "energy.basic_monitoring", 0))
                .thenReturn(new EntitlementService.CheckResult(true, "energy.basic_monitoring",
                        EntitlementValue.flag(true), null, null, null, null));
        Map<String, EntitlementValue> effective = Map.of(
                "energy.history_days", EntitlementValue.num(7));
        when(entitlementService.evaluate(OWNER)).thenReturn(
                new et.she.v3.entitlement.EvaluationResult(OWNER, effective, Map.of(),
                        java.time.Instant.now(), java.util.List.of(), false));
        when(energyService.getDailyEnergy(any(), eq(NODE_ID), eq(7)))
                .thenReturn(List.of(Map.of("day", "2026-12-04", "kwh", 1.25)));

        mockMvc.perform(get("/api/v3/nodes/{id}/energy/daily", NODE_ID)
                        .param("days", "365")
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.length()").value(1))
                .andExpect(jsonPath("$.data[0].day").value("2026-12-04"));
        // 365 was narrowed to the plan's 7 days — a clamp, never a denial
        verify(energyService).getDailyEnergy(any(), eq(NODE_ID), eq(7));
    }

    // ── fixtures ──────────────────────────────────────────────────────────────

    private void givenToken() {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", OWNER.toString());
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
