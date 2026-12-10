package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.math.BigDecimal;
import java.util.Map;

/**
 * Plan catalogue management — how an offering is changed without touching a
 * migration file (2026-12-10).
 *
 * <pre>
 *   GET    /api/admin/plans                                            list + version history
 *   GET    /api/admin/plans/{planId}/versions/{version}                one version, full entitlements
 *   GET    /api/admin/plans/{planId}/subscribers                       subscribers per pinned version
 *   POST   /api/admin/plans/{planId}/versions                          create DRAFT (clones newest by default)
 *   PUT    /api/admin/plans/{planId}/versions/{version}                edit DRAFT only (published = 409)
 *   DELETE /api/admin/plans/{planId}/versions/{version}                delete abandoned DRAFT
 *   POST   /api/admin/plans/{planId}/versions/{version}/publish        { priceEtb?, priceEtbAnnual? }
 *   POST   /api/admin/plans/{planId}/versions/{version}/apply          move subscribers pinned older
 *   POST   /api/admin/plans/{planId}/deprecate                         stop selling (D-19)
 *   POST   /api/admin/plans/{planId}/restore                           back on sale
 * </pre>
 *
 * <p>The write endpoints are SUPER_ADMIN only, like publishing: a plan version
 * is a commercial commitment for the whole platform, not a support action.
 * Reading is open to any authenticated admin member — support needs to see
 * what a tier includes to answer customers, and the rows carry no secrets.
 *
 * <p>Audit trail: the append-only version history itself (changelog,
 * published_at / published_by, D-06). The one action with no row to stamp is
 * {@code apply} — it returns the migrated count and logs through the normal
 * request log, matching the campaign layer's precedent.
 */
@RestController
@RequestMapping("/api/admin/plans")
public class AdminPlanController {

    private final PlanPublishService plans;

    public AdminPlanController(PlanPublishService plans) {
        this.plans = plans;
    }

    /**
     * Read is open to any authenticated member — a tenant admin needs to see what
     * their plan includes, and the row contains no secrets. Only publishing (which
     * fixes a price) requires a platform admin.
     */
    @GetMapping
    public ResponseEntity<Map<String, Object>> list() {
        currentUser();
        return ResponseEntity.ok(Map.of("data", plans.list()));
    }

    @GetMapping("/{planId}/versions/{version}")
    public ResponseEntity<Map<String, Object>> version(@PathVariable String planId,
                                                       @PathVariable int version) {
        currentUser();
        return ResponseEntity.ok(Map.of("data", plans.versionDetail(planId, version)));
    }

    /** Impact preview for the Apply action: who sits on which version. */
    @GetMapping("/{planId}/subscribers")
    public ResponseEntity<Map<String, Object>> subscribers(@PathVariable String planId) {
        currentUser();
        return ResponseEntity.ok(Map.of("data", plans.subscribers(planId)));
    }

    public record CreateVersionRequest(String changeType, String changelog,
                                       Map<String, Object> entitlements,
                                       BigDecimal priceEtb, BigDecimal priceEtbAnnual) {}

    @PostMapping("/{planId}/versions")
    public ResponseEntity<Map<String, Object>> createVersion(@PathVariable String planId,
                                                             @RequestBody(required = false)
                                                             CreateVersionRequest req) {
        requireSuperAdmin();
        return ResponseEntity.ok(Map.of("data",
                plans.createDraftVersion(planId, toServiceCreate(req))));
    }

    public record UpdateVersionRequest(String changeType, String changelog,
                                       Map<String, Object> entitlements,
                                       BigDecimal priceEtb, BigDecimal priceEtbAnnual) {}

    @PutMapping("/{planId}/versions/{version}")
    public ResponseEntity<Map<String, Object>> updateVersion(@PathVariable String planId,
                                                             @PathVariable int version,
                                                             @RequestBody(required = false)
                                                             UpdateVersionRequest req) {
        requireSuperAdmin();
        return ResponseEntity.ok(Map.of("data",
                plans.updateDraftVersion(planId, version, toServiceUpdate(req))));
    }

    @DeleteMapping("/{planId}/versions/{version}")
    public ResponseEntity<Map<String, Object>> deleteVersion(@PathVariable String planId,
                                                             @PathVariable int version) {
        requireSuperAdmin();
        return ResponseEntity.ok(Map.of("data", plans.deleteDraftVersion(planId, version)));
    }

    public record PublishRequest(Integer version, BigDecimal priceEtb, BigDecimal priceEtbAnnual) {}

    /** Existing publish entry point — version defaults to the newest one. */
    @PostMapping("/{planId}/publish")
    public ResponseEntity<Map<String, Object>> publish(@PathVariable String planId,
                                                       @RequestBody(required = false) PublishRequest req) {
        AuthenticatedUser actor = requireSuperAdmin();
        Integer version = req == null ? null : req.version();
        BigDecimal price = req == null ? null : req.priceEtb();
        BigDecimal annual = req == null ? null : req.priceEtbAnnual();
        return ResponseEntity.ok(Map.of("data",
                plans.publish(planId, version, price, annual, actor.userId())));
    }

    /** Same publish, with the version in the path — what the console sends. */
    @PostMapping("/{planId}/versions/{version}/publish")
    public ResponseEntity<Map<String, Object>> publishVersion(@PathVariable String planId,
                                                              @PathVariable int version,
                                                              @RequestBody(required = false)
                                                              PublishRequest req) {
        AuthenticatedUser actor = requireSuperAdmin();
        BigDecimal price = req == null ? null : req.priceEtb();
        BigDecimal annual = req == null ? null : req.priceEtbAnnual();
        return ResponseEntity.ok(Map.of("data",
                plans.publish(planId, version, price, annual, actor.userId())));
    }

    public record ApplyRequest(Boolean confirmBreaking) {}

    /**
     * Move every subscriber pinned to an older version of this plan onto this
     * one. BREAKING versions need {@code confirmBreaking: true}.
     */
    @PostMapping("/{planId}/versions/{version}/apply")
    public ResponseEntity<Map<String, Object>> apply(@PathVariable String planId,
                                                     @PathVariable int version,
                                                     @RequestBody(required = false)
                                                     ApplyRequest req) {
        requireSuperAdmin();
        return ResponseEntity.ok(Map.of("data",
                plans.applyToSubscribers(planId, version,
                        new PlanPublishService.ApplyRequest(
                                req == null ? null : req.confirmBreaking()))));
    }

    @PostMapping("/{planId}/deprecate")
    public ResponseEntity<Map<String, Object>> deprecate(@PathVariable String planId) {
        requireSuperAdmin();
        return ResponseEntity.ok(Map.of("data", plans.deprecate(planId)));
    }

    @PostMapping("/{planId}/restore")
    public ResponseEntity<Map<String, Object>> restore(@PathVariable String planId) {
        requireSuperAdmin();
        return ResponseEntity.ok(Map.of("data", plans.restore(planId)));
    }

    // ───────────────────────────────────────────────────────────────────────────

    private static PlanPublishService.CreateVersionRequest toServiceCreate(CreateVersionRequest r) {
        return r == null ? null : new PlanPublishService.CreateVersionRequest(
                r.changeType(), r.changelog(), r.entitlements(), r.priceEtb(), r.priceEtbAnnual());
    }

    private static PlanPublishService.UpdateVersionRequest toServiceUpdate(UpdateVersionRequest r) {
        return r == null ? null : new PlanPublishService.UpdateVersionRequest(
                r.changeType(), r.changelog(), r.entitlements(), r.priceEtb(), r.priceEtbAnnual());
    }

    private AuthenticatedUser requireSuperAdmin() {
        AuthenticatedUser user = currentUser();
        if (!user.isBypassCapable()) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE",
                    "Only a platform admin may change a plan offering", 403);
        }
        return user;
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }
}
