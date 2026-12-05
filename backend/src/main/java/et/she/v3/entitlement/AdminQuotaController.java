package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Admin console quota conformance API (V53).
 *
 * <pre>
 *   GET    /api/admin/customers/{id}/quota            same snapshot the customer sees
 *   POST   /api/admin/customers/{id}/quota/sweep      run the sweep now
 *   DELETE /api/admin/customers/{id}/quota/locks/{key} support: release locks for a key
 * </pre>
 *
 * <p>Reading is open to any authenticated member of the tenant (RLS scopes it),
 * mirroring {@link AdminEntitlementController}: support agents must be able to
 * answer "why is this device paused?" without being able to change anything.
 * Writes — triggering the sweep and releasing locks — require TENANT_ADMIN.
 */
@RestController
@RequestMapping("/api/admin")
public class AdminQuotaController {

    private final QuotaSweepService sweep;

    public AdminQuotaController(QuotaSweepService sweep) {
        this.sweep = sweep;
    }

    @GetMapping("/customers/{customerId}/quota")
    public ResponseEntity<Map<String, Object>> quota(@PathVariable UUID customerId) {
        currentUser();
        return ResponseEntity.ok(QuotaController.toSnapshot(sweep.status(customerId)));
    }

    @PostMapping("/customers/{customerId}/quota/sweep")
    public ResponseEntity<Map<String, Object>> sweep(@PathVariable UUID customerId) {
        requireTenantAdmin(currentUser());
        List<Map<String, Object>> outcomes = sweep.sweepCustomer(customerId, "ADMIN_SWEEP")
                .stream().map(o -> {
                    Map<String, Object> m = new LinkedHashMap<>();
                    m.put("key", o.key());
                    m.put("state", o.state());
                    m.put("lockedNow", o.lockedNow());
                    m.put("released", o.released());
                    return m;
                }).toList();
        Map<String, Object> body = new LinkedHashMap<>();
        body.put("outcomes", outcomes);
        body.put("quota", QuotaController.toSnapshot(sweep.status(customerId)));
        return ResponseEntity.ok(body);
    }

    @DeleteMapping("/customers/{customerId}/quota/locks/{key}")
    public ResponseEntity<Map<String, Object>> release(
            @PathVariable UUID customerId, @PathVariable String key) {
        requireTenantAdmin(currentUser());
        return ResponseEntity.ok(Map.of("data",
                QuotaController.toKey(sweep.adminRelease(customerId, key))));
    }

    // ── helpers ───────────────────────────────────────────────────────────────

    private void requireTenantAdmin(AuthenticatedUser user) {
        if (user.isBypassCapable()) {
            return;
        }
        if (!"TENANT_ADMIN".equals(user.tenantRole())) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE",
                    "Only a tenant admin may manage quota conformance", 403);
        }
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }
}
