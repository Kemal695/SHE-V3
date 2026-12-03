package et.she.v3.dto;

import java.util.Map;
import java.util.UUID;

/**
 * DTOs for the admin feature-flag console endpoints
 * (V3-ADMIN-PLATFORM §4.7). QUA-13 — these replace the hand-assembled
 * Map.of(...) response shapes; wire format unchanged.
 */
public class AdminFeatureFlagDtos {

    /** GET /api/admin/feature-flags — one entry per flag. */
    public record FlagOut(
            UUID id,
            String flag_key,
            boolean enabled,
            Short rollout_percent,
            Map<String, Object> config,
            String updated_at
    ) {}

    /** PUT /api/admin/feature-flags/{flagKey} — the update acknowledgement. */
    public record FlagUpdateOut(
            String flag_key,
            boolean enabled,
            Short rollout_percent,
            String updated_at
    ) {}
}
