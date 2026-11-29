package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Plan publishing (PR 1.1 of the implementation guide).
 *
 * <p>Without this, the seeded BASIC / STANDARD / PREMIUM versions stay DRAFT
 * forever and a <b>paid subscription grants nothing</b>: the engine only reads
 * versions with {@code published_at} set, so it falls back to Free. Found on
 * 2026-11-29 while checking whether payments reach entitlements — the payment
 * bridge was working and the customer still saw Free, because the plan they paid
 * for had never been published.
 *
 * <p>The rule the package specifies is kept: a version may only be published when
 * {@code price_etb} is set, unless the plan uses custom pricing. That is the whole
 * point of the gate — it stops a tier being sold before anyone decided its price.
 */
@Service
public class PlanPublishService {

    private final JdbcTemplate jdbc;

    public PlanPublishService(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    // ───────────────────────────────────────────────────────────────────────────

    public record PlanView(String id, String tier, String name, String status,
                           boolean customPricing, String legacyPlan,
                           int version, String changeType, BigDecimal priceEtb,
                           BigDecimal priceEtbAnnual,
                           boolean published, OffsetDateTime publishedAt,
                           int entitlementCount) {}

    @Transactional(readOnly = true)
    public List<PlanView> list() {
        return jdbc.query("""
                SELECT p.id, p.tier, p.name, p.status, p.custom_pricing, p.legacy_plan,
                       v.version, v.change_type, v.price_etb, v.price_etb_annual,
                       v.published_at,
                       (v.published_at IS NOT NULL) AS published,
                       (SELECT count(*) FROM jsonb_object_keys(v.entitlements)) AS ent_count
                  FROM plans p
                  JOIN plan_versions v ON v.plan_id = p.id
                 ORDER BY p.id, v.version DESC
                """, (rs, i) -> new PlanView(
                        rs.getString("id"),
                        rs.getString("tier"),
                        rs.getString("name"),
                        rs.getString("status"),
                        rs.getBoolean("custom_pricing"),
                        rs.getString("legacy_plan"),
                        rs.getInt("version"),
                        rs.getString("change_type"),
                        rs.getBigDecimal("price_etb"),
                        rs.getBigDecimal("price_etb_annual"),
                        rs.getBoolean("published"),
                        rs.getObject("published_at", OffsetDateTime.class),
                        rs.getInt("ent_count")));
    }

    /**
     * Publish a version. {@code version} defaults to the highest one; {@code priceEtb}
     * is optional only for plans with custom pricing.
     */
    @Transactional
    public Map<String, Object> publish(String planId, Integer version, BigDecimal priceEtb,
                                       BigDecimal priceEtbAnnual, UUID actor) {
        Map<String, Object> plan;
        try {
            plan = jdbc.queryForMap(
                    "SELECT custom_pricing, status FROM plans WHERE id = ?", planId);
        } catch (org.springframework.dao.EmptyResultDataAccessException e) {
            throw new SheException("NOT_FOUND", "No plan " + planId, 404);
        }
        boolean customPricing = Boolean.TRUE.equals(plan.get("custom_pricing"));

        int target = version != null ? version : jdbc.queryForObject(
                "SELECT COALESCE(max(version), 0) FROM plan_versions WHERE plan_id = ?",
                Integer.class, planId);
        if (target == 0) {
            throw new SheException("NOT_FOUND", "No versions for plan " + planId, 404);
        }

        List<Map<String, Object>> rows = jdbc.queryForList("""
                SELECT price_etb, published_at FROM plan_versions
                 WHERE plan_id = ? AND version = ?
                """, planId, target);
        if (rows.isEmpty()) {
            throw new SheException("NOT_FOUND",
                    "Plan " + planId + " has no version " + target, 404);
        }
        if (rows.get(0).get("published_at") != null) {
            throw new SheException("CONFLICT_STATE",
                    "Version " + target + " of " + planId + " is already published", 409);
        }

        // The package's rule: no price, no publication — unless pricing is custom.
        BigDecimal effectivePrice = priceEtb;
        if (effectivePrice == null) {
            Object existing = rows.get(0).get("price_etb");
            effectivePrice = existing == null ? null : (BigDecimal) existing;
        }
        if (effectivePrice == null && !customPricing) {
            throw new SheException("PRICE_REQUIRED",
                    "priceEtb must be set before publishing " + planId
                            + " (this plan does not use custom pricing)", 422);
        }

        // Annual is optional: a plan may be monthly-only. When omitted it stays
        // NULL, which the console reads as "annual billing not offered".
        jdbc.update("""
                UPDATE plan_versions
                   SET price_etb = COALESCE(?, price_etb),
                       price_etb_annual = COALESCE(?, price_etb_annual),
                       published_at = ?,
                       published_by = ?
                 WHERE plan_id = ? AND version = ?
                """,
                effectivePrice,
                priceEtbAnnual,
                OffsetDateTime.now(ZoneOffset.UTC),
                actor,
                planId, target);

        // The plan must be ACTIVE for new subscribers to resolve to it.
        jdbc.update("UPDATE plans SET status = 'ACTIVE' WHERE id = ? AND status = 'DRAFT'", planId);

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("planId", planId);
        out.put("version", target);
        out.put("priceEtb", effectivePrice);
        out.put("priceEtbAnnual", priceEtbAnnual);
        out.put("published", true);
        return out;
    }
}
