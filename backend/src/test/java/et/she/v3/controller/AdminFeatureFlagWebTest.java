package et.she.v3.controller;

import et.she.v3.config.SecurityConfig;
import et.she.v3.entity.FeatureFlag;
import et.she.v3.errors.SheException;
import et.she.v3.security.JwtService;
import et.she.v3.tenant.FeatureFlagService;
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

import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * QUA-13 — exact JSON-shape pins for the feature-flag console endpoints after
 * their hand-built Map.of(...) responses were replaced with DTO records. The
 * wire format must stay identical (same fields, same nesting, same
 * empty-string defaults) because the admin console consumes these.
 */
@WebMvcTest(controllers = AdminFeatureFlagController.class)
@Import(SecurityConfig.class)
class AdminFeatureFlagWebTest {

    @Autowired MockMvc mockMvc;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    @MockitoBean FeatureFlagService featureFlagService;

    private static final UUID TENANT_ID = UUID.fromString("44444444-4444-4444-4444-444444444444");
    private static final UUID FLAG_ID   = UUID.fromString("77777777-7777-7777-7777-777777777777");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    @Test
    @DisplayName("GET list — exact per-flag shape incl. config default {} and updated_at")
    void listShape() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        FeatureFlag f = new FeatureFlag();
        f.setId(FLAG_ID);
        f.setFlagKey("voice_enabled");
        f.setEnabled(true);
        f.setRolloutPercent((short) 50);
        f.setConfig(null);                       // null config renders as {}
        f.setUpdatedAt(java.time.Instant.parse("2026-12-01T10:00:00Z"));
        when(featureFlagService.listForTenant(TENANT_ID)).thenReturn(List.of(f));

        mockMvc.perform(get("/api/admin/feature-flags").header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.length()").value(1))
                .andExpect(jsonPath("$.data[0].id").value(FLAG_ID.toString()))
                .andExpect(jsonPath("$.data[0].flag_key").value("voice_enabled"))
                .andExpect(jsonPath("$.data[0].enabled").value(true))
                .andExpect(jsonPath("$.data[0].rollout_percent").value(50))
                .andExpect(jsonPath("$.data[0].config").isMap())
                .andExpect(jsonPath("$.data[0].config").isEmpty())
                .andExpect(jsonPath("$.data[0].updated_at").value("2026-12-01T10:00:00Z"));
    }

    @Test
    @DisplayName("PUT update — exact acknowledgement shape (flag_key/enabled/rollout_percent/updated_at)")
    void updateShape() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        FeatureFlag saved = new FeatureFlag();
        saved.setFlagKey("energy_anomaly_alerts");
        saved.setEnabled(false);
        saved.setRolloutPercent((short) 0);
        saved.setUpdatedAt(java.time.Instant.parse("2026-12-02T11:30:00Z"));
        when(featureFlagService.updateFlag(eq(TENANT_ID), eq("energy_anomaly_alerts"),
                eq(false), eq((short) 0), any(), any()))
                .thenReturn(saved);

        mockMvc.perform(put("/api/admin/feature-flags/{key}", "energy_anomaly_alerts")
                        .header("Authorization", "Bearer tok")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"enabled\":false,\"rollout_percent\":0}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.flag_key").value("energy_anomaly_alerts"))
                .andExpect(jsonPath("$.data.enabled").value(false))
                .andExpect(jsonPath("$.data.rollout_percent").value(0))
                .andExpect(jsonPath("$.data.updated_at").value("2026-12-02T11:30:00Z"));
    }

    @Test
    @DisplayName("PUT update — rollout_percent out of range surfaces the service's 422 VALIDATION_FAILED")
    void updateValidationSurfaces() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        when(featureFlagService.updateFlag(eq(TENANT_ID), eq("bad_flag"),
                isNull(), eq((short) 150), isNull(), any()))
                .thenThrow(new SheException("VALIDATION_FAILED", "rollout_percent must be 0-100", 422));

        mockMvc.perform(put("/api/admin/feature-flags/{key}", "bad_flag")
                        .header("Authorization", "Bearer tok")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"rollout_percent\":150}"))
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.error.code").value("VALIDATION_FAILED"));
    }

    // ── fixtures ────────────────────────────────────────────────────────────

    private void givenTokenRole(String platformRole) {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "33333333-3333-3333-3333-333333333333");
        claims.put("email", "admin@she.et");
        claims.put("platform_role", platformRole);
        claims.put("tenant_id", TENANT_ID.toString());
        claims.put("tenant_role", "TENANT_ADMIN");
        claims.put("jti", "jti-test");
        claims.put("type", "access");
        claims.put("token_version", 0L);
        when(jwtService.decode("tok")).thenReturn(claims);
    }
}
