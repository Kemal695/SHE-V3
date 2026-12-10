package et.she.v3.repository;

import et.she.v3.entity.User;
import org.springframework.data.domain.Pageable;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

/**
 * User repository — Phase 0's CRUD endpoint target.
 *
 * Custom queries respect RLS via the `app.tenant_id` GUC set by TenantContextFilter (P0-5).
 */
public interface UserRepository extends JpaRepository<User, UUID> {

    /**
     * Find a non-deleted user by email within the current tenant (RLS-enforced).
     * Used by /api/v3/auth/login.
     */
    @Query("""
        SELECT u FROM User u
        WHERE u.email = :email
          AND u.tenantId = :tenantId
          AND u.deletedAt IS NULL
        """)
    Optional<User> findActiveByEmail(@Param("tenantId") UUID tenantId, @Param("email") String email);

    /**
     * Check if email is taken (for /auth/register validation).
     */
    boolean existsByTenantIdAndEmailAndDeletedAtIsNull(UUID tenantId, String email);

    /**
     * Count non-deleted users holding a platform role. Used by the
     * last-SUPER_ADMIN lockout guard in AdminUserController: demoting or
     * disabling the final active SUPER_ADMIN would lock the platform out of
     * its own admin surface.
     */
    long countByPlatformRoleAndDeletedAtIsNull(String platformRole);

    /**
     * Find a non-deleted user by ID (RLS-enforced via the policy).
     */
    @Query("""
        SELECT u FROM User u
        WHERE u.id = :id
          AND u.deletedAt IS NULL
        """)
    Optional<User> findActiveById(@Param("id") UUID id);

    /**
     * Find a user by email within a tenant, INCLUDING soft-deleted/anonymized
     * rows. Used by the SUPER_ADMIN bootstrapper (Wave 4b) so that a disabled
     * target account produces a precise startup error instead of a
     * UNIQUE(tenant_id, email) violation when registration is attempted.
     */
    @Query("""
        SELECT u FROM User u
        WHERE u.email = :email
          AND u.tenantId = :tenantId
        """)
    Optional<User> findByTenantIdAndEmail(@Param("tenantId") UUID tenantId,
                                          @Param("email") String email);

    /**
     * Find a non-deleted user already linked to a given OAuth provider identity.
     * Used by /auth/oauth/{provider} so a returning social user is matched by
     * subject (stable) rather than email (Apple only sends it once).
     */
    @Query("""
        SELECT u FROM User u
        WHERE u.tenantId = :tenantId
          AND u.oauthProvider = :provider
          AND u.oauthSubject = :subject
          AND u.deletedAt IS NULL
        """)
    Optional<User> findActiveByOauth(@Param("tenantId") UUID tenantId,
                                     @Param("provider") String provider,
                                     @Param("subject") String subject);

    /**
     * Admin console customer search (2026-12-10). Matches email, full name or
     * phone, case-insensitively, within the caller's tenant (RLS filters the
     * rows exactly as {@link #findAll} does). Used by the entitlements screen to
     * find the customer an override is for — the old picker listed the first
     * 100 users and had no way to reach anyone beyond them.
     */
    @Query("""
        SELECT u FROM User u
        WHERE u.deletedAt IS NULL
          AND (lower(u.email) LIKE lower(concat('%', :q, '%'))
            OR lower(coalesce(u.fullName, '')) LIKE lower(concat('%', :q, '%'))
            OR coalesce(u.phoneNumber, '') LIKE concat('%', :q, '%'))
        ORDER BY u.email ASC
        """)
    List<User> searchActive(@Param("q") String q, Pageable pageable);
}
