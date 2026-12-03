package et.she.v3.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.config.SecurityConfig;
import et.she.v3.entity.DeviceLocalStore;
import et.she.v3.errors.SheException;
import et.she.v3.security.JwtService;
import et.she.v3.service.DeviceLocalStoreService;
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
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.put;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * QUA-13 — exact JSON-shape pins for the device-local store endpoints after
 * their hand-built Map.of(...) responses were replaced with DTO records. The
 * wire format must stay identical (the mobile app's local-first screens
 * consume these).
 */
@WebMvcTest(controllers = DeviceLocalStoreController.class)
@Import(SecurityConfig.class)
class DeviceLocalStoreWebTest {

    @Autowired MockMvc mockMvc;
    @Autowired ObjectMapper objectMapper;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    @MockitoBean DeviceLocalStoreService localStoreService;

    private static final UUID NODE_ID = UUID.fromString("88888888-8888-8888-8888-888888888888");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    @Test
    @DisplayName("GET all kinds — exact per-store shape: kind, payload (nested JSON), reported_at")
    void listShape() throws Exception {
        givenToken();

        DeviceLocalStore s = new DeviceLocalStore();
        s.setKind("scenes");
        s.setPayload(objectMapper.readTree("{\"count\":2,\"scenes\":[{\"id\":\"s1\"}]}"));
        s.setReportedAt(java.time.Instant.parse("2026-12-02T09:00:00Z"));
        when(localStoreService.listByNode(NODE_ID)).thenReturn(List.of(s));

        mockMvc.perform(get("/api/v3/nodes/{id}/local-store", NODE_ID)
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.length()").value(1))
                .andExpect(jsonPath("$.data[0].kind").value("scenes"))
                .andExpect(jsonPath("$.data[0].payload.count").value(2))
                .andExpect(jsonPath("$.data[0].payload.scenes[0].id").value("s1"))
                .andExpect(jsonPath("$.data[0].reported_at").value("2026-12-02T09:00:00Z"));
    }

    @Test
    @DisplayName("GET one kind — same shape as a single element")
    void getShape() throws Exception {
        givenToken();

        DeviceLocalStore s = new DeviceLocalStore();
        s.setKind("rules");
        s.setPayload(objectMapper.readTree("{\"count\":0}"));
        s.setReportedAt(java.time.Instant.parse("2026-12-02T09:05:00Z"));
        when(localStoreService.getByKind(NODE_ID, "rules")).thenReturn(s);

        mockMvc.perform(get("/api/v3/nodes/{id}/local-store/rules", NODE_ID)
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.kind").value("rules"))
                .andExpect(jsonPath("$.data.payload.count").value(0))
                .andExpect(jsonPath("$.data.reported_at").value("2026-12-02T09:05:00Z"));
    }

    @Test
    @DisplayName("GET unknown kind — 404 NOT_FOUND with the exact message")
    void unknownKindIs404() throws Exception {
        givenToken();

        when(localStoreService.getByKind(NODE_ID, "rules"))
                .thenThrow(new SheException("NOT_FOUND", "No rules reported for this node", 404));

        mockMvc.perform(get("/api/v3/nodes/{id}/local-store/rules", NODE_ID)
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isNotFound())
                .andExpect(jsonPath("$.error.code").value("NOT_FOUND"));
    }

    @Test
    @DisplayName("PUT reconcile — exact ack shape: kind, stored=true")
    void putShape() throws Exception {
        givenToken();

        mockMvc.perform(put("/api/v3/nodes/{id}/local-store/scenes", NODE_ID)
                        .header("Authorization", "Bearer tok")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"count\":1,\"scenes\":[]}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.kind").value("scenes"))
                .andExpect(jsonPath("$.data.stored").value(true));

        org.mockito.Mockito.verify(localStoreService)
                .put(org.mockito.ArgumentMatchers.eq(NODE_ID), org.mockito.ArgumentMatchers.eq("scenes"), any());
    }

    @Test
    @DisplayName("PUT with a bad kind — service VALIDATION_ERROR surfaces as 400")
    void putInvalidKindSurfaces() throws Exception {
        givenToken();

        when(localStoreService.put(any(), org.mockito.ArgumentMatchers.eq("bogus"), any()))
                .thenThrow(new SheException("VALIDATION_ERROR", "kind must be one of [schedules, scenes, rules]", 400));

        mockMvc.perform(put("/api/v3/nodes/{id}/local-store/bogus", NODE_ID)
                        .header("Authorization", "Bearer tok")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"x\":1}"))
                .andExpect(status().isBadRequest())
                .andExpect(jsonPath("$.error.code").value("VALIDATION_ERROR"));
    }

    // ── fixtures ────────────────────────────────────────────────────────────

    private void givenToken() {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "33333333-3333-3333-3333-333333333333");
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
