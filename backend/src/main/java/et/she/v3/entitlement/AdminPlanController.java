package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.math.BigDecimal;
import java.util.Map;

/**
 * Plan catalogue + publish endpoints.
 *
 * <pre>
 *   GET  /api/admin/plans
 *   POST /api/admin/plans/{planId}/publish   { version?, priceEtb? }
 * </pre>
 *
 * <p>Publishing is the step that makes a tier sellable: until a version has
 * {@code published_at} the engine ignores it and every customer on that plan sees
 * the Free baseline. BASIC / STANDARD / PREMIUM have been in that state since the
 * seed, which meant a paid subscription granted nothing.
 *
 * <p>SUPER_ADMIN only — a price is a commercial commitment, not a support action.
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

    public record PublishRequest(Integer version, BigDecimal priceEtb, BigDecimal priceEtbAnnual) {}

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

    private AuthenticatedUser requireSuperAdmin() {
        AuthenticatedUser user = currentUser();
        if (!user.isBypassCapable()) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE",
                    "Only a platform admin may change plan pricing", 403);
        }
        return user;
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }
}
