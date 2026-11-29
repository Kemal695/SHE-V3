package et.she.v3.entity;

import jakarta.persistence.*;
import org.hibernate.annotations.CreationTimestamp;
import org.hibernate.annotations.UpdateTimestamp;

import java.time.Instant;
import java.util.UUID;

/**
 * Subscription entity — active subscription per tenant.
 * V3-DATABASE-DESIGN §4.12. Migration V15.
 * Status: ACTIVE | CANCELLED | EXPIRED | SUSPENDED | TRIALING
 */
@Entity
@Table(name = "subscriptions")
public class Subscription {
    @Id @GeneratedValue(strategy = GenerationType.UUID)
    private UUID id;

    @Column(name = "tenant_id", nullable = false)
    private UUID tenantId;

    /**
     * The customer this subscription belongs to (V46). NULL means the row is
     * tenant-level — which is what a B2C payment produces, because
     * PaymentService only knows the tenant. The entitlement engine falls back to
     * the tenant row when a customer has none of their own.
     */
    @Column(name = "customer_user_id")
    private UUID customerUserId;

    @Column(name = "plan", nullable = false, length = 20)
    private String plan;

    @Column(name = "status", nullable = false, length = 20)
    private String status = "ACTIVE";

    @Column(name = "started_at", nullable = false)
    private Instant startedAt = Instant.now();

    @Column(name = "expires_at")
    private Instant expiresAt;

    /**
     * The state machine's period end (V46). Payments historically set only
     * {@code expires_at}; both are kept in step now so the engine does not have
     * to guess, and the reader still COALESCEs them for older rows.
     */
    @Column(name = "period_end")
    private Instant periodEnd;

    @Column(name = "cancelled_at")
    private Instant cancelledAt;

    /**
     * The plan_versions.version the customer is entitled to (V46). Payments used
     * to leave this at whatever the row already had, so a backfilled Free
     * customer who paid for Premium kept the Free entitlement set with a longer
     * expiry (P0-2, found 2026-11-30). Mapped here so the payment path can set
     * it atomically with the plan change.
     */
    @Column(name = "plan_version")
    private Integer planVersion = 1;

    /**
     * Dunning deadline while PAST_DUE (V46). Mapped so a payment that revives
     * an expired subscription can clear it — a stale grace_until on a row the
     * sweep has re-marked ACTIVE would confuse the next sweep and the engine.
     */
    @Column(name = "grace_until")
    private Instant graceUntil;

    @Column(name = "payment_id")
    private UUID paymentId;

    @CreationTimestamp @Column(name = "created_at", nullable = false, updatable = false)
    private Instant createdAt;

    @UpdateTimestamp @Column(name = "updated_at", nullable = false)
    private Instant updatedAt;

    // Getters/setters
    public UUID getId() { return id; }
    public void setId(UUID id) { this.id = id; }
    public UUID getTenantId() { return tenantId; }
    public void setTenantId(UUID tenantId) { this.tenantId = tenantId; }
    public UUID getCustomerUserId() { return customerUserId; }
    public void setCustomerUserId(UUID customerUserId) { this.customerUserId = customerUserId; }
    public Instant getPeriodEnd() { return periodEnd; }
    public void setPeriodEnd(Instant periodEnd) { this.periodEnd = periodEnd; }
    public String getPlan() { return plan; }
    public void setPlan(String plan) { this.plan = plan; }
    public String getStatus() { return status; }
    public void setStatus(String status) { this.status = status; }
    public Instant getStartedAt() { return startedAt; }
    public void setStartedAt(Instant startedAt) { this.startedAt = startedAt; }
    public Instant getExpiresAt() { return expiresAt; }
    public void setExpiresAt(Instant expiresAt) { this.expiresAt = expiresAt; }
    public Instant getCancelledAt() { return cancelledAt; }
    public void setCancelledAt(Instant cancelledAt) { this.cancelledAt = cancelledAt; }
    public Integer getPlanVersion() { return planVersion; }
    public void setPlanVersion(Integer planVersion) { this.planVersion = planVersion; }
    public Instant getGraceUntil() { return graceUntil; }
    public void setGraceUntil(Instant graceUntil) { this.graceUntil = graceUntil; }
    public UUID getPaymentId() { return paymentId; }
    public void setPaymentId(UUID paymentId) { this.paymentId = paymentId; }
    public Instant getCreatedAt() { return createdAt; }
    public void setCreatedAt(Instant createdAt) { this.createdAt = createdAt; }
    public Instant getUpdatedAt() { return updatedAt; }
    public void setUpdatedAt(Instant updatedAt) { this.updatedAt = updatedAt; }
}
