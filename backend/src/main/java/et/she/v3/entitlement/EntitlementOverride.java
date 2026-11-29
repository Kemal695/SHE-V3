package et.she.v3.entitlement;

import java.time.Instant;
import java.util.UUID;

/**
 * A manual exception on one entitlement key for one scope (customer or tenant).
 *
 * <p><b>One ACTIVE override per {@code (scopeType, scopeId, entitlementKey)}.</b>
 * Creating a new one supersedes the old row instead of stacking (defect D-01);
 * the database enforces this with the partial unique index {@code uq_override_active}.
 */
public record EntitlementOverride(
        UUID id,
        ScopeType scopeType,
        UUID scopeId,
        String entitlementKey,
        OverrideOperation operation,
        EntitlementValue value,
        int priority,
        Instant startsAt,
        Instant expiresAt,
        OverrideStatus status,
        String reason,
        UUID createdBy,
        UUID approvedBy,
        UUID supersededBy
) {

    public enum ScopeType { CUSTOMER, TENANT }

    public static Builder builder() {
        return new Builder();
    }

    /** Fluent construction — used by the service layer and the golden tests. */
    public static final class Builder {
        private UUID id = UUID.randomUUID();
        private ScopeType scopeType = ScopeType.CUSTOMER;
        private UUID scopeId;
        private String entitlementKey = "devices.total";
        private OverrideOperation operation = OverrideOperation.REPLACE;
        private EntitlementValue value = EntitlementValue.num(60);
        private int priority = 100;
        private Instant startsAt = Instant.parse("2026-01-01T00:00:00Z");
        private Instant expiresAt;
        private OverrideStatus status = OverrideStatus.ACTIVE;
        private String reason = "test";
        private UUID createdBy;
        private UUID approvedBy;
        private UUID supersededBy;

        public Builder id(UUID v) { this.id = v; return this; }
        public Builder scope(ScopeType t, UUID id) { this.scopeType = t; this.scopeId = id; return this; }
        public Builder key(String v) { this.entitlementKey = v; return this; }
        public Builder operation(OverrideOperation v) { this.operation = v; return this; }
        public Builder value(EntitlementValue v) { this.value = v; return this; }
        public Builder priority(int v) { this.priority = v; return this; }
        public Builder startsAt(Instant v) { this.startsAt = v; return this; }
        public Builder expiresAt(Instant v) { this.expiresAt = v; return this; }
        public Builder status(OverrideStatus v) { this.status = v; return this; }
        public Builder reason(String v) { this.reason = v; return this; }
        public Builder createdBy(UUID v) { this.createdBy = v; return this; }
        public Builder approvedBy(UUID v) { this.approvedBy = v; return this; }
        public Builder supersededBy(UUID v) { this.supersededBy = v; return this; }

        public EntitlementOverride build() {
            return new EntitlementOverride(id, scopeType, scopeId, entitlementKey, operation,
                    value, priority, startsAt, expiresAt, status, reason, createdBy, approvedBy,
                    supersededBy);
        }
    }
}
