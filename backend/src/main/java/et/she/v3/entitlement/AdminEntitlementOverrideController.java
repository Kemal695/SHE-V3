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
import org.springframework.web.bind.annotation.RequestHeader;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Admin override manager (PR 2.1 / 2.3 of the implementation guide).
 *
 * <pre>
 *   POST   /api/admin/entitlement-overrides
 *   GET    /api/admin/entitlement-overrides?scopeId=&amp;status=&amp;key=
 *   DELETE /api/admin/entitlement-overrides/{id}      (cancel, never delete)
 * </pre>
 *
 * <p>Paths follow this app's {@code /api/admin/**} convention rather than the
 * package's {@code /admin/v1/**}. The semantics are the package's.
 *
 * <p>RBAC (D-22): creating and cancelling require TENANT_ADMIN or a platform
 * admin. Reading is open to any authenticated member of the tenant — support
 * agents need to answer "why is this locked?".
 */
@RestController
@RequestMapping("/api/admin/entitlement-overrides")
public class AdminEntitlementOverrideController {

    private final EntitlementOverrideService overrides;
    private final IdempotencyService idempotency;

    public AdminEntitlementOverrideController(EntitlementOverrideService overrides,
                                              IdempotencyService idempotency) {
        this.overrides = overrides;
        this.idempotency = idempotency;
    }

    /**
     * @param idempotencyKey optional {@code Idempotency-Key} header (D-12). When
     *                       present, a retry with the same value replays the first
     *                       response instead of creating a second override.
     */
    @PostMapping
    public ResponseEntity<Map<String, Object>> create(
            @RequestBody EntitlementOverrideService.CreateRequest req,
            @RequestHeader(value = "Idempotency-Key", required = false) String idempotencyKey) {

        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);

        Map<String, Object> body = idempotency.run(actor.tenantId(), idempotencyKey, () -> {
            EntitlementOverrideService.OverrideView created =
                    overrides.create(actor.tenantId(), actor.userId(), req);
            return Map.of("data", EntitlementOverrideService.toMap(created));
        });

        return ResponseEntity.ok(body);
    }

    @GetMapping
    public ResponseEntity<Map<String, Object>> list(
            @RequestParam(required = false) UUID scopeId,
            @RequestParam(required = false) String status,
            @RequestParam(required = false) String key) {

        List<Map<String, Object>> data = overrides.list(scopeId, status, key).stream()
                .map(EntitlementOverrideService::toMap)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @DeleteMapping("/{id}")
    public ResponseEntity<Map<String, Object>> cancel(
            @PathVariable UUID id,
            @RequestHeader(value = "Idempotency-Key", required = false) String idempotencyKey) {
        AuthenticatedUser actor = currentUser();
        requireTenantAdmin(actor);

        Map<String, Object> body = idempotency.run(actor.tenantId(), idempotencyKey, () -> {
            EntitlementOverrideService.OverrideView cancelled =
                    overrides.cancel(id, actor.userId());
            return Map.of("data", EntitlementOverrideService.toMap(cancelled));
        });
        return ResponseEntity.ok(body);
    }

    // ── helpers ───────────────────────────────────────────────────────────────

    /**
     * Overrides change what a customer is allowed to do, so they are an admin
     * action, not a member one. Platform admins bypass the tenant check because
     * support may need to act on a tenant they are not a member of.
     */
    private void requireTenantAdmin(AuthenticatedUser user) {
        if (user.isBypassCapable()) {
            return;
        }
        if (!"TENANT_ADMIN".equals(user.tenantRole())) {
            throw new SheException("RBAC_INSUFFICIENT_ROLE",
                    "Only a tenant admin may change entitlements", 403);
        }
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext()
                .getAuthentication().getPrincipal();
    }
}
