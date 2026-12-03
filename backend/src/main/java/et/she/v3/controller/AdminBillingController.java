package et.she.v3.controller;

import et.she.v3.entity.Payment;
import et.she.v3.entity.Subscription;
import et.she.v3.errors.SheException;
import et.she.v3.repository.PaymentRepository;
import et.she.v3.repository.SubscriptionRepository;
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

    private final PaymentRepository paymentRepository;
    private final SubscriptionRepository subscriptionRepository;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final et.she.v3.billing.SubscriptionLifecycleService lifecycle;
    private final et.she.v3.billing.ManualActivationService manualActivation;
    private final et.she.v3.payment.PaymentService paymentService;
    private final et.she.v3.billing.PlanPricingService planPricing;

    public AdminBillingController(PaymentRepository paymentRepository,
                                    SubscriptionRepository subscriptionRepository,
                                    TenantContextInterceptor tenantContextInterceptor,
                                    et.she.v3.billing.SubscriptionLifecycleService lifecycle,
                                    et.she.v3.billing.ManualActivationService manualActivation,
                                    et.she.v3.payment.PaymentService paymentService,
                                    et.she.v3.billing.PlanPricingService planPricing) {
        this.paymentRepository = paymentRepository;
        this.subscriptionRepository = subscriptionRepository;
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

        List<Payment> allPayments = paymentRepository.findAllByTenantId(tenantId);
        List<Subscription> subs = subscriptionRepository.findAllByTenantId(tenantId);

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

        // NOTE: this must NOT be Map.of(...). `Map.of` rejects null values and
        // throws NullPointerException, and `active_subscription` is legitimately
        // null when the tenant has no active subscription — which turned the
        // whole endpoint into a 500 (the admin console's billing screen broke).
        // Use a HashMap, which permits nulls, matching the documented contract
        // (`active_subscription` is `{plan, expires_at} | null`).
        Map<String, Object> body = new java.util.HashMap<>();
        body.put("mrr_etb", mrr.toPlainString());
        body.put("outstanding_etb", outstanding.toPlainString());
        body.put("next_invoice_date", nextInvoice.toString());
        body.put("total_payments", allPayments.size());
        body.put("active_subscription", subs.stream()
                .filter(s -> "ACTIVE".equals(s.getStatus()))
                .findFirst()
                .map(s -> Map.of("plan", s.getPlan(), "expires_at",
                        s.getExpiresAt() != null ? s.getExpiresAt().toString() : ""))
                .orElse(null));

        return ResponseEntity.ok(Map.of("data", body));
    }

    @GetMapping("/invoices")
    public ResponseEntity<Map<String, Object>> listInvoices() {
        AuthenticatedUser admin = currentUser();
        List<Payment> payments = paymentRepository.findAllByTenantId(admin.tenantId());
        var data = payments.stream()
                .map(p -> Map.of(
                        "id", p.getId(),
                        "amount_etb", p.getAmountEtb().toPlainString(),
                        "plan", p.getPlan(),
                        "status", p.getStatus(),
                        "created_at", p.getCreatedAt().toString(),
                        "paid_at", p.getPaidAt() != null ? p.getPaidAt().toString() : "",
                        "chapa_ref", p.getChapaRef() != null ? p.getChapaRef() : ""
                ))
                .toList();
        return ResponseEntity.ok(Map.of("data", data));
    }

    @GetMapping("/invoices/{id}")
    public ResponseEntity<Map<String, Object>> getInvoice(@PathVariable UUID id) {
        Payment payment = paymentRepository.findById(id)
                .orElseThrow(() -> new SheException("INVOICE_NOT_FOUND", "Invoice not found", 404));
        AuthenticatedUser admin = currentUser();
        if (!admin.isSuperAdmin() && !payment.getTenantId().equals(admin.tenantId())) {
            throw new SheException("RBAC_FORBIDDEN", "Cannot view invoice from another tenant", 403);
        }
        return ResponseEntity.ok(Map.of("data", Map.of(
                "id", payment.getId(),
                "amount_etb", payment.getAmountEtb().toPlainString(),
                "plan", payment.getPlan(),
                "status", payment.getStatus(),
                "created_at", payment.getCreatedAt().toString(),
                "paid_at", payment.getPaidAt() != null ? payment.getPaidAt().toString() : "",
                "chapa_ref", payment.getChapaRef() != null ? payment.getChapaRef() : "",
                "checkout_url", payment.getCheckoutUrl() != null ? payment.getCheckoutUrl() : ""
        )));
    }

    public record MarkPaidRequest(String payment_method, String note) {}

    @PostMapping("/invoices/{id}/mark-paid")
    public ResponseEntity<Map<String, Object>> markPaid(@PathVariable UUID id,
                                                         @RequestBody MarkPaidRequest req) {
        AuthenticatedUser admin = currentUser();
        if (!admin.isSuperAdmin()) {
            throw new SheException("RBAC_SUPER_ADMIN_REQUIRED",
                    "Only SUPER_ADMIN can manually mark invoices as paid", 403);
        }

        Payment payment = paymentRepository.findById(id)
                .orElseThrow(() -> new SheException("INVOICE_NOT_FOUND", "Invoice not found", 404));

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

        payment = paymentRepository.findById(id).orElseThrow();

        return ResponseEntity.ok(Map.of("data", Map.of(
                "id", payment.getId(),
                "status", "SUCCESS",
                "paid_at", payment.getPaidAt() != null ? payment.getPaidAt().toString() : "",
                "marked_by", admin.email(),
                "granted", granted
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

    private AuthenticatedUser currentUser() {
        return (AuthenticatedUser) SecurityContextHolder.getContext().getAuthentication().getPrincipal();
    }
}
