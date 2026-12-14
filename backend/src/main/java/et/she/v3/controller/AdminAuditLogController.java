package et.she.v3.controller;

import et.she.v3.audit.AuditService;
import et.she.v3.entity.AuditLog;
import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import jakarta.servlet.http.HttpServletResponse;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import jakarta.validation.constraints.Size;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.io.PrintWriter;
import java.time.Instant;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;

/**
 * Admin audit log endpoints.
 * V3-ADMIN-PLATFORM §4.5.
 *
 *   GET  /api/admin/audit-log         — paginated, filterable audit log
 *   GET  /api/admin/audit-log/export  — CSV export (max 100k rows)
 *   POST /api/admin/audit-log/memo    — record an out-of-band action (SUPER_ADMIN)
 *
 * Retention: 2 years (V3-ADMIN-PLATFORM §5.2).
 * Integrity: hash-chained — tamper-evident (P1-19).
 */
@RestController
@RequestMapping("/api/admin/audit-log")
public class AdminAuditLogController {

    private final AuditService auditService;
    private final TenantContextInterceptor tenantContextInterceptor;

    public AdminAuditLogController(AuditService auditService,
                                    TenantContextInterceptor tenantContextInterceptor) {
        this.auditService = auditService;
        this.tenantContextInterceptor = tenantContextInterceptor;
    }

    @GetMapping
    public ResponseEntity<Map<String, Object>> list(
            @RequestParam(required = false) String action,
            @RequestParam(required = false) String actor_type,
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {

        AuthenticatedUser admin = currentUser();
        if (size > 100) size = 100;

        // SUPER_ADMIN sees all tenants; TENANT_ADMIN sees only own tenant (RLS)
        UUID tenantFilter = admin.isSuperAdmin() ? null : admin.tenantId();
        Page<AuditLog> result = auditService.findFiltered(
                tenantFilter, action, actor_type, PageRequest.of(page, size));

        var data = result.getContent().stream()
                .map(this::toResponse)
                .toList();

        return ResponseEntity.ok(Map.of("data", data, "meta", Map.of(
                "total", result.getTotalElements(),
                "page", page,
                "size", size,
                "has_more", result.hasNext()
        )));
    }

    public record MemoRequest(
            @NotBlank @Size(max = 2000) String text,
            String occurred_at) {}

    /**
     * POST /api/admin/audit-log/memo — SUPER_ADMIN only.
     *
     * Records an out-of-band action into the hash chain: something that
     * happened OUTSIDE the application (direct SQL on the database, an
     * emergency manual fix) but belongs in the platform's history. This exists
     * because the alternative is what happened on 30 Nov 2026: the owner's
     * SUPER_ADMIN elevation was performed via direct SQL and left NO trace in
     * audit_log — the one privileged action with no audit row, invisible to
     * the nightly verifier.
     *
     * The action name is FIXED ("admin.audit.memo"), so a memo can never
     * masquerade as a real event like admin.user.platform_role_changed; the
     * actor is recorded automatically; the free text is the payload. Memos
     * hash into the chain like any other row and are checked by the nightly
     * verifier.
     */
    @PostMapping("/memo")
    public ResponseEntity<Map<String, Object>> memo(@Valid @RequestBody MemoRequest req) {
        AuthenticatedUser admin = currentUser();
        // SUPER_ADMIN gate lives in SecurityConfig (QUA-12) — this handler is
        // unreachable for lesser roles.

        Map<String, Object> details = new LinkedHashMap<>();
        details.put("text", req.text());
        details.put("recorded_by", admin.email());
        if (req.occurred_at() != null && !req.occurred_at().isBlank()) {
            try {
                Instant.parse(req.occurred_at());
            } catch (Exception e) {
                throw new SheException("VALIDATION_FAILED",
                        "occurred_at must be an ISO-8601 instant (e.g. 2026-11-30T09:15:00Z)", 422);
            }
            details.put("occurred_at", req.occurred_at());
        }

        auditService.record(admin.tenantId(), admin.platformRole(), admin.userId(),
                "admin.audit.memo", null, null, details, null, null, null);

        return ResponseEntity.ok(Map.of("data", Map.of("status", "recorded",
                "action", "admin.audit.memo")));
    }

    @GetMapping("/export")
    public void exportCsv(
            @RequestParam(required = false) String from,
            @RequestParam(required = false) String to,
            HttpServletResponse response) throws Exception {

        AuthenticatedUser admin = currentUser();
        UUID tenantFilter = admin.isSuperAdmin() ? null : admin.tenantId();

        Instant fromInstant = from != null ? Instant.parse(from) : Instant.now().minusSeconds(86400);
        Instant toInstant = to != null ? Instant.parse(to) : Instant.now();

        var logs = auditService.findForExport(tenantFilter, fromInstant, toInstant);

        response.setContentType("text/csv");
        response.setHeader("Content-Disposition",
                "attachment; filename=\"audit_log_" + Instant.now().toEpochMilli() + ".csv\"");

        PrintWriter writer = response.getWriter();
        writer.println("created_at,tenant_id,actor_type,action,target_type,target_id,details,ip_address");

        for (AuditLog log : logs) {
            // V3.4 review L6 — neutralise spreadsheet formula injection: a
            // value starting with = + - @ would execute when the export is
            // opened in Excel.
            writer.printf("%s,%s,%s,%s,%s,%s,%s,%s%n",
                    csvSafe(log.getCreatedAt()),
                    csvSafe(String.valueOf(log.getTenantId())),
                    csvSafe(log.getActorType()),
                    csvSafe(log.getAction()),
                    csvSafe(log.getTargetType()),
                    csvSafe(log.getTargetId()),
                    csvSafe(log.getDetails() != null ? log.getDetails().toString().replace("\n", " ") : ""),
                    csvSafe(log.getIpAddress())
            );
        }
        writer.flush();
    }

    /** Prefix formula-leading characters so a CSV cell cannot execute in Excel. */
    private static String csvSafe(Object value) {
        if (value == null) return "";
        String s = String.valueOf(value).replace(",", ";").replace("\r", " ").replace("\n", " ");
        if (!s.isEmpty() && "=+-@\t".indexOf(s.charAt(0)) >= 0) {
            return "'" + s;
        }
        return s;
    }

    private Map<String, Object> toResponse(AuditLog a) {
        return Map.of(
                "id", a.getId(),
                "created_at", a.getCreatedAt().toString(),
                "tenant_id", a.getTenantId() != null ? a.getTenantId() : "",
                "actor_type", a.getActorType(),
                "action", a.getAction(),
                "target_type", a.getTargetType() != null ? a.getTargetType() : "",
                "target_id", a.getTargetId() != null ? a.getTargetId() : "",
                "details", a.getDetails() != null ? a.getDetails() : Map.of(),
                "ip_address", a.getIpAddress() != null ? a.getIpAddress() : ""
        );
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }
}
