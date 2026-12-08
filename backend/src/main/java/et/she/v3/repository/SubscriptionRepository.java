package et.she.v3.repository;

import et.she.v3.entity.Subscription;
import org.springframework.data.jpa.repository.JpaRepository;
import org.springframework.data.jpa.repository.Query;
import org.springframework.data.repository.query.Param;

import java.util.List;
import java.util.Optional;
import java.util.UUID;

public interface SubscriptionRepository extends JpaRepository<Subscription, UUID> {

    /**
     * The payer's own subscription. Preferred over the tenant lookup: one tenant
     * can hold several customers (a household, or test accounts), and extending
     * "whichever ACTIVE row the tenant has" would renew the wrong person.
     */
    @Query("SELECT s FROM Subscription s WHERE s.customerUserId = :customerUserId AND s.status = :status")
    Optional<Subscription> findByCustomerUserIdAndStatus(@Param("customerUserId") UUID customerUserId,
                                                         @Param("status") String status);

    /**
     * The payer's subscription row whatever state it is in (P0-3, 2026-11-30).
     *
     * <p>A renewal after the 02:15 sweep finds the row EXPIRED (or PAST_DUE /
     * CANCELED — same sweep, same wall). The ACTIVE-only lookups missed, the
     * payment path INSERTed a second row for the same customer, and the partial
     * unique index uq_subscription_customer rejected the whole transaction: the
     * customer had paid and received nothing, on every Chapa retry. This lookup
     * is how the payment path finds the row it must revive instead.
     */
    @Query("SELECT s FROM Subscription s WHERE s.customerUserId = :customerUserId")
    Optional<Subscription> findByCustomerUserId(@Param("customerUserId") UUID customerUserId);

    @Query("SELECT s FROM Subscription s WHERE s.tenantId = :tenantId AND s.status = :status")
    Optional<Subscription> findByTenantIdAndStatus(@Param("tenantId") UUID tenantId, @Param("status") String status);

    /**
     * Same lookup, but safe when the tenant holds more than one customer.
     *
     * <p>{@link #findByTenantIdAndStatus} returns a single row, so it throws
     * {@code IncorrectResultSizeDataAccessException} as soon as a tenant has two
     * ACTIVE subscriptions — which is the normal case for a household or a
     * tenant seeded with test accounts. {@code GET /api/v3/subscriptions/current}
     * answered 500 for exactly that reason (33 rows in the dev tenant). Callers
     * that only need "the tenant's most recent row" should use this and take the
     * first element.
     */
    @Query("SELECT s FROM Subscription s WHERE s.tenantId = :tenantId AND s.status = :status "
            + "ORDER BY s.updatedAt DESC")
    List<Subscription> findAllByTenantIdAndStatus(@Param("tenantId") UUID tenantId,
                                                  @Param("status") String status);

    @Query("SELECT s FROM Subscription s WHERE s.tenantId = :tenantId ORDER BY s.createdAt DESC")
    List<Subscription> findAllByTenantId(@Param("tenantId") UUID tenantId);

    @Query("SELECT s FROM Subscription s WHERE s.status = 'ACTIVE' AND s.expiresAt < :now")
    List<Subscription> findExpiredActive(@Param("now") java.time.Instant now);

    @Query("SELECT s FROM Subscription s WHERE s.status = 'ACTIVE' AND s.expiresAt < :cutoff")
    List<Subscription> findExpiringBefore(@Param("cutoff") java.time.Instant cutoff);
}
