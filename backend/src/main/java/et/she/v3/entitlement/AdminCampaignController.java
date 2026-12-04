package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Admin campaign manager — the giveaway layer of the dynamic entitlement
 * system (2026-12-05).
 *
 * <pre>
 *   GET    /api/admin/campaigns?status=ACTIVE
 *   POST   /api/admin/campaigns                       (create DRAFT or ACTIVE)
 *   POST   /api/admin/campaigns/{id}/activate
 *   POST   /api/admin/campaigns/{id}/end
 *   POST   /api/admin/campaigns/{id}/cancel           (also revokes active gifts)
 *   GET    /api/admin/campaigns/{id}/enrollments
 *   POST   /api/admin/campaigns/{id}/enrollments      {customerId}  — idempotent
 *   DELETE /api/admin/campaigns/{id}/enrollments/{customerId}
 * </pre>
 *
 * <p>RBAC mirrors the override controller (D-22): creating, transitioning and
 * enrolling require TENANT_ADMIN (or a platform admin); reading is open to any
 * authenticated tenant member so support can answer "why does this customer
 * have X?".
 */
@RestController
@RequestMapping("/api/admin/campaigns")
public class AdminCampaignController {

    public record EnrollRequest(UUID customerId) {}

    private final CampaignService campaigns;

    public AdminCampaignController(CampaignService campaigns) {
        this.campaigns = campaigns;
    }

    @GetMapping
    public ResponseEntity<Map<String, Object>> list(
            @RequestParam(required = false) String status) {
        AuthenticatedUser actor = currentUser();
        List<Map<String, Object>> data = campaigns.list(actor.tenantId(), status).stream()
                .map(AdminCampaignController::toMap)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @PostMapping
    public ResponseEntity<Map<String, Object>> create(
            @RequestBody CampaignService.CreateRequest req) {
        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);
        return ResponseEntity.ok(Map.of("data",
                toMap(campaigns.create(actor.tenantId(), actor.userId(), req))));
    }

    @PostMapping("/{id}/activate")
    public ResponseEntity<Map<String, Object>> activate(@PathVariable UUID id) {
        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);
        return ResponseEntity.ok(Map.of("data", toMap(campaigns.activate(actor.tenantId(), id))));
    }

    @PostMapping("/{id}/end")
    public ResponseEntity<Map<String, Object>> end(@PathVariable UUID id) {
        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);
        return ResponseEntity.ok(Map.of("data", toMap(campaigns.end(actor.tenantId(), id))));
    }

    @PostMapping("/{id}/cancel")
    public ResponseEntity<Map<String, Object>> cancel(@PathVariable UUID id) {
        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);
        return ResponseEntity.ok(Map.of("data", toMap(campaigns.cancel(actor.tenantId(), id))));
    }

    @GetMapping("/{id}/enrollments")
    public ResponseEntity<Map<String, Object>> enrollments(@PathVariable UUID id) {
        AuthenticatedUser actor = currentUser();
        List<Map<String, Object>> data = campaigns.listEnrollments(actor.tenantId(), id).stream()
                .map(AdminCampaignController::enrollmentToMap)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @PostMapping("/{id}/enrollments")
    public ResponseEntity<Map<String, Object>> enroll(
            @PathVariable UUID id,
            @RequestBody EnrollRequest req) {
        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);
        if (req == null || req.customerId() == null) {
            throw new SheException("VALIDATION_FAILED", "customerId is required", 422);
        }
        return ResponseEntity.ok(Map.of("data",
                enrollmentToMap(campaigns.enroll(actor.tenantId(), id, req.customerId()))));
    }

    @DeleteMapping("/{id}/enrollments/{customerId}")
    public ResponseEntity<Map<String, Object>> cancelEnrollment(
            @PathVariable UUID id,
            @PathVariable UUID customerId) {
        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);
        return ResponseEntity.ok(Map.of("data",
                enrollmentToMap(campaigns.cancelEnrollment(actor.tenantId(), id, customerId))));
    }

    // ── helpers ───────────────────────────────────────────────────────────────

    private void requireTenantAdmin(AuthenticatedUser user) {
        if (user.isBypassCapable()) {
            return;
        }
        if (!"TENANT_ADMIN".equals(user.tenantRole())) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE",
                    "Only a tenant admin may manage campaigns", 403);
        }
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }

    static Map<String, Object> toMap(CampaignService.CampaignView c) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", c.id());
        m.put("name", c.name());
        m.put("type", c.type());
        m.put("segmentPlans", c.segmentPlans());
        m.put("entitlementPackage", c.entitlementPackage());
        m.put("durationDays", c.durationDays());
        m.put("startsAt", c.startsAt());
        m.put("endsAt", c.endsAt());
        m.put("exclusive", c.exclusive());
        m.put("status", c.status());
        m.put("createdAt", c.createdAt());
        return m;
    }

    static Map<String, Object> enrollmentToMap(CampaignService.EnrollmentView e) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", e.id());
        m.put("campaignId", e.campaignId());
        m.put("customerUserId", e.customerUserId());
        m.put("grantedAt", e.grantedAt());
        m.put("expiresAt", e.expiresAt());
        m.put("packageSnapshot", e.packageSnapshot());
        m.put("source", e.source());
        m.put("status", e.status());
        return m;
    }
}
