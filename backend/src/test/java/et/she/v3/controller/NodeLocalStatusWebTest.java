package et.she.v3.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.config.SecurityConfig;
import et.she.v3.dto.LocalStatusDtos;
import et.she.v3.security.JwtService;
import et.she.v3.service.NodeLocalStatusService;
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
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.get;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * QUA-13 — exact JSON-shape pins for the local status page after its
 * hand-assembled HashMap response was replaced with DTO records. The wire
 * format must stay identical: absent report/cert surface as OMITTED keys
 * (app-wide non_null inclusion — the old HashMap nulls serialized to the same
 * omission; the admin console's device Security tab distinguishes "no report
 * yet" from zeros).
 */
@WebMvcTest(controllers = NodeLocalStatusController.class)
@Import(SecurityConfig.class)
class NodeLocalStatusWebTest {

    @Autowired MockMvc mockMvc;
    @Autowired ObjectMapper objectMapper;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;

    @MockitoBean NodeLocalStatusService localStatusService;

    private static final UUID NODE_ID = UUID.fromString("88888888-8888-8888-8888-888888888888");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    @Test
    @DisplayName("Full report — exact nested shape: node/report/cert/mirror with all fields")
    void fullReportShape() throws Exception {
        givenToken();

        when(localStatusService.buildReport(NODE_ID)).thenReturn(
                new LocalStatusDtos.LocalStatusReport(
                        new LocalStatusDtos.NodeInfo(true, "2026-12-02T08:59:00Z", "1.4.2", "SHE-R8"),
                        new LocalStatusDtos.ReportEntry(
                                objectMapper.readTree("{\"clock\":{\"source\":\"ntp\"},\"free_heap\":91000}"),
                                "2026-12-02T08:58:30Z"),
                        new LocalStatusDtos.CertInfo(
                                "she-8888", "1234abcd", "ACTIVE",
                                "2026-10-01T00:00:00Z", "2027-10-01T00:00:00Z",
                                62L, 303L),
                        List.of(new LocalStatusDtos.MirrorEntry("rules", "2026-12-02T08:50:00Z", 540L),
                                new LocalStatusDtos.MirrorEntry("scenes", "2026-12-02T08:55:00Z", 240L))));

        mockMvc.perform(get("/api/v3/nodes/{id}/local-status", NODE_ID)
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                // node block
                .andExpect(jsonPath("$.data.node.online").value(true))
                .andExpect(jsonPath("$.data.node.last_seen_at").value("2026-12-02T08:59:00Z"))
                .andExpect(jsonPath("$.data.node.firmware_version").value("1.4.2"))
                .andExpect(jsonPath("$.data.node.sku").value("SHE-R8"))
                // report block (nested payload JSON)
                .andExpect(jsonPath("$.data.report.payload.clock.source").value("ntp"))
                .andExpect(jsonPath("$.data.report.payload.free_heap").value(91000))
                .andExpect(jsonPath("$.data.report.reported_at").value("2026-12-02T08:58:30Z"))
                // cert block
                .andExpect(jsonPath("$.data.cert.cn").value("she-8888"))
                .andExpect(jsonPath("$.data.cert.serial").value("1234abcd"))
                .andExpect(jsonPath("$.data.cert.status").value("ACTIVE"))
                .andExpect(jsonPath("$.data.cert.issued_at").value("2026-10-01T00:00:00Z"))
                .andExpect(jsonPath("$.data.cert.expires_at").value("2027-10-01T00:00:00Z"))
                .andExpect(jsonPath("$.data.cert.age_days").value(62))
                .andExpect(jsonPath("$.data.cert.days_left").value(303))
                // mirror block (kind-sorted by the service)
                .andExpect(jsonPath("$.data.mirror.length()").value(2))
                .andExpect(jsonPath("$.data.mirror[0].kind").value("rules"))
                .andExpect(jsonPath("$.data.mirror[0].reported_at").value("2026-12-02T08:50:00Z"))
                .andExpect(jsonPath("$.data.mirror[0].age_s").value(540))
                .andExpect(jsonPath("$.data.mirror[1].kind").value("scenes"))
                .andExpect(jsonPath("$.data.mirror[1].age_s").value(240));
    }

    @Test
    @DisplayName("Pre-kit board — report/cert keys omitted (non_null inclusion), never fake zeros")
    void absentBlocksAreExplicitNulls() throws Exception {
        givenToken();

        when(localStatusService.buildReport(NODE_ID)).thenReturn(
                new LocalStatusDtos.LocalStatusReport(
                        new LocalStatusDtos.NodeInfo(false, null, null, "SHE-R4"),
                        null,
                        null,
                        List.of()));

        mockMvc.perform(get("/api/v3/nodes/{id}/local-status", NODE_ID)
                        .header("Authorization", "Bearer tok"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.node.online").value(false))
                // The app-wide spring.jackson.default-property-inclusion: non_null
                // (application.yml, unchanged since P2) means null values — Java-side
                // explicit nulls in the DTO record — are OMITTED on the wire. The old
                // HashMap put(..., null) serialized to the same omission, so these
                // doesNotExist() pins match the pre-QUA-13 byte-level wire format; the
                // console's "no report yet" branch fires on a missing key just the same.
                .andExpect(jsonPath("$.data.node.last_seen_at").doesNotExist())
                .andExpect(jsonPath("$.data.node.firmware_version").doesNotExist())
                .andExpect(jsonPath("$.data.node.sku").value("SHE-R4"))
                .andExpect(jsonPath("$.data.report").doesNotExist())
                .andExpect(jsonPath("$.data.cert").doesNotExist())
                .andExpect(jsonPath("$.data.mirror").isEmpty());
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
