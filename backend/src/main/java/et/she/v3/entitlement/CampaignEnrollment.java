package et.she.v3.entitlement;

import java.time.Instant;
import java.util.Map;
import java.util.UUID;

/**
 * One customer's enrollment in a promotion campaign.
 *
 * <p>{@code packageSnapshot} is frozen at grant time and must never be updated:
 * editing a campaign may only affect <em>future</em> enrollments, otherwise a
 * gift already handed out would silently change or vanish (defect D-06/D-29).
 */
public record CampaignEnrollment(
        UUID id,
        UUID campaignId,
        UUID customerUserId,
        Instant grantedAt,
        Instant expiresAt,
        Map<String, EntitlementValue> packageSnapshot,
        Status status
) {

    public enum Status { ACTIVE, EXPIRED, CANCELED }

    public static Builder builder() {
        return new Builder();
    }

    public static final class Builder {
        private UUID id = UUID.randomUUID();
        private UUID campaignId = UUID.randomUUID();
        private UUID customerUserId;
        private Instant grantedAt = Instant.parse("2026-11-01T00:00:00Z");
        private Instant expiresAt = Instant.parse("2026-12-01T00:00:00Z");
        private Map<String, EntitlementValue> packageSnapshot =
                Map.of("voice.secret_commands", EntitlementValue.flag(true));
        private Status status = Status.ACTIVE;

        public Builder id(UUID v) { this.id = v; return this; }
        public Builder campaignId(UUID v) { this.campaignId = v; return this; }
        public Builder customer(UUID v) { this.customerUserId = v; return this; }
        public Builder grantedAt(Instant v) { this.grantedAt = v; return this; }
        public Builder expiresAt(Instant v) { this.expiresAt = v; return this; }
        public Builder snapshot(Map<String, EntitlementValue> v) { this.packageSnapshot = v; return this; }
        public Builder status(Status v) { this.status = v; return this; }

        public CampaignEnrollment build() {
            return new CampaignEnrollment(id, campaignId, customerUserId, grantedAt, expiresAt,
                    Map.copyOf(packageSnapshot), status);
        }
    }
}
