package et.she.v3.controller;

import et.she.v3.audit.AuditService;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.repository.AuditLogRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.security.TokenBlacklistService;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.time.Instant;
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
 * Every privileged mutation in this controller writes a hash-chained
 * audit_log row (P1-19): role changes, disable/enable, anonymization and
 * MFA resets. Until this wave NONE of them did — the audit table existed,
 * the nightly verifier existed, and every admin action on users was
 * invisible to the chain.
 */
@RestController
@RequestMapping("/api/admin/users")
public class AdminUserController {

    private final UserRepository userRepository;
    private final AuditLogRepository auditLogRepository;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final AuditService auditService;
    private final TokenBlacklistService tokenBlacklist;

    public AdminUserController(UserRepository userRepository,
                                 AuditLogRepository auditLogRepository,
                                 TenantContextInterceptor tenantContextInterceptor,
                                 AuditService auditService,
                                 TokenBlacklistService tokenBlacklist) {
        this.userRepository = userRepository;
        this.auditLogRepository = auditLogRepository;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.auditService = auditService;
        this.tokenBlacklist = tokenBlacklist;
    }

    @GetMapping
    public ResponseEntity<Map<String, Object>> list(
            @RequestParam(defaultValue = "0") int page,
            @RequestParam(defaultValue = "20") int size) {
        AuthenticatedUser admin = currentUser();
        if (size > 100) size = 100;
        // RLS is already set by TenantContextAspect — JPA query auto-filters by tenant.
        // Disabled users (deleted_at set) stay in the list so the console can re-enable them.
        Page<User> result = userRepository.findAll(PageRequest.of(page, size));
        var data = result.getContent().stream()
                .map(this::toResponse)
                .toList();
        return ResponseEntity.ok(Map.of("data", data, "meta", Map.of(
                "total", result.getTotalElements(),
                "page", page,
                "size", size
        )));
    }

    @GetMapping("/{id}")
    public ResponseEntity<Map<String, Object>> getById(@PathVariable UUID id) {
        User user = userRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));
        return ResponseEntity.ok(Map.of("data", toResponse(user)));
    }

    public record UpdateRoleRequest(String platform_role, String tenant_role, String reason) {}

    /**
     * PATCH /api/admin/users/{id}/role
     *
     * platform_role and tenant_role are both OPTIONAL (PATCH semantics): send
     * only what changes. Two guards and an audit row are new in this wave:
     *
     *  1. Only SUPER_ADMIN may change platform_role. Before this guard any
     *     PLATFORM_ADMIN could set SUPER_ADMIN on any account, including
     *     their own — an unaudited self-escalation path behind the P0-6
     *     role gate.
     *  2. The last active SUPER_ADMIN can never be demoted (409), because
     *     that locks the platform out of its own admin surface.
     *  3. Every actual change writes a hash-chained audit_log row with
     *     from/to and an optional caller-supplied reason.
     *
     * A no-op request (re-sending the current role) succeeds and is NOT
     * audited — nothing changed.
     */
    @PatchMapping("/{id}/role")
    public ResponseEntity<Map<String, Object>> updateRole(@PathVariable UUID id,
                                                           @RequestBody UpdateRoleRequest req) {
        AuthenticatedUser admin = currentUser();
        User user = userRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));

        String newPlatformRole = blankToNull(req.platform_role());
        String newTenantRole = blankToNull(req.tenant_role());
        if (newPlatformRole == null && newTenantRole == null) {
            throw new SheException("VALIDATION_FAILED",
                    "Provide platform_role and/or tenant_role — nothing to change", 422);
        }

        if (newPlatformRole != null && !admin.isSuperAdmin()) {
            throw new SheException("RBAC_SUPER_ADMIN_REQUIRED",
                    "Only SUPER_ADMIN can change platform_role", 403);
        }

        String oldPlatformRole = user.getPlatformRole();
        String oldTenantRole = user.getTenantRole();

        if (newPlatformRole != null) {
            if (!newPlatformRole.matches("^(USER|PLATFORM_ADMIN|SUPER_ADMIN)$")) {
                throw new SheException("VALIDATION_FAILED",
                        "platform_role must be USER|PLATFORM_ADMIN|SUPER_ADMIN", 422);
            }
            if (!newPlatformRole.equals(oldPlatformRole)) {
                // Lockout guard, evaluated BEFORE the change: user still holds
                // SUPER_ADMIN at this point, so the shared check applies.
                requireNotLastSuperAdmin(user, "demote");
            }
            user.setPlatformRole(newPlatformRole);
        }
        if (newTenantRole != null) {
            if (!newTenantRole.matches("^(TENANT_ADMIN|TENANT_INSTALLER|TENANT_VIEWER)$")) {
                throw new SheException("VALIDATION_FAILED",
                        "tenant_role must be TENANT_ADMIN|TENANT_INSTALLER|TENANT_VIEWER", 422);
            }
            user.setTenantRole(newTenantRole);
        }
        // SEC-03 fix — role changes revoke the target's outstanding sessions:
        // tokens issued under the OLD roles stop authenticating immediately
        // (a demoted admin otherwise kept admin authority until token expiry).
        boolean roleChanged = (newPlatformRole != null && !newPlatformRole.equals(oldPlatformRole))
                || (newTenantRole != null && !newTenantRole.equals(oldTenantRole));
        if (roleChanged) {
            user.setTokenVersion(user.getTokenVersion() + 1L);
        }
        userRepository.save(user);
        if (roleChanged) {
            tokenBlacklist.publishTokenVersion(user.getId().toString(), user.getTokenVersion());
        }

        // One hash-chained audit row per changed role dimension.
        if (newPlatformRole != null && !newPlatformRole.equals(oldPlatformRole)) {
            auditService.record(user.getTenantId(), actorType(admin), admin.userId(),
                    "admin.user.platform_role_changed", "user", user.getId(),
                    roleDetails(user, "platform_role", oldPlatformRole, newPlatformRole, req.reason()),
                    null, null, null);
        }
        if (newTenantRole != null && !newTenantRole.equals(oldTenantRole)) {
            auditService.record(user.getTenantId(), actorType(admin), admin.userId(),
                    "admin.user.tenant_role_changed", "user", user.getId(),
                    roleDetails(user, "tenant_role", oldTenantRole, newTenantRole, req.reason()),
                    null, null, null);
        }
        return ResponseEntity.ok(Map.of("data", toResponse(user)));
    }

    @PostMapping("/{id}/disable")
    public ResponseEntity<Map<String, Object>> disable(@PathVariable UUID id,
                                                        @RequestBody(required = false) Map<String, String> body) {
        AuthenticatedUser admin = currentUser();
        User user = userRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));
        // Soft-deleting the last active SUPER_ADMIN is just a demotion by
        // another name — the same lockout, so the same guard.
        requireNotLastSuperAdmin(user, "disable");
        user.setDeletedAt(Instant.now());
        // SEC-03 fix — disable revokes outstanding sessions, not just future logins.
        user.setTokenVersion(user.getTokenVersion() + 1L);
        userRepository.save(user);
        tokenBlacklist.publishTokenVersion(user.getId().toString(), user.getTokenVersion());
        auditService.record(user.getTenantId(), actorType(admin), admin.userId(),
                "admin.user.disabled", "user", user.getId(),
                actionDetails(user, body == null ? null : body.get("reason")), null, null, null);
        return ResponseEntity.ok(Map.of("data", Map.of("id", id, "status", "disabled")));
    }

    @PostMapping("/{id}/enable")
    public ResponseEntity<Map<String, Object>> enable(@PathVariable UUID id) {
        AuthenticatedUser admin = currentUser();
        User user = userRepository.findById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));
        user.setDeletedAt(null);
        userRepository.save(user);
        auditService.record(user.getTenantId(), actorType(admin), admin.userId(),
                "admin.user.enabled", "user", user.getId(),
                actionDetails(user, null), null, null, null);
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
        if (id.equals(admin.userId())) {
            throw new SheException("VALIDATION_FAILED", "Cannot delete your own account", 422);
        }
        User user = userRepository.findById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));
        requireNotLastSuperAdmin(user, "anonymize");

        // Captured BEFORE the wipe: the audit row has to be able to say who
        // was anonymized after the email itself is gone.
        String emailBefore = user.getEmail();

        user.setEmail("deleted-" + user.getId() + "@anonymized.invalid");
        // password_hash is NOT NULL — set an unusable value so login can never succeed
        user.setPasswordHash(UUID.randomUUID().toString());
        user.setFullName(null);
        user.setPhoneNumber(null);
        user.setTotpSecretEncrypted(null);
        user.setTotpRecoveryCodes(null);
        user.setMfaEnabled(false);
        user.setOauthSubject(null);
        user.setOauthProvider(null);
        user.setPlatformRole("USER");
        user.setTenantRole(null);
        user.setDeletedAt(Instant.now());
        // SEC-03 fix — anonymization revokes every outstanding session too.
        user.setTokenVersion(user.getTokenVersion() + 1L);
        userRepository.save(user);
        tokenBlacklist.publishTokenVersion(user.getId().toString(), user.getTokenVersion());

        auditLogRepository.clearActorUserId(id);

        Map<String, Object> details = new java.util.LinkedHashMap<>();
        details.put("email_before", emailBefore == null ? "" : emailBefore);
        details.put("note", "anonymized: personal data wiped, row kept for audit history");
        auditService.record(user.getTenantId(), actorType(admin), admin.userId(),
                "admin.user.anonymized", "user", user.getId(), details, null, null, null);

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
        if (!admin.isSuperAdmin()) {
            throw new SheException("RBAC_SUPER_ADMIN_REQUIRED",
                    "Only SUPER_ADMIN can reset MFA", 403);
        }
        User user = userRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));
        user.setMfaEnabled(false);
        user.setTotpSecretEncrypted(null);
        user.setTotpRecoveryCodes(null);
        user.setMfaFailedAttempts(0);
        user.setMfaLockedUntil(null);
        userRepository.save(user);
        auditService.record(user.getTenantId(), actorType(admin), admin.userId(),
                "admin.user.mfa_reset", "user", user.getId(),
                actionDetails(user, "MFA reset — user must re-enroll on next login"), null, null, null);
        return ResponseEntity.ok(Map.of("data", Map.of(
                "id", id,
                "mfa_enabled", false,
                "message", "MFA reset — user must re-enroll on next login"
        )));
    }

    /**
     * Lockout guard shared by platform-role demotion, disable and anonymize:
     * removing the last active SUPER_ADMIN — by demotion, soft delete or
     * wipe — locks the platform out of its own admin surface. The
     * count-then-act window is not serialised (two concurrent demotions of
     * the last two supers can both pass); the guard exists to stop the
     * single-operator mistake, which is the realistic way a platform loses
     * its admins.
     */
    private void requireNotLastSuperAdmin(User user, String action) {
        if ("SUPER_ADMIN".equals(user.getPlatformRole())
                && userRepository.countByPlatformRoleAndDeletedAtIsNull("SUPER_ADMIN") <= 1) {
            throw new SheException("RBAC_LAST_SUPER_ADMIN",
                    "Cannot " + action + " the last active SUPER_ADMIN — promote another admin first", 409);
        }
    }

    /** actor_type for audit rows: the acting admin's true platform role. */
    private static String actorType(AuthenticatedUser admin) {
        return admin.platformRole() == null ? "USER" : admin.platformRole();
    }

    private static String blankToNull(String v) {
        return (v == null || v.isBlank()) ? null : v;
    }

    /** details map for a role-change audit row: who, from what, to what, why. */
    private static Map<String, Object> roleDetails(User user, String dimension,
                                                    String from, String to, String reason) {
        Map<String, Object> details = new java.util.LinkedHashMap<>();
        details.put("target_email", user.getEmail() == null ? "" : user.getEmail());
        details.put(dimension + "_from", from == null ? "" : from);
        details.put(dimension + "_to", to == null ? "" : to);
        if (reason != null && !reason.isBlank()) {
            details.put("reason", reason);
        }
        return details;
    }

    /** details map for a user-lifecycle audit row (disable/enable/anonymize/mfa reset). */
    private static Map<String, Object> actionDetails(User user, String note) {
        Map<String, Object> details = new java.util.LinkedHashMap<>();
        details.put("target_email", user.getEmail() == null ? "" : user.getEmail());
        if (note != null && !note.isBlank()) {
            details.put("note", note);
        }
        return details;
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
