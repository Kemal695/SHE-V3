package et.she.v3.service;

import et.she.v3.dto.PagedResponse;
import et.she.v3.dto.UserDtos;
import et.she.v3.entity.User;
import et.she.v3.security.AuthenticatedUser;
import org.springframework.data.domain.Page;

import java.util.List;
import java.util.UUID;

/**
 * User CRUD service — Phase 0's required CRUD endpoint.
 *
 * All methods are RLS-enforced via the TenantContextInterceptor setting
 * `app.tenant_id` GUC per request (P0-5).
 */
public interface UserService {

    UserDtos.UserResponse create(UserDtos.CreateUserRequest req);

    UserDtos.UserResponse getById(UUID id);

    PagedResponse<UserDtos.UserResponse> list(int page, int size);

    UserDtos.UserResponse update(UUID id, UserDtos.UpdateUserRequest req);

    void softDelete(UUID id);

    /**
     * Internal helper — returns the entity (not DTO) for use by AuthService.
     */
    User findEntityForAuth(UUID tenantId, String email);

    // =========================================================================
    // Admin console operations (V3-ADMIN-PLATFORM §4.2).
    // QUA-12 — these moved out of AdminUserController so the controller only
    // touches DTOs + services. Every privileged mutation writes a
    // hash-chained audit_log row (P1-19) and revokes the target's sessions
    // when its authority changes (SEC-03).
    // =========================================================================

    /** Paged list INCLUDING disabled users (the console can re-enable them). */
    Page<User> listUsersForAdmin(int page, int size);

    /**
     * Customer search for the console: email, full name or phone, at most
     * {@code limit} rows (the controller caps it). Blank queries return the
     * first rows in email order, so the picker still has something to show.
     */
    List<User> searchUsersForAdmin(String query, int limit);

    /** Active user or 404 (admin console wording). */
    User getActiveUser(UUID id);

    /**
     * PATCH /api/admin/users/{id}/role — platform_role and/or tenant_role,
     * PATCH semantics (blank = unchanged). Only SUPER_ADMIN may change
     * platform_role; the last active SUPER_ADMIN can never be demoted (409);
     * each actually-changed dimension writes one audit row. A no-op request
     * succeeds and is NOT audited.
     */
    User updateUserRoles(UUID id, String platformRole, String tenantRole, String reason,
                         AuthenticatedUser actor);

    /** Disable (soft delete) + revoke sessions + audit row. */
    User disableUser(UUID id, String reason, AuthenticatedUser actor);

    /** Re-enable a disabled account + audit row. */
    User enableUser(UUID id, AuthenticatedUser actor);

    /**
     * Anonymize (privacy wipe, row kept for audit history) + revoke sessions +
     * clear actor references on old audit rows + audit row.
     */
    User anonymizeUser(UUID id, AuthenticatedUser actor);

    /** SUPER_ADMIN-only MFA reset so the user can re-enroll. */
    User resetMfa(UUID id, AuthenticatedUser actor);
}
