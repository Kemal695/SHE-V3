package et.she.v3.security;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.config.SecurityConfig;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.test.web.servlet.MockMvc;

import java.util.HashMap;
import java.util.Map;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.delete;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * QUA-12 — the scene-delete role gate moved from SceneController into
 * SecurityConfig (DELETE /api/v3/scenes/* is ADMIN+ per V3-API-SPECIFICATION
 * §8.1). This slice loads the REAL SecurityConfig chain (only JwtService and
 * Redis are mocked, as in AdminAuthWebTest) and pins:
 *
 * <ol>
 *   <li>A plain USER gets 403 with the EXACT envelope the old in-controller
 *       guard produced (AUTH_FORBIDDEN / "Only platform admins can delete
 *       scenes") — the wire contract did not change with the move.</li>
 *   <li>PLATFORM_ADMIN and SUPER_ADMIN pass.</li>
 *   <li>The matcher is DELETE-scoped: a USER can still GET the same path
 *       (no over-blocking of the ordinary scene routes).</li>
 * </ol>
 */
@WebMvcTest(controllers = SceneDeleteRoleGuardWebTest.ProbeController.class)
@Import({SecurityConfig.class, SceneDeleteRoleGuardWebTest.ProbeController.class})
class SceneDeleteRoleGuardWebTest {

    @Autowired MockMvc mockMvc;
    @Autowired ObjectMapper objectMapper;

    @MockitoBean JwtService jwtService;
    // See AdminAuthWebTest for why these mocks are needed: the slice
    // instantiates the real filter components (RateLimitFilter against mocked
    // Redis, InternalTokenFilter via SheProperties, JwtAuthenticationFilter
    // via TokenBlacklistService).
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    /** Stands in for the scene routes — the matcher is what's under test. */
    @org.springframework.web.bind.annotation.RestController
    static class ProbeController {
        @org.springframework.web.bind.annotation.DeleteMapping("/api/v3/scenes/{id}")
        public Map<String, Object> delete() { return Map.of("probe", "scene-deleted"); }

        @org.springframework.web.bind.annotation.GetMapping("/api/v3/scenes/{id}")
        public Map<String, Object> get() { return Map.of("probe", "scene-detail"); }
    }

    private static final String SCENE_ID = "99999999-9999-9999-9999-999999999999";

    @Test
    @DisplayName("A plain USER deleting a scene gets the exact old 403 envelope (AUTH_FORBIDDEN)")
    void plainUserCannotDeleteScenes() throws Exception {
        givenTokenRole("USER");

        mockMvc.perform(delete("/api/v3/scenes/{id}", SCENE_ID).header("Authorization", "Bearer tok-USER"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("AUTH_FORBIDDEN"))
                .andExpect(jsonPath("$.error.message").value("Only platform admins can delete scenes"))
                .andExpect(jsonPath("$.error.http_status").value(403));
    }

    @Test
    @DisplayName("No token at all gets 401 (not 403) on scene delete")
    void anonymousIsUnauthorized() throws Exception {
        mockMvc.perform(delete("/api/v3/scenes/{id}", SCENE_ID))
                .andExpect(status().isUnauthorized());
    }

    @Test
    @DisplayName("PLATFORM_ADMIN can delete scenes")
    void platformAdminAllowed() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(delete("/api/v3/scenes/{id}", SCENE_ID)
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.probe").value("scene-deleted"));
    }

    @Test
    @DisplayName("SUPER_ADMIN can delete scenes too")
    void superAdminAllowed() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        mockMvc.perform(delete("/api/v3/scenes/{id}", SCENE_ID)
                        .header("Authorization", "Bearer tok-SUPER_ADMIN"))
                .andExpect(status().isOk());
    }

    @Test
    @DisplayName("The gate is DELETE-scoped: a USER still GETs the same path (no over-blocking)")
    void plainUserStillReadsScenes() throws Exception {
        givenTokenRole("USER");

        mockMvc.perform(get("/api/v3/scenes/{id}", SCENE_ID).header("Authorization", "Bearer tok-USER"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.probe").value("scene-detail"));
    }

    // ── fixtures ──────────────────────────────────────────────────────────────

    /** Makes jwtService.decode("tok-<role>") return claims for that platform_role. */
    private void givenTokenRole(String platformRole) {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", "33333333-3333-3333-3333-333333333333");
        claims.put("email", "probe@she.et");
        claims.put("platform_role", platformRole);
        claims.put("tenant_id", "44444444-4444-4444-4444-444444444444");
        claims.put("tenant_role", "TENANT_ADMIN");
        claims.put("jti", "jti-probe");
        claims.put("type", "access");
        claims.put("token_version", 0L);
        when(jwtService.decode("tok-" + platformRole)).thenReturn(claims);
    }
}
