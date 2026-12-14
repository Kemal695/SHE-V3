package et.she.v3.tenant;

import et.she.v3.entity.FeatureFlag;
import et.she.v3.errors.SheException;
import et.she.v3.repository.FeatureFlagRepository;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Feature flag read/write service (V3-ADMIN-PLATFORM §4.7).
 *
 * <p>QUA-12 — the admin console's flag endpoints used to hit
 * {@code FeatureFlagRepository} straight from the controller. The repository
 * access and the upsert semantics (create-on-first-toggle, 0-100 rollout
 * validation) live here now; the controller only shapes responses.</p>
 */
@Service
public class FeatureFlagService {

    private final FeatureFlagRepository featureFlagRepository;

    public FeatureFlagService(FeatureFlagRepository featureFlagRepository) {
        this.featureFlagRepository = featureFlagRepository;
    }

    /** All flags for a tenant, ordered by flag_key (repository query order). */
    public List<FeatureFlag> listForTenant(UUID tenantId) {
        return featureFlagRepository.findAllByTenantId(tenantId);
    }

    /**
     * Evaluate a flag for one tenant (and optionally one user) — the read side
     * the console has been writing to all along. V3.4 review M6: before this the
     * rows were write-only; nothing anywhere consumed {@code enabled} or
     * {@code rollout_percent}.
     *
     * <p>Rollout is a deterministic bucket of the user id, so a partially
     * rolled-out flag never flips the same user back and forth between calls.
     * Without a user id, a partial rollout counts as off (fail closed).
     */
    @Transactional(readOnly = true)
    public boolean isEnabled(UUID tenantId, String flagKey, UUID userId) {
        return featureFlagRepository.findByTenantAndKey(tenantId, flagKey)
                .map(f -> f.isEnabled() && inRollout(f.getRolloutPercent(), userId))
                .orElse(false);
    }

    private static boolean inRollout(Short rolloutPercent, UUID userId) {
        int pct = rolloutPercent == null ? 100 : rolloutPercent;
        if (pct >= 100) return true;
        if (pct <= 0) return false;
        if (userId == null) return false;
        return Math.floorMod(userId.hashCode(), 100) < pct;
    }

    /**
     * Toggle/update a flag, creating it on first use. Only the fields present
     * in the request are applied (PATCH semantics).
     */
    public FeatureFlag updateFlag(UUID tenantId, String flagKey, Boolean enabled,
                                  Short rolloutPercent, Map<String, Object> config,
                                  UUID updatedByUserId) {
        FeatureFlag flag = featureFlagRepository.findByTenantAndKey(tenantId, flagKey)
                .orElseGet(() -> {
                    FeatureFlag f = new FeatureFlag();
                    f.setTenantId(tenantId);
                    f.setFlagKey(flagKey);
                    return f;
                });

        if (enabled != null) flag.setEnabled(enabled);
        if (rolloutPercent != null) {
            if (rolloutPercent < 0 || rolloutPercent > 100) {
                throw new SheException("VALIDATION_FAILED", "rollout_percent must be 0-100", 422);
            }
            flag.setRolloutPercent(rolloutPercent);
        }
        if (config != null) flag.setConfig(config);
        flag.setUpdatedByUserId(updatedByUserId);

        return featureFlagRepository.save(flag);
    }
}
