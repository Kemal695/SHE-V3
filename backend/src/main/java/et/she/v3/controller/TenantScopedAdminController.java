package et.she.v3.controller;

import et.she.v3.billing.BillingService;
import et.she.v3.dto.AdminBillingDtos;
import et.she.v3.entity.ApiKey;
import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.entity.Tenant;
import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.tenant.ApiKeyService;
import et.she.v3.tenant.TenantService;
import jakarta.transaction.Transactional;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Per-tenant views for the admin console (local-first kit B6).
 *
 * WHY THIS EXISTS
 * ---------------
 * The repo's billing and API-key endpoints are CALLER-tenant scoped:
 * AdminBillingController reads `admin.tenantId()` and ApiKeyService reads the
 * current user's tenant. A SUPER_ADMIN inspecting tenant X therefore cannot
 * see X's invoices or keys — the console's tenant-detail tabs would either lie
 * or 403. These endpoints take the tenant explicitly and are SUPER_ADMIN-only,
 * closing that gap without touching the existing endpoints.
 *
 *   GET    /api/admin/tenants/{id}/billing            — payments + summary
 *   GET    /api/admin/tenants/{id}/api-keys           — safe fields only
 *   POST   /api/admin/tenants/{id}/api-keys           — create (key shown ONCE)
 *   DELETE /api/admin/tenants/{id}/api-keys/{keyId}   — revoke
 *
 * RLS: handlers are @Transactional (setRlsGucs uses SET LOCAL, which is
 * discarded outside a transaction) and open the platform-admin GUC window for
 * the TARGET tenant — the same pattern AdminDeviceController.getCert uses for
 * cross-tenant cert lookups.
 *
 * MRR pricing mirrors AdminBillingController.overview exactly: both read the
 * published plan matrix through PlanPricingService (B-04, Wave 1) — the
 * duplicated hardcoded map used to say 150/300 against published 900/700.
 */
@RestController
@RequestMapping("/api/admin/tenants/{id}")
public class TenantScopedAdminController {

    private final TenantService tenantService;
    private final BillingService billingService;
    private final ApiKeyService apiKeyService;      // kit B5 parameterized variants
    private final TenantContextInterceptor tenantContextInterceptor;
    private final et.she.v3.billing.PlanPricingService planPricing;

    public TenantScopedAdminController(TenantService tenantService,
                                       BillingService billingService,
                                       ApiKeyService apiKeyService,
                                       TenantContextInterceptor tenantContextInterceptor,
                                       et.she.v3.billing.PlanPricingService planPricing) {
        this.tenantService = tenantService;
        this.billingService = billingService;
        this.apiKeyService = apiKeyService;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.planPricing = planPricing;
    }

    // ─── Billing ─────────────────────────────────────────────────────────────

    /** GET /api/admin/tenants/{id}/billing — one round trip for the tab:
     *  summary + the payment list, field-compatible with the caller-scoped
     *  AdminBillingController responses. */
    @GetMapping("/billing")
    @Transactional
    public ResponseEntity<Map<String, Object>> billing(@PathVariable UUID id) {
        AuthenticatedUser admin = requireSuperAdmin();
        Tenant tenant = tenantService.getTenant(id);   // 404 for unknown tenant

        tenantContextInterceptor.setRlsGucs(id, admin.isBypassCapable());

        List<Payment> allPayments = billingService.paymentsForTenant(id);
        List<Subscription> subs = billingService.subscriptionsForTenant(id);

        // B-04 (Wave 1): published plan prices via PlanPricingService — the
        // same source checkout charges and AdminBillingController now uses.
        // Custom-priced B2B plans contribute nothing to list-price MRR.
        BigDecimal mrr = BigDecimal.ZERO;
        for (Subscription sub : subs) {
            if ("ACTIVE".equals(sub.getStatus())) {
                BigDecimal price = planPricing.monthlyPrice(sub.getPlan())
                        .orElse(BigDecimal.ZERO);
                mrr = mrr.add(price);
            }
        }

        BigDecimal outstanding = allPayments.stream()
                .filter(p -> "PENDING".equals(p.getStatus()))
                .map(Payment::getAmountEtb)
                .reduce(BigDecimal.ZERO, BigDecimal::add);

        var payments = allPayments.stream()
                .map(p -> new AdminBillingDtos.InvoiceOut(
                        p.getId(),
                        p.getAmountEtb().toPlainString(),
                        p.getPlan(),
                        p.getStatus(),
                        p.getCreatedAt().toString(),
                        p.getPaidAt() != null ? p.getPaidAt().toString() : "",
                        p.getChapaRef() != null ? p.getChapaRef() : ""
                ))
                .toList();

        // active_subscription may be null — the DTO record keeps it an explicit
        // null on the wire (Map.of would reject it).
        var activeSub = subs.stream()
                .filter(s -> "ACTIVE".equals(s.getStatus()))
                .findFirst()
                .map(s -> new AdminBillingDtos.ActiveSubscription(
                        s.getPlan(),
                        s.getExpiresAt() != null ? s.getExpiresAt().toString() : ""))
                .orElse(null);

        return ResponseEntity.ok(Map.of("data", new AdminBillingDtos.TenantBillingOut(
                mrr.toPlainString(),
                outstanding.toPlainString(),
                allPayments.size(),
                activeSub,
                payments
        )));
    }

    // ─── API keys ────────────────────────────────────────────────────────────

    /** GET /api/admin/tenants/{id}/api-keys — safe fields only (no secret). */
    @GetMapping("/api-keys")
    @Transactional
    public ResponseEntity<Map<String, Object>> listApiKeys(@PathVariable UUID id) {
        AuthenticatedUser admin = requireSuperAdmin();
        tenantService.getTenant(id);
        tenantContextInterceptor.setRlsGucs(id, admin.isBypassCapable());

        List<ApiKey> keys = apiKeyService.listApiKeysForTenant(id);
        var data = keys.stream().map(k -> {
            // HashMap: last_used_at / expires_at are null for never-used / non-expiring keys.
            Map<String, Object> safe = new HashMap<>();
            safe.put("id", k.getId());
            safe.put("name", k.getName());
            safe.put("key_prefix", k.getKeyPrefix());
            safe.put("scopes", k.getScopes());
            safe.put("expires_at", k.getExpiresAt() != null ? k.getExpiresAt().toString() : null);
            safe.put("last_used_at", k.getLastUsedAt() != null ? k.getLastUsedAt().toString() : null);
            safe.put("created_at", k.getCreatedAt().toString());
            return safe;
        }).toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    /** POST /api/admin/tenants/{id}/api-keys — create for THIS tenant.
     *  The full key is returned ONCE (ApiKeyService contract). */
    @PostMapping("/api-keys")
    @Transactional
    public ResponseEntity<Map<String, Object>> createApiKey(
            @PathVariable UUID id,
            @jakarta.validation.Valid @RequestBody ApiKeyService.CreateApiKeyRequest req) {
        AuthenticatedUser admin = requireSuperAdmin();
        tenantService.getTenant(id);

        // Generation goes through the service (kit B4) so the secret format,
        // hashing and expiry handling stay identical to the caller-scoped path.
        var resp = apiKeyService.createApiKeyForTenant(id, req, admin.userId());
        return ResponseEntity.status(201).body(Map.of("data", resp));
    }

    /** DELETE /api/admin/tenants/{id}/api-keys/{keyId} — revoke. */
    @DeleteMapping("/api-keys/{keyId}")
    @Transactional
    public ResponseEntity<Void> revokeApiKey(@PathVariable UUID id, @PathVariable UUID keyId) {
        AuthenticatedUser admin = requireSuperAdmin();
        tenantService.getTenant(id);
        tenantContextInterceptor.setRlsGucs(id, admin.isBypassCapable());

        apiKeyService.revokeApiKeyForTenant(id, keyId);
        return ResponseEntity.noContent().build();
    }

    // ─── helpers ─────────────────────────────────────────────────────────────

    private AuthenticatedUser requireSuperAdmin() {
        AuthenticatedUser admin = (AuthenticatedUser) SecurityContextHolder
                .getContext().getAuthentication().getPrincipal();
        if (!admin.isSuperAdmin()) {
            throw new SheException("RBAC_SUPER_ADMIN_REQUIRED",
                    "Per-tenant views are SUPER_ADMIN only", 403);
        }
        return admin;
    }
}
