package et.she.v3.controller;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.audit.AuditService;
import et.she.v3.config.SecurityConfig;
import et.she.v3.repository.AuditLogRepository;
import et.she.v3.security.JwtService;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.security.filters.RateLimitFilter;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.autoconfigure.web.servlet.WebMvcTest;
import org.springframework.test.context.bean.override.mockito.MockitoBean;
import org.springframework.context.annotation.Import;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.data.redis.core.ValueOperations;
import org.springframework.http.MediaType;
import org.springframework.test.web.servlet.MockMvc;

import java.util.HashMap;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.ArgumentMatchers.isNull;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;
import static org.springframework.test.web.servlet.request.MockMvcRequestBuilders.post;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.jsonPath;
import static org.springframework.test.web.servlet.result.MockMvcResultMatchers.status;

/**
 * Wave 3b: POST /api/admin/audit-log/memo — the sanctioned way to get
 * out-of-band actions (direct SQL, emergency manual fixes) into the
 * tamper-evident chain. It exists because of the 30 Nov 2026 incident: the
 * owner's SUPER_ADMIN elevation was performed via direct SQL and left no
 * audit_log row — the privileged action the whole hash chain never saw.
 *
 * <p>Pinned here: SUPER_ADMIN-only (a PLATFORM_ADMIN must not be able to
 * write history), fixed action name (a memo can never masquerade as a real
 * event), and the details shape.</p>
 */
@WebMvcTest(controllers = AdminAuditLogController.class)
@Import(SecurityConfig.class)
class AdminAuditMemoWebTest {

    @Autowired MockMvc mockMvc;
    @Autowired ObjectMapper objectMapper;

    @MockitoBean JwtService jwtService;
    @MockitoBean StringRedisTemplate stringRedisTemplate;
    @MockitoBean ValueOperations<String, String> valueOperations;

    @MockitoBean AuditLogRepository auditLogRepository;
    @MockitoBean TenantContextInterceptor tenantContextInterceptor;
    @MockitoBean AuditService auditService;
    // SEC-01/SEC-02 fixes added these dependencies to SecurityConfig's
    // filter chain: InternalTokenFilter (needs SheProperties) and
    // JwtAuthenticationFilter (needs TokenBlacklistService).
    @MockitoBean et.she.v3.config.SheProperties sheProperties;
    @MockitoBean et.she.v3.security.TokenBlacklistService tokenBlacklistService;


    private static final UUID ADMIN_ID  = UUID.fromString("33333333-3333-3333-3333-333333333333");
    private static final UUID TENANT_ID = UUID.fromString("44444444-4444-4444-4444-444444444444");

    @org.junit.jupiter.api.BeforeEach
    void stubRedis() {
        when(stringRedisTemplate.opsForValue()).thenReturn(valueOperations);
    }

    @Test
    @DisplayName("SUPER_ADMIN records a memo: fixed action name, free text + occurred_at in details")
    void superAdminCanRecordMemo() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        mockMvc.perform(post("/api/admin/audit-log/memo")
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"text\":\"SUPER_ADMIN granted to kemalai695@gmail.com via direct SQL on 30 Nov 2026 (before this endpoint existed)\","
                                + "\"occurred_at\":\"2026-11-30T09:15:00Z\"}"))
                .andExpect(status().isOk())
                .andExpect(jsonPath("$.data.status").value("recorded"))
                .andExpect(jsonPath("$.data.action").value("admin.audit.memo"));

        ArgumentCaptor<Object> details = ArgumentCaptor.forClass(Object.class);
        verify(auditService).record(eq(TENANT_ID), eq("SUPER_ADMIN"), eq(ADMIN_ID),
                eq("admin.audit.memo"), isNull(), isNull(),
                details.capture(), isNull(), isNull(), isNull());
        @SuppressWarnings("unchecked")
        Map<String, Object> d = (Map<String, Object>) details.getValue();
        assertEquals("2026-11-30T09:15:00Z", d.get("occurred_at"));
        assertEquals("admin@she.et", d.get("recorded_by"));
    }

    @Test
    @DisplayName("PLATFORM_ADMIN cannot write history → 403, nothing recorded")
    void platformAdminForbidden() throws Exception {
        givenTokenRole("PLATFORM_ADMIN");

        mockMvc.perform(post("/api/admin/audit-log/memo")
                        .header("Authorization", "Bearer tok-PLATFORM_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"text\":\"attempted memo\"}"))
                .andExpect(status().isForbidden())
                .andExpect(jsonPath("$.error.code").value("RBAC_SUPER_ADMIN_REQUIRED"));

        verify(auditService, never()).record(any(), any(), any(), any(), any(), any(), any(), any(), any(), any());
    }

    @Test
    @DisplayName("No token → 401 (the admin gate applies, not just the in-controller check)")
    void anonymousUnauthorized() throws Exception {
        mockMvc.perform(post("/api/admin/audit-log/memo")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"text\":\"attempted memo\"}"))
                .andExpect(status().isUnauthorized());
    }

    @Test
    @DisplayName("Blank text → 400 VALIDATION_FAILED (a memo with no payload is noise in the chain)")
    void blankTextRejected() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        mockMvc.perform(post("/api/admin/audit-log/memo")
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"text\":\"   \"}"))
                .andExpect(status().isBadRequest());
    }

    @Test
    @DisplayName("Unparseable occurred_at → 422 (timestamps in the chain must be real instants)")
    void badTimestampRejected() throws Exception {
        givenTokenRole("SUPER_ADMIN");

        mockMvc.perform(post("/api/admin/audit-log/memo")
                        .header("Authorization", "Bearer tok-SUPER_ADMIN")
                        .contentType(MediaType.APPLICATION_JSON)
                        .content("{\"text\":\"memo\",\"occurred_at\":\"yesterday-ish\"}"))
                .andExpect(status().isUnprocessableEntity())
                .andExpect(jsonPath("$.error.code").value("VALIDATION_FAILED"));
    }

    // ── fixtures ────────────────────────────────────────────────────────────

    private void givenTokenRole(String platformRole) {
        Map<String, Object> claims = new HashMap<>();
        claims.put("sub", ADMIN_ID.toString());
        claims.put("email", "admin@she.et");
        claims.put("platform_role", platformRole);
        claims.put("tenant_id", TENANT_ID.toString());
        claims.put("tenant_role", "TENANT_ADMIN");
        claims.put("jti", "jti-test");
        claims.put("type", "access");
        claims.put("token_version", 0L);
        when(jwtService.decode("tok-" + platformRole)).thenReturn(claims);
    }
}
