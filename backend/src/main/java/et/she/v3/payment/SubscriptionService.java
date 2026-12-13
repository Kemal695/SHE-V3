package et.she.v3.payment;

import et.she.v3.entity.Subscription;
import et.she.v3.errors.SheException;
import et.she.v3.repository.SubscriptionRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.util.Optional;
import java.util.UUID;

/**
 * Subscription service — check status, activate, suspend, cancel.
 *
 * V3-PAYMENTS §4. Subscription status: ACTIVE | CANCELLED | EXPIRED | SUSPENDED | TRIALING.
 *
 * Suspension flow (V3-PAYMENTS §5):
 *   Payment PENDING → Day 7: SUSPENDED (users can't login, devices still work)
 *   Day 30: EXPIRED (B2C) / TERMINATED (B2B)
 */
@Service
@Transactional
public class SubscriptionService {

    private static final org.slf4j.Logger log =
            org.slf4j.LoggerFactory.getLogger(SubscriptionService.class);

    private final SubscriptionRepository subscriptionRepository;
    private final TenantContextInterceptor tenantContextInterceptor;

    public SubscriptionService(SubscriptionRepository subscriptionRepository,
                               TenantContextInterceptor tenantContextInterceptor) {
        this.subscriptionRepository = subscriptionRepository;
        this.tenantContextInterceptor = tenantContextInterceptor;
    }

    /**
     * GET /api/v3/subscriptions/current — current subscription for the authenticated user's tenant.
     */
    public CurrentSubscriptionResponse getCurrentSubscription() {
        AuthenticatedUser user = currentUser();
        if (user.tenantId() == null) {
            // B2C default — return FREE plan
            return new CurrentSubscriptionResponse(null, "B2C_FREE", "ACTIVE", null, null, true);
        }

        Optional<Subscription> sub = user.userId() == null
                ? Optional.<Subscription>empty()
                : subscriptionRepository.findByCustomerUserIdAndStatus(user.userId(), "ACTIVE");
        if (sub.isEmpty()) {
            // V3.4 review H4 — the shared B2C tenant holds one ACTIVE row per
            // customer, so a plain tenant lookup returns N rows (or another
            // customer's). Only a true tenant-level row (customer_user_id IS
            // NULL — a B2B baseline) may answer for "the tenant".
            sub = subscriptionRepository.findTenantLevelActive(user.tenantId(), "ACTIVE")
                    .stream().findFirst();
        }
        if (sub.isEmpty()) {
            // No active subscription — default to FREE
            return new CurrentSubscriptionResponse(null, "B2C_FREE", "ACTIVE", null, null, true);
        }

        Subscription s = sub.get();
        boolean isPremium = !"B2C_FREE".equals(s.getPlan());
        boolean isExpired = s.getExpiresAt() != null && s.getExpiresAt().isBefore(Instant.now());

        return new CurrentSubscriptionResponse(
                s.getId(),
                s.getPlan(),
                isExpired ? "EXPIRED" : s.getStatus(),
                s.getStartedAt(),
                s.getExpiresAt(),
                isPremium && !isExpired
        );
    }

    /**
     * POST /api/v3/subscriptions/cancel — stop the subscription at the end of the
     * paid period.
     *
     * <p>Cancelling is not a downgrade: the customer paid through
     * {@code period_end} and keeps the paid tier until then. The state machine
     * already handles the rest — CANCELED with a future period_end resolves to the
     * plan, and the 02:15 sweep flips it to EXPIRED once that date passes.
     *
     * <p>So the one thing this method MUST get right is that {@code period_end} is
     * actually set. Without it the engine reads CANCELED with a null period and
     * drops the customer to Free the moment they cancel — taking away time they
     * already paid for.
     */
    public CurrentSubscriptionResponse cancel(String reason) {
        AuthenticatedUser user = currentUser();
        if (user.tenantId() == null) {
            throw new SheException("VALIDATION_FAILED", "No subscription to cancel", 422);
        }

        Optional<Subscription> sub = (user.userId() == null
                ? Optional.<Subscription>empty()
                : subscriptionRepository.findByCustomerUserIdAndStatus(user.userId(), "ACTIVE"))
                // V3.4 review H4 — tenant fallback restricted to customer-less
                // (tenant-level) rows; see getCurrentSubscription.
                .or(() -> subscriptionRepository.findTenantLevelActive(user.tenantId(), "ACTIVE")
                        .stream().findFirst());

        Subscription s = sub.orElseThrow(() -> new SheException("NOT_FOUND",
                "There is no active subscription to cancel", 404));

        Instant periodEnd = s.getPeriodEnd() != null ? s.getPeriodEnd() : s.getExpiresAt();
        if (periodEnd == null) {
            // A subscription with no paid period (a Free row, or a legacy row with
            // no expiry) has nothing to run out. Cancelling it would be a no-op that
            // looks like it did something.
            throw new SheException("CONFLICT_STATE",
                    "This subscription has no paid period to cancel; nothing to do", 409);
        }

        s.setPeriodEnd(periodEnd);
        if (s.getExpiresAt() == null) {
            s.setExpiresAt(periodEnd);
        }
        s.setStatus("CANCELED");
        subscriptionRepository.save(s);
        log.info("Subscription cancelled: customer={} plan={} until={}",
                user.userId(), s.getPlan(), periodEnd);

        return new CurrentSubscriptionResponse(s.getId(), s.getPlan(), "CANCELED",
                s.getStartedAt(), periodEnd, false);
    }

    /**
     * Check if a tenant has an active premium subscription.
     * Used by feature gates (automations, OTA, energy — all Premium features).
     */
    public boolean isPremium(UUID tenantId) {
        if (tenantId == null) return false;
        // V3.4 review H4 — tenant-level rows only. In the shared B2C tenant the
        // old lookup found ANY customer's ACTIVE row, so one paying customer
        // switched every other customer's gates to premium. Per-customer gates
        // are the entitlement engine's job (EntitlementGuard).
        return subscriptionRepository.findTenantLevelActive(tenantId, "ACTIVE").stream().findFirst()
                .map(s -> !"B2C_FREE".equals(s.getPlan()) &&
                          (s.getExpiresAt() == null || s.getExpiresAt().isAfter(Instant.now())))
                .orElse(false);
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }

    // DTO
    public record CurrentSubscriptionResponse(
            UUID subscription_id,
            String plan,
            String status,
            Instant started_at,
            Instant expires_at,
            boolean is_premium
    ) {}
}
