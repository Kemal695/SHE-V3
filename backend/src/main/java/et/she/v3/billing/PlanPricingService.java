package et.she.v3.billing;

import et.she.v3.errors.SheException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;

import java.math.BigDecimal;
import java.util.List;
import java.util.Map;
import java.util.Optional;

/**
 * The one place that turns a legacy plan name into money (B-04, Wave 1).
 *
 * <p>Three classes used to carry their own hardcoded price maps —
 * {@code BillingService} (B2C_PREMIUM=150), {@code AdminBillingController}
 * (150) and {@code TenantScopedAdminController} (150) — while the published
 * plan matrix said 400/700/900. Checkout charged the published price and MRR
 * reporting counted the stale one, so the numbers agreed nowhere: the admin
 * console under-reported MRR by ~4x and B2B invoices billed a price nobody
 * had agreed to since the plan matrix landed.
 *
 * <p>Every caller now asks this service, which reads the newest PUBLISHED
 * {@code plan_versions} row via {@code plans.legacy_plan} — the same source
 * checkout charges. A plan with no published price (custom B2B pricing, or a
 * DRAFT tier) yields {@link Optional#empty()}: callers decide whether that
 * means "cannot sell" (checkout) or "contributes 0 to MRR" (reporting).
 *
 * <p>Deliberately not cached: these are admin screens and a monthly invoice
 * job, not the hot path. If profiling later demands a cache, cache here —
 * one place to invalidate, not three.
 */
@Service
public class PlanPricingService {

    private static final Logger log = LoggerFactory.getLogger(PlanPricingService.class);

    private final JdbcTemplate jdbc;

    public PlanPricingService(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /** What a plan is currently sold at, from its newest published version. */
    public record PublishedPrice(int version, BigDecimal monthly, BigDecimal annual) {}

    /**
     * The newest PUBLISHED version of the plan a legacy name maps to.
     * DRAFT versions are invisible by design — a DRAFT price is not a price.
     */
    public Optional<PublishedPrice> publishedPrice(String legacyPlan) {
        if (legacyPlan == null || legacyPlan.isBlank()) {
            return Optional.empty();
        }
        List<Map<String, Object>> rows = jdbc.queryForList("""
                SELECT v.version, v.price_etb, v.price_etb_annual
                  FROM plans p
                  JOIN plan_versions v ON v.plan_id = p.id
                 WHERE p.legacy_plan = ? AND v.published_at IS NOT NULL
                 ORDER BY v.version DESC
                 LIMIT 1
                """, legacyPlan);

        if (rows.isEmpty()) {
            return Optional.empty();
        }
        Map<String, Object> r = rows.get(0);
        int version = r.get("version") == null ? 1 : ((Number) r.get("version")).intValue();
        BigDecimal monthly = toBigDecimal(r.get("price_etb"));
        BigDecimal annual = toBigDecimal(r.get("price_etb_annual"));
        return Optional.of(new PublishedPrice(version, monthly, annual));
    }

    /**
     * The sellable price of a plan for one billing cycle. Throws — never
     * returns null — because a checkout that cannot resolve a price must not
     * fall back to a constant; that is how the 150-vs-900 gap happened.
     *
     * @param legacyPlan the plans.legacy_plan value being bought
     * @param cycle      MONTHLY (price_etb) | ANNUAL (price_etb_annual)
     */
    public BigDecimal sellablePrice(String legacyPlan, String cycle) {
        String c = (cycle == null || cycle.isBlank()) ? "MONTHLY" : cycle.trim().toUpperCase();
        if (!"MONTHLY".equals(c) && !"ANNUAL".equals(c)) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "billing_cycle must be MONTHLY or ANNUAL", 400);
        }

        PublishedPrice p = publishedPrice(legacyPlan).orElseThrow(() ->
                new SheException("PAYMENT_PLAN_INVALID",
                        "No published plan for " + legacyPlan + " — it cannot be sold yet", 400));

        BigDecimal price = "ANNUAL".equals(c) ? p.annual() : p.monthly();
        if (price == null) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "ANNUAL".equals(c)
                            ? legacyPlan + " is not sold annually"
                            : legacyPlan + " has no published price (custom pricing?)", 400);
        }
        if (price.compareTo(BigDecimal.ZERO) <= 0) {
            throw new SheException("PAYMENT_PLAN_INVALID",
                    "Cannot initiate payment for " + legacyPlan, 400);
        }
        return price;
    }

    /**
     * The monthly price for MRR and B2B invoicing. Empty when the plan is
     * custom-priced (published with a NULL price — the documented Business
     * model) or not published at all. Callers must treat empty as "no list
     * price", NOT as free.
     */
    public Optional<BigDecimal> monthlyPrice(String legacyPlan) {
        return publishedPrice(legacyPlan)
                .map(PublishedPrice::monthly)
                .filter(p -> p.compareTo(BigDecimal.ZERO) > 0);
    }

    private static BigDecimal toBigDecimal(Object raw) {
        if (raw == null) return null;
        if (raw instanceof BigDecimal bd) return bd;
        if (raw instanceof Number n) return BigDecimal.valueOf(n.doubleValue());
        try {
            return new BigDecimal(raw.toString());
        } catch (NumberFormatException e) {
            log.warn("Unparseable price value '{}' in plan_versions", raw);
            return null;
        }
    }
}
