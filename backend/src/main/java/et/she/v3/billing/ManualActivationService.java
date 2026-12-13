package et.she.v3.billing;

import et.she.v3.audit.AuditService;
import et.she.v3.errors.SheException;
import et.she.v3.security.TenantContextInterceptor;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.sql.Timestamp;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Manual activation — the payment path that needs no gateway.
 *
 * <p>Chapa requires a business licence before it will take real money. Until that
 * exists, an online checkout is a dead end: the call fails and the customer sees
 * "payment service not available". But the entitlement system does not care where
 * the money came from — it only needs a subscription row with a plan and a period.
 *
 * <p>So this is the interim rail: the customer transfers to the company account
 * (bank or Telebirr), support verifies it, and an admin records it here. The
 * period is granted, the subscription is created or extended, a PAID payment row
 * is written so revenue reporting still works, and the whole thing is audited with
 * the transfer reference and a mandatory reason.
 *
 * <p><b>This is deliberately admin-only.</b> It is the one path that grants paid
 * entitlements without money changing hands inside the system, so every call
 * records who did it and why. When Chapa goes live this stays for bank transfers
 * and corrections.
 */
@Service
public class ManualActivationService {

    private static final Logger log = LoggerFactory.getLogger(ManualActivationService.class);

    private final JdbcTemplate jdbc;
    private final AuditService audit;
    private final TenantContextInterceptor tenantContext;
    private final et.she.v3.entitlement.QuotaSweepService quotaSweep;

    public ManualActivationService(JdbcTemplate jdbc, AuditService audit,
                                   TenantContextInterceptor tenantContext,
                                   et.she.v3.entitlement.QuotaSweepService quotaSweep) {
        this.jdbc = jdbc;
        this.audit = audit;
        this.tenantContext = tenantContext;
        this.quotaSweep = quotaSweep;
    }

    // ───────────────────────────────────────────────────────────────────────────

    public record ActivateRequest(String plan, String cycle, Integer months,
                                  String reference, String reason) {}

    @Transactional
    public Map<String, Object> activate(UUID customerUserId, UUID actorUserId, ActivateRequest req) {
        if (customerUserId == null) {
            throw new SheException("VALIDATION_FAILED", "customerId is required", 422);
        }
        String reason = req.reason() == null ? "" : req.reason().trim();
        if (reason.isEmpty()) {
            // The reason is the only thing that makes this auditable later.
            throw new SheException("VALIDATION_FAILED", "reason is required", 422);
        }

        String cycle = (req.cycle() == null || req.cycle().isBlank())
                ? "MONTHLY" : req.cycle().trim().toUpperCase();
        if (!"MONTHLY".equals(cycle) && !"ANNUAL".equals(cycle)) {
            throw new SheException("VALIDATION_FAILED", "cycle must be MONTHLY or ANNUAL", 422);
        }

        Map<String, Object> user;
        try {
            user = jdbc.queryForMap(
                    "SELECT tenant_id, email FROM users WHERE id = ?", customerUserId);
        } catch (org.springframework.dao.EmptyResultDataAccessException e) {
            throw new SheException("NOT_FOUND", "No customer " + customerUserId, 404);
        }
        UUID tenantId = (UUID) user.get("tenant_id");
        tenantContext.setRlsGucs(tenantId, true);

        // V3.4 review M9 — serialize manual activations per customer. A
        // double-click or two admins recording the same transfer used to race
        // past the read-then-update below and grant the period twice.
        jdbc.query("SELECT pg_advisory_xact_lock(hashtext(?))",
                rs -> { }, "manual-activation:" + customerUserId);

        // Price and version come from the published plan, exactly as checkout does.
        List<Map<String, Object>> plans = jdbc.queryForList("""
                SELECT p.id, v.version, v.price_etb, v.price_etb_annual
                  FROM plans p
                  JOIN plan_versions v ON v.plan_id = p.id
                 WHERE p.legacy_plan = ? AND v.published_at IS NOT NULL
                 ORDER BY v.version DESC
                 LIMIT 1
                """, req.plan());
        if (plans.isEmpty()) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "No published plan for " + req.plan(), 400);
        }
        Map<String, Object> plan = plans.get(0);
        String planId = (String) plan.get("id");
        int version = ((Number) plan.get("version")).intValue();

        Object rawPrice = "ANNUAL".equals(cycle)
                ? plan.get("price_etb_annual") : plan.get("price_etb");
        BigDecimal amount = rawPrice == null ? BigDecimal.ZERO : (BigDecimal) rawPrice;

        // Period: one cycle by default; `months` allows "paid for 3 months up front".
        int months = req.months() == null ? 1 : Math.max(1, req.months());
        long days = "ANNUAL".equals(cycle) ? 365L * months : 30L * months;

        // Extend from the current expiry when it is still in the future, so a
        // customer who renews early does not lose the days they already paid for.
        List<Map<String, Object>> existing = jdbc.queryForList("""
                SELECT id, COALESCE(period_end, expires_at) AS ends
                  FROM subscriptions
                 WHERE customer_user_id = ?
                 ORDER BY updated_at DESC LIMIT 1
                """, customerUserId);

        Instant base = Instant.now();
        UUID subscriptionId;
        if (existing.isEmpty()) {
            subscriptionId = UUID.randomUUID();
            jdbc.update("""
                    INSERT INTO subscriptions (id, tenant_id, customer_user_id, plan, plan_version,
                                               status, started_at, expires_at, period_end)
                    VALUES (?, ?, ?, ?, ?, 'ACTIVE', now(), ?, ?)
                    """,
                    subscriptionId, tenantId, customerUserId, req.plan(), version,
                    OffsetDateTime.ofInstant(base.plusSeconds(days * 86400), ZoneOffset.UTC),
                    OffsetDateTime.ofInstant(base.plusSeconds(days * 86400), ZoneOffset.UTC));
        } else {
            subscriptionId = (UUID) existing.get(0).get("id");
            // `queryForList` returns a raw Map, and pgjdbc hands back a
            // java.sql.Timestamp for a timestamptz column — NOT the
            // OffsetDateTime this used to cast to. That cast threw
            // ClassCastException on every renewal of an existing subscription,
            // so activating a plan for a customer who already had one always
            // answered 500. Read the value defensively instead.
            Instant ends = toInstant(existing.get(0).get("ends"));
            if (ends != null && ends.isAfter(base)) {
                base = ends;
            }
            OffsetDateTime newEnd = OffsetDateTime.ofInstant(
                    base.plusSeconds(days * 86400), ZoneOffset.UTC);
            jdbc.update("""
                    UPDATE subscriptions
                       SET plan = ?, plan_version = ?, status = 'ACTIVE',
                           expires_at = ?, period_end = ?, grace_until = NULL, updated_at = now()
                     WHERE id = ?
                    """, req.plan(), version, newEnd, newEnd, subscriptionId);
        }

        // A PAID payment row so revenue reporting and the billing overview still
        // see this money. The reference is what support reconciles against.
        UUID paymentId = UUID.randomUUID();
        String reference = req.reference() == null || req.reference().isBlank()
                ? null : req.reference().trim();
        // idempotency_key is NOT NULL on payments (it exists for gateway retries).
        // A manual row has no retry to deduplicate, but the column still needs a
        // value, so it gets a fresh UUID.
        //
        // V3.4 review M9 — a manual reference is now globally unique
        // (MANUAL:<reference>). The old value suffixed the payment id, so the
        // UNIQUE constraint could never catch the same transfer being recorded
        // twice; a duplicate insert now surfaces as a clean 409 instead of a
        // second granted period and double-counted revenue.
        try {
            jdbc.update("""
                    INSERT INTO payments (id, tenant_id, user_id, idempotency_key, amount_etb, plan,
                                          billing_cycle, status, chapa_ref, paid_at, created_at, updated_at)
                    VALUES (?, ?, ?, ?, ?, ?, ?, 'PAID', ?, now(), now(), now())
                    """,
                    paymentId, tenantId, customerUserId, UUID.randomUUID(), amount, req.plan(), cycle,
                    reference == null ? "MANUAL:" + paymentId : "MANUAL:" + reference);
        } catch (org.springframework.dao.DuplicateKeyException e) {
            throw new SheException("CONFLICT_DUPLICATE_REFERENCE",
                    "This bank reference was already recorded — the transfer was already credited",
                    409);
        }

        Map<String, Object> details = new LinkedHashMap<>();
        details.put("customerId", customerUserId.toString());
        details.put("plan", req.plan());
        details.put("planVersion", version);
        details.put("cycle", cycle);
        details.put("months", months);
        details.put("amount", amount);
        details.put("reference", reference);
        details.put("reason", reason);
        details.put("paymentId", paymentId.toString());
        details.put("subscriptionId", subscriptionId.toString());

        audit.record(tenantId, "USER", actorUserId,
                "billing.subscription.activate_manual", "subscription", subscriptionId,
                details, null, null, null);

        log.info("Manual activation: customer={} plan={} {}x{} days amount={} by={}",
                customerUserId, req.plan(), months, days, amount, actorUserId);

        // An upgrade must take effect NOW, not at the 03:30 UTC sweep — the
        // customer has just paid and expects their paused devices back.
        quotaSweep.reconcileAfterPlanChange(customerUserId);

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("subscriptionId", subscriptionId);
        out.put("paymentId", paymentId);
        out.put("plan", req.plan());
        out.put("planId", planId);
        out.put("cycle", cycle);
        out.put("months", months);
        out.put("amount", amount);
        out.put("endsAt", OffsetDateTime.ofInstant(
                base.plusSeconds(days * 86400), ZoneOffset.UTC));
        return out;
    }

    /**
     * Normalise whatever pgjdbc handed back for a timestamptz column.
     *
     * <p>{@code JdbcTemplate.queryForList} returns the driver's default mapping,
     * which is {@link Timestamp} — not the {@link OffsetDateTime} (or
     * {@link Instant}) the caller expects. Accepting all three keeps this
     * working if the driver version or the query shape ever changes.
     */
    private static Instant toInstant(Object value) {
        if (value == null) {
            return null;
        }
        if (value instanceof Timestamp ts) {
            return ts.toInstant();
        }
        if (value instanceof OffsetDateTime odt) {
            return odt.toInstant();
        }
        if (value instanceof Instant instant) {
            return instant;
        }
        if (value instanceof java.time.LocalDateTime ldt) {
            return ldt.toInstant(ZoneOffset.UTC);
        }
        throw new IllegalStateException(
                "Unexpected timestamp type from JDBC: " + value.getClass().getName());
    }
}
