package et.she.v3.controller;

import et.she.v3.dto.AdminFeatureFlagDtos;
import et.she.v3.entity.FeatureFlag;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.tenant.FeatureFlagService;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.util.List;
import java.util.Map;

/**
 * Admin feature flag endpoints.
 * V3-ADMIN-PLATFORM §4.7.
 *
 *   GET  /api/admin/feature-flags          — list all flags for tenant
 *   PUT  /api/admin/feature-flags/{flag}  — toggle/update a flag
 *
 * Example flags: voice_enabled, energy_anomaly_alerts, matter_commissioning_v3_1,
 *                family_plan_visible, ota_anti_rollback_enforced
 */
@RestController
@RequestMapping("/api/admin/feature-flags")
public class AdminFeatureFlagController {

    private final FeatureFlagService featureFlagService;

    public AdminFeatureFlagController(FeatureFlagService featureFlagService) {
        this.featureFlagService = featureFlagService;
    }

    @GetMapping
    public ResponseEntity<Map<String, Object>> list() {
        AuthenticatedUser admin = currentUser();
        List<FeatureFlag> flags = featureFlagService.listForTenant(admin.tenantId());
        var data = flags.stream()
                .map(this::toResponse)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    public record UpdateFlagRequest(
            Boolean enabled,
            Short rollout_percent,
            Map<String, Object> config
    ) {}

    @PutMapping("/{flagKey}")
    public ResponseEntity<Map<String, Object>> updateFlag(
            @PathVariable String flagKey,
            @RequestBody UpdateFlagRequest req) {

        AuthenticatedUser admin = currentUser();
        FeatureFlag flag = featureFlagService.updateFlag(admin.tenantId(), flagKey,
                req.enabled(), req.rollout_percent(), req.config(), admin.userId());

        return ResponseEntity.ok(Map.of("data", new AdminFeatureFlagDtos.FlagUpdateOut(
                flag.getFlagKey(),
                flag.isEnabled(),
                flag.getRolloutPercent(),
                flag.getUpdatedAt().toString()
        )));
    }

    private AdminFeatureFlagDtos.FlagOut toResponse(FeatureFlag f) {
        return new AdminFeatureFlagDtos.FlagOut(
                f.getId(),
                f.getFlagKey(),
                f.isEnabled(),
                f.getRolloutPercent(),
                f.getConfig() != null ? f.getConfig() : Map.of(),
                f.getUpdatedAt().toString()
        );
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }
}
