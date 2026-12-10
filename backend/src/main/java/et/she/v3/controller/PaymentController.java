package et.she.v3.controller;

import et.she.v3.payment.PaymentService;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.validation.Valid;
import jakarta.validation.constraints.NotBlank;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.*;

import java.nio.charset.StandardCharsets;
import java.util.Map;
import java.util.UUID;

/**
 * Payment REST endpoints — Chapa/Telebirr integration.
 * V3-API-SPECIFICATION §11. V3-PAYMENTS §3.
 *
 *   POST /api/v3/payments/initiate   — initiate payment (auth required)
 *   POST /api/v3/payments/webhook    — Chapa webhook (public, HMAC verified)
 *   GET  /api/v3/payments/verify/{ref} — verify payment status (auth required)
 *   GET  /api/v3/subscriptions/current — current subscription (auth required)
 */
@RestController
@RequestMapping("/api/v3")
public class PaymentController {

    // SEC-12 — webhook catch-all logs details locally instead of leaking them
    private static final org.slf4j.Logger log =
            org.slf4j.LoggerFactory.getLogger(PaymentController.class);

    private final PaymentService paymentService;
    private final et.she.v3.entitlement.PlanPublishService planPublishService;

    @org.springframework.beans.factory.annotation.Value("${she.payment.chapa.secret-key:}")
    private String chapaSecretKey;
    private final et.she.v3.payment.SubscriptionService subscriptionService;

    public PaymentController(PaymentService paymentService,
                             et.she.v3.payment.SubscriptionService subscriptionService,
                             et.she.v3.entitlement.PlanPublishService planPublishService) {
        this.paymentService = paymentService;
        this.subscriptionService = subscriptionService;
        this.planPublishService = planPublishService;
    }

    // ─── POST /api/v3/payments/initiate ────────────────────────────────────────
    public record InitiateRequest(
            @NotBlank String plan,                // B2C_PREMIUM | B2C_FAMILY | B2B_*
            UUID idempotency_key,                 // optional
            String billing_cycle                  // MONTHLY (default) | ANNUAL
    ) {}

    @PostMapping("/payments/initiate")
    public ResponseEntity<Map<String, Object>> initiate(@Valid @RequestBody InitiateRequest req) {
        var resp = paymentService.initiatePayment(
                new PaymentService.InitiatePaymentRequest(req.plan(),
                        req.idempotency_key() != null ? req.idempotency_key().toString() : null,
                        req.billing_cycle()));
        return ResponseEntity.ok(Map.of("data", resp));
    }

    /**
     * GET /api/v3/payments/config — how a customer can actually pay right now.
     *
     * Chapa needs a business licence and a configured secret key; without them the
     * checkout call fails and the app can only say "payment service not
     * available". This tells the client which rail to offer BEFORE it opens a
     * payment screen: an online checkout, or the manual transfer instructions.
     */
    @GetMapping("/payments/config")
    public ResponseEntity<Map<String, Object>> paymentConfig() {
        boolean gateway = chapaSecretKey != null && !chapaSecretKey.isBlank();

        // Map.of() rejects null values, and both branches legitimately omit a
        // field. A LinkedHashMap keeps the payload honest instead of forcing a
        // sentinel value the client would have to special-case.
        java.util.Map<String, Object> data = new java.util.LinkedHashMap<>();
        data.put("onlineGateway", gateway);
        data.put("gatewayName", gateway ? "chapa" : "none");
        data.put("methods", gateway
                ? java.util.List.of("CHAPA", "MANUAL")
                : java.util.List.of("MANUAL"));
        data.put("manualInstructions", gateway
                ? "Card and mobile money via Chapa."
                : "Pay by bank transfer or Telebirr, then send the receipt to support. "
                  + "Your plan is activated once it is verified.");
        return ResponseEntity.ok(Map.of("data", data));
    }

    /**
     * GET /api/v3/plans — the tiers a customer can choose, with real prices and
     * highlights derived from each plan's entitlements.
     *
     * The app used to have no such list: one "Upgrade" button hardcoded to
     * B2C_PREMIUM at "150 ETB", which is not what checkout charges. Anything the
     * client renders about a plan should come from here.
     */
    @GetMapping("/plans")
    public ResponseEntity<Map<String, Object>> plans() {
        return ResponseEntity.ok(Map.of("data", planPublishService.sellablePlans()));
    }

    /**
     * GET /api/v3/payments/quote?plan=B2C_PREMIUM&billing_cycle=ANNUAL
     *
     * The price the checkout WILL charge, straight from the published plan. The app
     * needs this to show an amount before it sends the customer to Chapa, and it
     * removes any reason for a client to hardcode a price of its own.
     *
     * <p>Also carries the plan's display name and its entitlement-derived
     * highlights: the payment screen used to print "SHE B2C_BASIC" and a
     * feature list hardcoded for every tier, which promised Free customers
     * things their plan did not include.
     */
    @GetMapping("/payments/quote")
    public ResponseEntity<Map<String, Object>> quote(
            @RequestParam String plan,
            @RequestParam(name = "billing_cycle", required = false) String billingCycle) {
        var q = paymentService.quote(plan, billingCycle);
        java.util.Map<String, Object> data = new java.util.LinkedHashMap<>();
        data.put("plan", q.plan());
        data.put("billingCycle", q.billingCycle());
        data.put("amount", q.amount());
        data.put("currency", q.currency());
        planPublishService.sellablePlans().stream()
                .filter(p -> plan.equals(p.get("code")))
                .findFirst()
                .ifPresent(p -> {
                    data.put("planName", p.get("name"));
                    data.put("tier", p.get("tier"));
                    data.put("highlights", p.get("highlights"));
                });
        return ResponseEntity.ok(Map.of("data", data));
    }

    // ─── POST /api/v3/payments/webhook ─────────────────────────────────────────
    // Public endpoint — no JWT auth. Protected by HMAC-SHA256 signature.
    @PostMapping("/payments/webhook")
    public ResponseEntity<Map<String, Object>> webhook(HttpServletRequest request) {
        try {
            // SEC-12 fix — read the RAW body bytes. getReader().lines() joins on
            // \n and silently normalises CRLF, which breaks HMAC verification
            // for senders that terminate lines with \r\n (the signature stops
            // matching and the webhook looks "broken" with no clue why).
            String body = new String(request.getInputStream().readAllBytes(),
                    java.nio.charset.StandardCharsets.UTF_8);
            String signature = request.getHeader("X-Chapa-Signature");

            var resp = paymentService.processWebhook(body, signature);
            return ResponseEntity.ok(Map.of("data", resp));
        } catch (et.she.v3.errors.SheException e) {
            // Webhook errors return 401 for signature mismatch, 400 for invalid data
            return ResponseEntity.status(e.getHttpStatus())
                    .body(Map.of("error", Map.of(
                            "code", e.getCode(),
                            "message", e.getMessage(),
                            "http_status", e.getHttpStatus()
                    )));
        } catch (Exception e) {
            // SEC-12 fix — the catch-all used to return e.getMessage() to an
            // UNAUTHENTICATED caller (internal class names, SQL fragments,
            // file paths). Generic message out, details to the log only.
            log.error("Webhook processing failed", e);
            return ResponseEntity.status(500)
                    .body(Map.of("error", Map.of(
                            "code", "INTERNAL_ERROR",
                            "message", "Webhook processing failed",
                            "http_status", 500
                    )));
        }
    }

    // ─── GET /api/v3/payments/verify/{txRef} ────────────────────────────────────
    @GetMapping("/payments/verify/{txRef}")
    public ResponseEntity<Map<String, Object>> verify(
            @PathVariable String txRef,
            @org.springframework.security.core.annotation.AuthenticationPrincipal
            et.she.v3.security.AuthenticatedUser principal) {
        // SEC-12 fix — verify used to accept ANY authenticated caller for ANY
        // txRef, letting a user read (and complete) another user's payment.
        var resp = paymentService.verifyPayment(txRef, principal.userId());
        return ResponseEntity.ok(Map.of("data", resp));
    }

    // ─── GET /api/v3/subscriptions/current ─────────────────────────────────────
    @GetMapping("/subscriptions/current")
    public ResponseEntity<Map<String, Object>> currentSubscription() {
        var resp = subscriptionService.getCurrentSubscription();
        return ResponseEntity.ok(Map.of("data", resp));
    }

    public record CancelRequest(String reason) {}

    /**
     * POST /api/v3/subscriptions/cancel — stop at the end of the paid period.
     *
     * <p>Not a downgrade: the customer keeps what they paid for until period_end,
     * then the sweep flips the row to EXPIRED and the engine falls to Free.
     */
    @PostMapping("/subscriptions/cancel")
    public ResponseEntity<Map<String, Object>> cancelSubscription(
            @RequestBody(required = false) CancelRequest req) {
        var resp = subscriptionService.cancel(req == null ? null : req.reason());
        return ResponseEntity.ok(Map.of("data", resp));
    }
}
