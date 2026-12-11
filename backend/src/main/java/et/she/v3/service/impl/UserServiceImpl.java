package et.she.v3.service.impl;

import et.she.v3.audit.AuditService;
import et.she.v3.dto.PagedResponse;
import et.she.v3.dto.UserDtos;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.repository.AuditLogRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.security.TokenBlacklistService;
import et.she.v3.service.UserService;
import org.springframework.data.domain.Page;
import org.springframework.data.domain.PageRequest;
import org.springframework.data.domain.Sort;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.Base64;
import java.util.List;
import java.util.Map;
import java.util.UUID;

@Service
@Transactional
public class UserServiceImpl implements UserService {

    private final UserRepository userRepository;
    private final PasswordEncoder passwordEncoder;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final AuditService auditService;
    private final TokenBlacklistService tokenBlacklist;
    private final AuditLogRepository auditLogRepository;

    public UserServiceImpl(UserRepository userRepository,
                           PasswordEncoder passwordEncoder,
                           TenantContextInterceptor tenantContextInterceptor,
                           AuditService auditService,
                           TokenBlacklistService tokenBlacklist,
                           AuditLogRepository auditLogRepository) {
        this.userRepository = userRepository;
        this.passwordEncoder = passwordEncoder;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.auditService = auditService;
        this.tokenBlacklist = tokenBlacklist;
        this.auditLogRepository = auditLogRepository;
    }

    @Override
    public UserDtos.UserResponse create(UserDtos.CreateUserRequest req) {
        AuthenticatedUser currentUser = currentUser();
        UUID tenantId = currentUser.tenantId();

        // Authorization: only TENANT_ADMIN+ or PLATFORM_ADMIN+ can create users
        requireAdminRole(currentUser);

        if (userRepository.existsByTenantIdAndEmailAndDeletedAtIsNull(tenantId, req.email())) {
            throw new SheException("CONFLICT_EMAIL_TAKEN",
                    "Email already in use within this tenant", 409);
        }

        User user = new User();
        user.setTenantId(tenantId);
        user.setEmail(req.email());
        user.setPasswordHash(passwordEncoder.encode(req.password()));
        user.setPlatformRole(req.platform_role() != null ? req.platform_role() : "USER");
        user.setTenantRole(req.tenant_role() != null && !req.tenant_role().isBlank() ? req.tenant_role() : null);
        user.setPhoneNumber(req.phone_number());
        user.setFullName(req.full_name());
        user.setPreferredLanguage(req.language() != null ? req.language() : "en");

        User saved = userRepository.save(user);
        return toResponse(saved);
    }

    @Override
    @Transactional(readOnly = true)
    public UserDtos.UserResponse getById(UUID id) {
        return userRepository.findActiveById(id)
                .map(this::toResponse)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "User " + id + " does not exist", 404));
    }

    @Override
    @Transactional(readOnly = true)
    public PagedResponse<UserDtos.UserResponse> list(int page, int size) {
        AuthenticatedUser currentUser = currentUser();
        requireAdminRole(currentUser);

        if (size > 100) size = 100;
        if (page < 0) page = 0;

        PageRequest pageable = PageRequest.of(page, size, Sort.by(Sort.Direction.DESC, "createdAt"));
        Page<User> result = userRepository.findAll(pageable);

        List<UserDtos.UserResponse> data = result.getContent().stream()
                .filter(u -> u.getDeletedAt() == null)
                .map(this::toResponse)
                .toList();

        String nextCursor = result.hasNext()
                ? Base64.getUrlEncoder().encodeToString(String.valueOf(page + 1).getBytes())
                : null;
        return PagedResponse.of(data, nextCursor, result.hasNext(), (int) result.getTotalElements());
    }

    @Override
    public UserDtos.UserResponse update(UUID id, UserDtos.UpdateUserRequest req) {
        AuthenticatedUser currentUser = currentUser();
        requireAdminRole(currentUser);

        User user = userRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "User " + id + " does not exist", 404));

        if (req.email() != null && !req.email().isBlank()) {
            user.setEmail(req.email());
        }
        if (req.phone_number() != null) user.setPhoneNumber(req.phone_number());
        if (req.full_name() != null)    user.setFullName(req.full_name());
        if (req.language() != null)     user.setPreferredLanguage(req.language());
        if (req.platform_role() != null && !req.platform_role().isBlank()) {
            user.setPlatformRole(req.platform_role());
        }
        if (req.tenant_role() != null && !req.tenant_role().isBlank()) {
            user.setTenantRole(req.tenant_role());
        }
        if (req.mfa_enabled() != null) {
            user.setMfaEnabled(req.mfa_enabled());
        }

        User saved = userRepository.save(user);
        return toResponse(saved);
    }

    @Override
    public void softDelete(UUID id) {
        AuthenticatedUser currentUser = currentUser();
        requireAdminRole(currentUser);

        User user = userRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "User " + id + " does not exist", 404));

        if (user.getId().equals(currentUser.userId())) {
            throw new SheException("VALIDATION_FAILED",
                    "Cannot delete your own account via this endpoint; use /auth/delete-me", 422);
        }

        user.setDeletedAt(Instant.now());
        userRepository.save(user);
    }

    @Override
    @Transactional(readOnly = true)
    public User findEntityForAuth(UUID tenantId, String email) {
        return userRepository.findActiveByEmail(tenantId, email)
                .orElseThrow(() -> new SheException("AUTH_INVALID_CREDENTIALS",
                        "Invalid email or password", 401));
    }

    // =========================================================================
    // Admin console operations (V3-ADMIN-PLATFORM §4.2) — QUA-12
    // =========================================================================

    @Override
    @Transactional(readOnly = true)
    public Page<User> listUsersForAdmin(int page, int size) {
        // RLS is already set by TenantContextAspect — JPA query auto-filters by tenant.
        // Disabled users (deleted_at set) stay in the list so the console can re-enable them.
        return userRepository.findAll(PageRequest.of(page, size));
    }

    @Override
    @Transactional(readOnly = true)
    public List<User> searchUsersForAdmin(String query, int limit) {
        String q = query == null ? "" : query.trim();
        if (limit < 1) limit = 1;
        if (limit > 50) limit = 50;
        // RLS is already set by TenantContextAspect — the query only ever sees
        // the caller's tenant, exactly like the list above.
        return userRepository.searchActive(q, PageRequest.of(0, limit));
    }

    @Override
    @Transactional(readOnly = true)
    public User getActiveUser(UUID id) {
        return userRepository.findActiveById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));
    }

    @Override
    public User updateUserRoles(UUID id, String platformRole, String tenantRole, String reason,
                               AuthenticatedUser actor) {
        User user = getActiveUser(id);

        String newPlatformRole = blankToNull(platformRole);
        String newTenantRole = blankToNull(tenantRole);
        if (newPlatformRole == null && newTenantRole == null) {
            throw new SheException("VALIDATION_FAILED",
                    "Provide platform_role and/or tenant_role — nothing to change", 422);
        }

        if (newPlatformRole != null && !actor.isSuperAdmin()) {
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
            auditService.record(user.getTenantId(), actorType(actor), actor.userId(),
                    "admin.user.platform_role_changed", "user", user.getId(),
                    roleDetails(user, "platform_role", oldPlatformRole, newPlatformRole, reason),
                    null, null, null);
        }
        if (newTenantRole != null && !newTenantRole.equals(oldTenantRole)) {
            auditService.record(user.getTenantId(), actorType(actor), actor.userId(),
                    "admin.user.tenant_role_changed", "user", user.getId(),
                    roleDetails(user, "tenant_role", oldTenantRole, newTenantRole, reason),
                    null, null, null);
        }
        return user;
    }

    @Override
    public User disableUser(UUID id, String reason, AuthenticatedUser actor) {
        User user = getActiveUser(id);
        // Soft-deleting the last active SUPER_ADMIN is just a demotion by
        // another name — the same lockout, so the same guard.
        requireNotLastSuperAdmin(user, "disable");
        user.setDeletedAt(Instant.now());
        // SEC-03 fix — disable revokes outstanding sessions, not just future logins.
        user.setTokenVersion(user.getTokenVersion() + 1L);
        userRepository.save(user);
        tokenBlacklist.publishTokenVersion(user.getId().toString(), user.getTokenVersion());
        auditService.record(user.getTenantId(), actorType(actor), actor.userId(),
                "admin.user.disabled", "user", user.getId(),
                actionDetails(user, reason), null, null, null);
        return user;
    }

    @Override
    public User enableUser(UUID id, AuthenticatedUser actor) {
        User user = userRepository.findById(id)
                .orElseThrow(() -> new SheException("USER_NOT_FOUND", "User not found", 404));
        user.setDeletedAt(null);
        userRepository.save(user);
        auditService.record(user.getTenantId(), actorType(actor), actor.userId(),
                "admin.user.enabled", "user", user.getId(),
                actionDetails(user, null), null, null, null);
        return user;
    }

    @Override
    public User anonymizeUser(UUID id, AuthenticatedUser actor) {
        if (id.equals(actor.userId())) {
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
        auditService.record(user.getTenantId(), actorType(actor), actor.userId(),
                "admin.user.anonymized", "user", user.getId(), details, null, null, null);
        return user;
    }

    @Override
    public User resetMfa(UUID id, AuthenticatedUser actor) {
        if (!actor.isSuperAdmin()) {
            throw new SheException("RBAC_SUPER_ADMIN_REQUIRED",
                    "Only SUPER_ADMIN can reset MFA", 403);
        }
        User user = getActiveUser(id);
        user.setMfaEnabled(false);
        user.setTotpSecretEncrypted(null);
        user.setTotpRecoveryCodes(null);
        user.setMfaFailedAttempts(0);
        user.setMfaLockedUntil(null);
        userRepository.save(user);
        auditService.record(user.getTenantId(), actorType(actor), actor.userId(),
                "admin.user.mfa_reset", "user", user.getId(),
                actionDetails(user, "MFA reset — user must re-enroll on next login"), null, null, null);
        return user;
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

    // =========================================================================
    // Helpers
    // =========================================================================

    private UserDtos.UserResponse toResponse(User u) {
        return new UserDtos.UserResponse(
                u.getId(),
                u.getTenantId(),
                u.getEmail(),
                u.getPlatformRole(),
                u.getTenantRole(),
                u.getPhoneNumber(),
                u.getPreferredLanguage(),
                u.getFullName(),
                u.isMfaEnabled(),
                u.getCreatedAt() != null ? u.getCreatedAt().toString() : null,
                u.getUpdatedAt() != null ? u.getUpdatedAt().toString() : null,
                u.getLastLoginAt() != null ? u.getLastLoginAt().toString() : null
        );
    }

    private AuthenticatedUser currentUser() {
        var principal = SecurityContextHolder.getContext().getAuthentication().getPrincipal();
        if (!(principal instanceof AuthenticatedUser auth)) {
            throw new SheException("AUTH_TOKEN_INVALID", "Not authenticated", 401);
        }
        return auth;
    }

    private void requireAdminRole(AuthenticatedUser user) {
        boolean isAdmin = user.isPlatformAdmin()
                || user.isSuperAdmin()
                || "TENANT_ADMIN".equals(user.tenantRole());
        if (!isAdmin) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE",
                    "TENANT_ADMIN, PLATFORM_ADMIN, or SUPER_ADMIN role required", 403);
        }
    }
}
