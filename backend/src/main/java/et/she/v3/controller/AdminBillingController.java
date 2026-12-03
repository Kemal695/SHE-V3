package et.she.v3.controller;

import et.she.v3.billing.BillingService;
import et.she.v3.dto.AdminBillingDtos;
import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.errors.SheException;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import org.springframework.http.ResponseEntity;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.web.bind.annotation.*;

import java.math.BigDecimal;
import java.time.Instant;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Admin billing endpoints.
 * V3-ADMIN-PLATFORM §4.6.
 *
 *   GET  /api/admin/billing/overview               — KPI cards (MRR, outstanding, next invoice)
 *   GET  /api/admin/billing/invoices                — invoice list (payments table)
 *   GET  /api/admin/billing/invoices/{id}           — invoice detail
 *   POST /api/admin/billing/invoices/{id}/mark-paid  — manual bank-transfer reconciliation (SUPER_ADMIN)
 *   GET  /api/admin/billing/invoices/{id}/pdf        — NOT IMPLEMENTED (501; PDF generation is open, see downloadPdf)
 *
 * Auth: TENANT_ADMIN+ for own tenant, SUPER_ADMIN for any.
 */
@RestController
@RequestMapping("/api/admin/billing")
public class AdminBillingController {

    private final BillingService billingService;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final et.she.v3.billing.SubscriptionLifecycleService lifecycle;
    private final et.she.v3.billing.ManualActivationService manualActivation;
    private final et.she.v3.payment.PaymentService paymentService;
    private final et.she.v3.billing.PlanPricingService planPricing;

    public AdminBillingController(BillingService billingService,
                                    TenantContextInterceptor tenantContextInterceptor,
                                    et.she.v3.billing.SubscriptionLifecycleService lifecycle,
                                    et.she.v3.billing.ManualActivationService manualActivation,
                                    et.she.v3.payment.PaymentService paymentService,
                                    et.she.v3.billing.PlanPricingService planPricing) {
        this.billingService = billingService;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.lifecycle = lifecycle;
        this.manualActivation = manualActivation;
        this.paymentService = paymentService;
        this.planPricing = planPricing;
    }

    /**
     * POST /api/admin/billing/subscriptions/activate
     *
     * Grants a paid period WITHOUT a gateway — the customer paid by bank or
     * Telebirr, support verified it, and an admin records it here. This is the
     * interim rail while Chapa needs a business licence, and it stays afterwards
     * for transfers and corrections.
     *
     * Body: { customerId, plan, cycle, months?, reference?, reason }
     */
    @PostMapping("/subscriptions/activate")
    public ResponseEntity<Map<String, Object>> activateManually(
            @RequestBody et.she.v3.billing.ManualActivationService.ActivateRequest req,
            @RequestParam java.util.UUID customerId) {
        AuthenticatedUser admin = currentUser();
        if (!admin.isBypassCapable() && !"TENANT_ADMIN".equals(admin.tenantRole())) {
            throw new et.she.v3.errors.SheException("RBAC_INSUFFICIENT_ROLE",
                    "Only an admin may activate a subscription manually", 403);
        }
        return ResponseEntity.ok(Map.of("data",
                manualActivation.activate(customerId, admin.userId(), req)));
    }

    /**
     * Run the subscription state transitions NOW instead of waiting for the
     * 02:15 sweep. Ops needs this after restoring a payment provider, and it is
     * the only way to test the transitions without moving a clock.
     */
    @PostMapping("/lifecycle-sweep")
    public ResponseEntity<Map<String, Object>> lifecycleSweep() {
        currentUser();
        var r = lifecycle.sweep();
        return ResponseEntity.ok(Map.of("data", Map.of(
                "lapsed", r.lapsed(),
                "graceExpired", r.graceExpired(),
                "cancelEnded", r.cancelEnded(),
                "total", r.total(),
                "graceDays", lifecycle.graceDays())));
    }

    /** How many subscriptions sit in each state — the dunning queue, in one call. */
    @GetMapping("/subscription-states")
    public ResponseEntity<Map<String, Object>> subscriptionStates() {
        currentUser();
        return ResponseEntity.ok(Map.of("data", lifecycle.stateCounts()));
    }

    @GetMapping("/overview")
    public ResponseEntity<Map<String, Object>> overview() {
        AuthenticatedUser admin = currentUser();
        UUID tenantId = admin.tenantId();
        if (tenantId == null) {
            return ResponseEntity.ok(Map.of("data", Map.of("message", "B2C user — no billing overview")));
        }

        List<Payment> allPayments = billingService.paymentsForTenant(tenantId);
        List<Subscription> subs = billingService.subscriptionsForTenant(tenantId);

        // Calculate MRR (monthly recurring revenue) — from the PUBLISHED plan
        // prices (B-04, Wave 1). This switch used to hardcode B2C_PREMIUM=150
        // and B2C_FAMILY=300 against published 900/700, so MRR was wrong by
        // roughly 4x on every screen it appeared on. A custom-priced plan
        // (B2B contracts) contributes nothing to list-price MRR.
        BigDecimal mrr = BigDecimal.ZERO;
        for (Subscription sub : subs) {
            if ("ACTIVE".equals(sub.getStatus())) {
                BigDecimal price = planPricing.monthlyPrice(sub.getPlan())
                        .orElse(BigDecimal.ZERO);
                mrr = mrr.add(price);
            }
        }

        // Outstanding balance
        BigDecimal outstanding = allPayments.stream()
                .filter(p -> "PENDING".equals(p.getStatus()))
                .map(Payment::getAmountEtb)
                .reduce(BigDecimal.ZERO, BigDecimal::add);

        // Next invoice date (25th of next month — V3-PAYMENTS §5)
        Instant nextInvoice = Instant.now()
                .plusSeconds(30 * 86400L)
                .truncatedTo(java.time.temporal.ChronoUnit.DAYS);

        // NOTE: `active_subscription` is legitimately null when the tenant has
        // no active subscription — the DTO record keeps it an explicit null on
        // the wire (matching the documented contract `{plan, expires_at} | null`;
        // the old Map.of(...) here used to NPE on it and break the console).
        var activeSub = subs.stream()
                .filter(s -> "ACTIVE".equals(s.getStatus()))
                .findFirst()
                .map(s -> new AdminBillingDtos.ActiveSubscription(
                        s.getPlan(),
                        s.getExpiresAt() != null ? s.getExpiresAt().toString() : ""))
                .orElse(null);

        return ResponseEntity.ok(Map.of("data", new AdminBillingDtos.OverviewOut(
                mrr.toPlainString(),
                outstanding.toPlainString(),
                nextInvoice.toString(),
                allPayments.size(),
                activeSub
        )));
    }

    @GetMapping("/invoices")
    public ResponseEntity<Map<String, Object>> listInvoices() {
        AuthenticatedUser admin = currentUser();
        List<Payment> payments = billingService.paymentsForTenant(admin.tenantId());
        var data = payments.stream()
                .map(this::toInvoice)
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @GetMapping("/invoices/{id}")
    public ResponseEntity<Map<String, Object>> getInvoice(@PathVariable UUID id) {
        Payment payment = billingService.paymentById(id);
        AuthenticatedUser admin = currentUser();
        if (!admin.isSuperAdmin() && !payment.getTenantId().equals(admin.tenantId())) {
            throw new SheException("RBAC_FORBIDDEN", "Cannot view invoice from another tenant", 403);
        }
        return ResponseEntity.ok(Map.of("data", new AdminBillingDtos.InvoiceDetailOut(
                payment.getId(),
                payment.getAmountEtb().toPlainString(),
                payment.getPlan(),
                payment.getStatus(),
                payment.getCreatedAt().toString(),
                payment.getPaidAt() != null ? payment.getPaidAt().toString() : "",
                payment.getChapaRef() != null ? payment.getChapaRef() : "",
                payment.getCheckoutUrl() != null ? payment.getCheckoutUrl() : ""
        )));
    }

    public record MarkPaidRequest(String payment_method, String note) {}

    @PostMapping("/invoices/{id}/mark-paid")
    public ResponseEntity<Map<String, Object>> markPaid(@PathVariable UUID id,
                                                         @RequestBody MarkPaidRequest req) {
        AuthenticatedUser admin = currentUser();
        // SUPER_ADMIN gate lives in SecurityConfig (QUA-12) — this handler is
        // unreachable for lesser roles.

        Payment payment = billingService.paymentById(id);

        // Marking an invoice paid is how a bank transfer gets recorded, so it has
        // to grant the period — otherwise the money is in and the customer is
        // still on Free. The claim is atomic (B-01, Wave 1): a second admin
        // click, or a click racing the Chapa webhook, grants exactly once.
        // payments.chapa_ref is UNIQUE: the payment id keeps the manual
        // reference unique and still greppable by method prefix.
        String chapaRef = req.payment_method() == null
                ? "manual:" + payment.getId()
                : "manual:" + req.payment_method() + ":" + payment.getId();

        boolean granted = paymentService.completeManuallyMarkedPayment(id, chapaRef);

        payment = billingService.paymentById(id);

        return ResponseEntity.ok(Map.of("data", new AdminBillingDtos.MarkPaidOut(
                payment.getId(),
                "SUCCESS",
                payment.getPaidAt() != null ? payment.getPaidAt().toString() : "",
                admin.email(),
                granted
        )));
    }

    @GetMapping("/invoices/{id}/pdf")
    public ResponseEntity<Map<String, Object>> downloadPdf(@PathVariable UUID id) {
        // FIXME(QUA-14): render a real invoice PDF via Apache PDFBox and return
        // it as application/pdf — needs the PDFBox dependency (out of scope: no
        // new deps this wave) plus the invoice layout. Until then this endpoint
        // deliberately answers 501 NOT_IMPLEMENTED and points callers at the
        // JSON detail endpoint, which renders the same invoice-of-record row.
        throw new SheException("NOT_IMPLEMENTED",
                "PDF generation not yet implemented — use GET /api/admin/billing/invoices/{id} for JSON", 501);
    }

    private AdminBillingDtos.InvoiceOut toInvoice(Payment p) {
        return new AdminBillingDtos.InvoiceOut(
                p.getId(),
                p.getAmountEtb().toPlainString(),
                p.getPlan(),
                p.getStatus(),
                p.getCreatedAt().toString(),
                p.getPaidAt() != null ? p.getPaidAt().toString() : "",
                p.getChapaRef() != null ? p.getChapaRef() : "");
    }

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }
}
