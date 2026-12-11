package et.she.v3.controller;

import et.she.v3.entity.User;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.service.UserService;
import org.springframework.data.domain.Page;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.util.Map;
import java.util.UUID;

/**
 * Admin user management endpoints.
 * V3-ADMIN-PLATFORM §4.2.
 *
 *   GET    /api/admin/users                  — list (paginated, RLS-scoped)
 *   GET    /api/admin/users/{id}             — detail
 *   PATCH  /api/admin/users/{id}/role        — change role (platform_role: SUPER_ADMIN only)
 *   POST   /api/admin/users/{id}/disable      — disable (set deleted_at)
 *   POST   /api/admin/users/{id}/enable       — re-enable
 *   DELETE /api/admin/users/{id}              — anonymize + wipe (row kept for audit)
 *
 * Auth: TENANT_ADMIN+ for own tenant, SUPER_ADMIN for any tenant.
 *
 * Every privileged mutation writes a hash-chained audit_log row (P1-19):
 * role changes, disable/enable, anonymization and MFA resets. Until this wave
 * NONE of them did — the audit table existed, the nightly verifier existed,
 * and every admin action on users was invisible to the chain.
 *
 * QUA-12 — the mutations themselves live in UserServiceImpl now; this
 * controller only parses requests, delegates and shapes responses.
 */
@RestController
@RequestMapping("/api/admin/users")
public class AdminUserController {

    private final UserService userService;

    public AdminUserController(UserService userService) {
        this.userService = userService;
    }

    @GetMapping
    public ResponseEntity<Map<String, Object>> list(
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {
        if (size > 100) size = 100;
        Page<User> result = userService.listUsersForAdmin(page, size);
        var data = result.getContent().stream()
                .map(this::toResponse)
                .toList();
        return ResponseEntity.ok(Map.of("data", data, "meta", Map.of(
                "total", result.getTotalElements(),
                "page", page,
                "size", size
        )));
    }

    /**
     * GET /api/admin/users/search?q=name|email|phone
     *
     * Customer search for the entitlements screen. The list endpoint is paged
     * and the console loaded only the first 100 rows, so a support agent could
     * not reach a customer beyond them without a UUID. This matches email,
     * full name and phone, and is RLS-scoped to the caller's tenant.
     */
    @GetMapping("/search")
    public ResponseEntity<Map<String, Object>> search(
            @RequestParam(name = "q", defaultValue = "") String q,
            @RequestParam(defaultValue = "20") int limit) {
        var data = userService.searchUsersForAdmin(q, limit).stream()
                .map(this::toResponse)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @GetMapping("/{id}")
    public ResponseEntity<Map<String, Object>> getById(@PathVariable UUID id) {
        User user = userService.getActiveUser(id);
        return ResponseEntity.ok(Map.of("data", toResponse(user)));
    }

    public record UpdateRoleRequest(String platform_role, String tenant_role, String reason) {}

    /**
     * PATCH /api/admin/users/{id}/role
     *
     * platform_role and tenant_role are both OPTIONAL (PATCH semantics): send
     * only what changes. Guards and audit rows are enforced in
     * UserService.updateUserRoles — see its javadoc for the escalation and
     * lockout rules (Wave 3b).
     */
    @PatchMapping("/{id}/role")
    public ResponseEntity<Map<String, Object>> updateRole(@PathVariable UUID id,
                                                           @RequestBody UpdateRoleRequest req) {
        AuthenticatedUser admin = currentUser();
        User user = userService.updateUserRoles(id, req.platform_role(), req.tenant_role(),
                req.reason(), admin);
        return ResponseEntity.ok(Map.of("data", toResponse(user)));
    }

    @PostMapping("/{id}/disable")
    public ResponseEntity<Map<String, Object>> disable(@PathVariable UUID id,
                                                        @RequestBody(required = false) Map<String, String> body) {
        AuthenticatedUser admin = currentUser();
        userService.disableUser(id, body == null ? null : body.get("reason"), admin);
        return ResponseEntity.ok(Map.of("data", Map.of("id", id, "status", "disabled")));
    }

    @PostMapping("/{id}/enable")
    public ResponseEntity<Map<String, Object>> enable(@PathVariable UUID id) {
        AuthenticatedUser admin = currentUser();
        userService.enableUser(id, admin);
        return ResponseEntity.ok(Map.of("data", Map.of("id", id, "status", "enabled")));
    }

    /**
     * DELETE /api/admin/users/{id}
     * V3-ADMIN-PLATFORM §4.2 / V3-PRIVACY-COMPLIANCE §2 — anonymize, not
     * hard-delete: a hard delete is impossible anyway (homes.owner_user_id
     * and other FKs reference the row) and would destroy audit history.
     *
     * Wipes personal data + credentials + privileges, keeps the row so audit
     * log entries survive with actor_user_id = NULL.
     */
    @DeleteMapping("/{id}")
    public ResponseEntity<Map<String, Object>> delete(@PathVariable UUID id) {
        AuthenticatedUser admin = currentUser();
        userService.anonymizeUser(id, admin);
        return ResponseEntity.ok(Map.of("data", Map.of("id", id, "status", "anonymized")));
    }

    /**
     * POST /api/admin/users/{id}/reset-mfa
     * V3-ADMIN-PLATFORM §4.2 — SUPER_ADMIN only.
     * Clears MFA secret + recovery codes so user can re-enroll.
     */
    @PostMapping("/{id}/reset-mfa")
    public ResponseEntity<Map<String, Object>> resetMfa(@PathVariable UUID id) {
        AuthenticatedUser admin = currentUser();
        userService.resetMfa(id, admin);
        return ResponseEntity.ok(Map.of("data", Map.of(
                "id", id,
                "mfa_enabled", false,
                "message", "MFA reset — user must re-enroll on next login"
        )));
    }

    private Map<String, Object> toResponse(User u) {
        // HashMap, not Map.of — deleted_at/full_name etc. can be null and Map.of rejects null values
        Map<String, Object> data = new java.util.HashMap<>();
        data.put("id", u.getId());
        data.put("email", u.getEmail());
        data.put("platform_role", u.getPlatformRole());
        data.put("tenant_role", u.getTenantRole() != null ? u.getTenantRole() : "");
        data.put("full_name", u.getFullName() != null ? u.getFullName() : "");
        data.put("phone_number", u.getPhoneNumber() != null ? u.getPhoneNumber() : "");
        data.put("mfa_enabled", u.isMfaEnabled());
        data.put("created_at", u.getCreatedAt() != null ? u.getCreatedAt().toString() : "");
        data.put("last_login_at", u.getLastLoginAt() != null ? u.getLastLoginAt().toString() : "");
        data.put("deleted_at", u.getDeletedAt() != null ? u.getDeletedAt().toString() : null);
        return data;
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }
}
