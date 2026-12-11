package et.she.v3.entitlement;

import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Read paths for the admin console's entitlement screens (PR 2.4).
 *
 * <pre>
 *   GET /api/admin/entitlement-catalog
 *   GET /api/admin/customers/{customerId}/entitlements          effective + lineage
 * </pre>
 *
 * <p>The package splits this into a hot-path shape and an {@code /explain} shape.
 * For an admin screen that always renders both, one endpoint carrying
 * {@code effective} and {@code lineage} is simpler and avoids two payload
 * builders drifting apart. The lineage is what makes the screen useful: it says
 * whether a value came from the plan, the Free fallback, a support override or a
 * campaign, and for an override it carries the reason and the admin who set it.
 *
 * <p>Reading is open to any authenticated member of the tenant (RLS scopes it);
 * only writes require TENANT_ADMIN. Support agents need to answer "why is this
 * locked?" without being able to change anything.
 */
@RestController
@RequestMapping("/api/admin")
public class AdminEntitlementController {

    private final EntitlementService entitlements;

    public AdminEntitlementController(EntitlementService entitlements) {
        this.entitlements = entitlements;
    }

    /** The key vocabulary, so the console never hardcodes a list that can drift. */
    @GetMapping("/entitlement-catalog")
    public ResponseEntity<Map<String, Object>> catalog() {
        currentUser();
        List<Map<String, Object>> keys = EntitlementCatalog.all().stream()
                .map(k -> {
                    Map<String, Object> row = new LinkedHashMap<>();
                    row.put("key", k.name());
                    row.put("type", k.type().name());
                    row.put("category", k.category());
                    row.put("description", k.description());
                    return row;
                })
                .toList();
        return ResponseEntity.ok(Map.of("data", keys));
    }

    @GetMapping("/customers/{customerId}/entitlements")
    public ResponseEntity<Map<String, Object>> customerEntitlements(
            @PathVariable UUID customerId) {
        currentUser();
        Map<String, Object> body = snapshot(entitlements.evaluate(customerId));
        // The plan block tells the console which plan this customer is actually
        // on (name, tier, lifecycle) — the same block the mobile plan card
        // reads. Without it the screen could show limits but not the plan they
        // belong to, which is the first thing a support agent asks.
        body.put("plan", planToMap(entitlements.planOf(customerId)));
        // The grants mirror lets the console show WHAT is lifting this customer
        // beyond the plan ("+5 devices, support, until Jan 5") next to the
        // merged values — the same rows the plan card shows the customer.
        body.put("grants", entitlements.activeGrants(customerId).stream()
                .map(AdminEntitlementController::grantToMap)
                .toList());
        return ResponseEntity.ok(body);
    }

    private static Map<String, Object> planToMap(EntitlementService.PlanView p) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", p.planId());
        m.put("tier", p.tier());
        m.put("name", p.name());
        m.put("legacyPlan", p.legacyPlan());
        m.put("source", p.source());
        m.put("status", p.status());
        m.put("periodEnd", p.periodEnd());
        m.put("graceUntil", p.graceUntil());
        m.put("priceEtb", p.priceEtb());
        m.put("priceEtbAnnual", p.priceEtbAnnual());
        m.put("effectiveTier", p.effectiveTier());
        m.put("isFree", "FREE".equals(p.effectiveTier()));
        return m;
    }

    private static Map<String, Object> grantToMap(EntitlementService.GrantView g) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("source", g.source());
        m.put("key", g.key());
        m.put("operation", g.operation());
        m.put("value", g.value());
        m.put("grantedAt", g.grantedAt());
        m.put("expiresAt", g.expiresAt());
        m.put("reason", g.reason());
        m.put("name", g.name());
        return m;
    }

    /**
     * Tenant-scope view (06 §4). Tenant overrides have been storable since V46;
     * this is the read path that shows what they actually do.
     */
    @GetMapping("/tenants/{tenantId}/entitlements")
    public ResponseEntity<Map<String, Object>> tenantEntitlements(
            @PathVariable UUID tenantId) {
        currentUser();
        return ResponseEntity.ok(snapshot(entitlements.evaluateForTenant(tenantId)));
    }

    /** Shared shaping: effective map + full lineage, for either scope. */
    private Map<String, Object> snapshot(EvaluationResult result) {
        Map<String, Object> effective = new LinkedHashMap<>();
        result.effective().forEach((k, v) -> effective.put(k, scalar(v)));

        Map<String, Object> lineage = new LinkedHashMap<>();
        result.lineage().forEach((k, l) -> {
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("value", scalar(l.value()));
            row.put("source", l.source().name());
            row.put("sourceId", l.sourceId());
            row.put("reason", l.reason());
            row.put("setBy", l.setBy());
            lineage.put(k, row);
        });

        Map<String, Object> body = new LinkedHashMap<>();
        // customerId stays null on the tenant-scope view; `scope` says which one
        // this is, so the console does not have to infer it from a null.
        body.put("customerId", result.customerUserId());
        body.put("scope", result.customerUserId() != null ? "CUSTOMER" : "TENANT");
        body.put("effective", effective);
        body.put("lineage", lineage);
        body.put("evaluatedAt", result.evaluatedAt());
        body.put("warnings", result.warnings());
        return body;
    }

    private static Object scalar(EntitlementValue v) {
        if (v == null) {
            return null;
        }
        return switch (v) {
            case EntitlementValue.Num n -> n.value();
            case EntitlementValue.Flag f -> f.value();
        };
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }
}
