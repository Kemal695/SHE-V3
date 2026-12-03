package et.she.v3.tenant;

import et.she.v3.entity.FeatureFlag;
import et.she.v3.errors.SheException;
import et.she.v3.repository.FeatureFlagRepository;
import org.springframework.stereotype.Service;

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
