package et.she.v3.entitlement;

import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RestController;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Entitlement read API.
 *
 * <pre>
 *   GET  /api/v3/me/entitlements              customer-facing view (D-10)
 *   POST /internal/v1/entitlements/check      { customerId, key, currentUsage? }
 *   POST /internal/v1/entitlements/evaluate   { customerId }
 * </pre>
 *
 * <p>The package specifies {@code /v1/me/entitlements}; this app is versioned
 * under {@code /api/v3}, so the customer endpoint follows the app's prefix and
 * the internal one follows the package's (the service-to-service path is not
 * user-facing).
 *
 * <p>{@code /internal/**} is {@code permitAll} in SecurityConfig — it is meant
 * for in-cluster callers. Do not expose it through the ingress.
 */
@RestController
public class EntitlementController {

    private final EntitlementService entitlements;

    public EntitlementController(EntitlementService entitlements) {
        this.entitlements = entitlements;
    }

    // ── customer-facing ───────────────────────────────────────────────────────

    /**
     * GET /api/v3/me/entitlements — the key list (unchanged shape, still under
     * {@code data}) plus a {@code plan} block: which plan the customer is on,
     * what the engine applies right now, and when it renews. The plan block is
     * the answer to "how do I know which plan I'm on" without a second endpoint
     * or a support ticket (SEC-06 closure, 2026-12-04).
     */
    @GetMapping("/api/v3/me/entitlements")
    public ResponseEntity<Map<String, Object>> me() {
        AuthenticatedUser user = currentUser();
        List<Map<String, Object>> entries = entitlements.me(user.userId()).stream()
                .map(EntitlementController::toEntry)
                .toList();
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("data", entries);
        body.put("plan", toPlanBlock(entitlements.planOf(user.userId())));
        body.put("grants", entitlements.activeGrants(user.userId()).stream()
                .map(EntitlementController::toGrant)
                .toList());
        return ResponseEntity.ok(body);
    }

    private static Map<String, Object> toGrant(EntitlementService.GrantView g) {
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

    private static Map<String, Object> toPlanBlock(EntitlementService.PlanView p) {
        Map<String, Object> plan = new LinkedHashMap<>();
        plan.put("id", p.planId());
        plan.put("tier", p.tier());
        plan.put("name", p.name());
        plan.put("legacyPlan", p.legacyPlan());
        plan.put("source", p.source());
        plan.put("status", p.status());
        plan.put("periodEnd", p.periodEnd());
        plan.put("graceUntil", p.graceUntil());
        plan.put("priceEtb", p.priceEtb());
        plan.put("priceEtbAnnual", p.priceEtbAnnual());
        plan.put("effectiveTier", p.effectiveTier());
        plan.put("isFree", "FREE".equals(p.effectiveTier()));
        return plan;
    }

    // ── internal ──────────────────────────────────────────────────────────────

    public record CheckRequest(UUID customerId, String key, Integer currentUsage) {}

    @PostMapping("/internal/v1/entitlements/check")
    public ResponseEntity<Map<String, Object>> check(@RequestBody CheckRequest req) {
        requireCustomer(req.customerId());
        EntitlementService.CheckResult r =
                entitlements.check(req.customerId(), req.key(), req.currentUsage());

        Map<String, Object> body = new LinkedHashMap<>();
        body.put("allowed", r.allowed());
        body.put("key", r.key());
        body.put("value", raw(r.value()));
        body.put("limit", r.limit());
        body.put("used", r.used());
        body.put("reason", r.lockedReason());
        if (!r.allowed()) {
            body.put("upsellHint", r.upsellHint());
        }
        return ResponseEntity.ok(body);
    }

    public record EvaluateRequest(UUID customerId) {}

    @PostMapping("/internal/v1/entitlements/evaluate")
    public ResponseEntity<Map<String, Object>> evaluate(@RequestBody EvaluateRequest req) {
        requireCustomer(req.customerId());
        EvaluationResult result = entitlements.evaluate(req.customerId());

        Map<String, Object> effective = new LinkedHashMap<>();
        result.effective().forEach((k, v) -> effective.put(k, raw(v)));

        Map<String, Object> lineage = new LinkedHashMap<>();
        result.lineage().forEach((k, l) -> {
            Map<String, Object> row = new LinkedHashMap<>();
            row.put("value", raw(l.value()));
            row.put("source", l.source());
            row.put("sourceId", l.sourceId());
            row.put("reason", l.reason());
            row.put("setBy", l.setBy());
            lineage.put(k, row);
        });

        Map<String, Object> body = new LinkedHashMap<>();
        body.put("customerId", result.customerUserId());
        body.put("effective", effective);
        body.put("lineage", lineage);
        body.put("evaluatedAt", result.evaluatedAt());
        body.put("warnings", result.warnings());
        body.put("degraded", result.degraded());
        return ResponseEntity.ok(body);
    }

    /**
     * The standard denial body every enforcement point must return (06 §5).
     * Kept here so the first enforcement point does not invent its own shape.
     */
    public static Map<String, Object> lockedBody(EntitlementService.CheckResult r) {
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("code", "ENTITLEMENT_LOCKED");
        body.put("key", r.key());
        body.put("limit", r.limit());
        body.put("used", r.used());
        body.put("lockedReason", r.lockedReason());
        body.put("upsellHint", r.upsellHint());
        return body;
    }

    // ── helpers ───────────────────────────────────────────────────────────────

    private static Map<String, Object> toEntry(EntitlementService.MeEntry e) {
        Map<String, Object> row = new LinkedHashMap<>();
        row.put("key", e.key());
        row.put("value", raw(e.value()));
        row.put("used", e.used());
        row.put("unit", e.unit());
        row.put("lockedReason", e.lockedReason());
        if (e.upsellHint() != null) {
            row.put("upsellHint", e.upsellHint());
        }
        return row;
    }

    /** Sealed EntitlementValue → plain JSON scalar (number or boolean). */
    private static Object raw(EntitlementValue v) {
        if (v == null) {
            return null;
        }
        return switch (v) {
            case EntitlementValue.Num n -> n.value();
            case EntitlementValue.Flag f -> f.value();
        };
    }

    private static void requireCustomer(UUID customerId) {
        if (customerId == null) {
            throw new IllegalArgumentException("customerId is required");
        }
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }
}
