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
     * The tiers a customer can actually choose — customer-facing shape.
     *
     * <p>Only published versions, because an unpublished plan cannot be sold. The
     * {@code highlights} are DERIVED from the entitlements rather than written by
     * hand, so the app's plan cards cannot drift from what the tier actually
     * grants (the old payment screen hardcoded "150 ETB" and "5 devices").
     */
    @Transactional(readOnly = true)
    public java.util.List<java.util.Map<String, Object>> sellablePlans() {
        return jdbc.query("""
                SELECT p.id, p.tier, p.name, p.custom_pricing, p.legacy_plan,
                       v.version, v.price_etb, v.price_etb_annual, v.entitlements
                  FROM plans p
                  JOIN plan_versions v ON v.plan_id = p.id
                 WHERE v.published_at IS NOT NULL
                   AND p.status = 'ACTIVE'
                   -- one row per plan: the newest published version. plan_free has
                   -- both v1 and v2 published (append-only), and listing both made
                   -- "Free" appear twice with different automation counts.
                   AND v.version = (SELECT max(v2.version) FROM plan_versions v2
                                     WHERE v2.plan_id = p.id AND v2.published_at IS NOT NULL)
                   -- only tiers that can actually be bought: a plan with no
                   -- legacy_plan cannot be resolved by checkout.
                   AND p.legacy_plan IS NOT NULL
                 ORDER BY v.price_etb NULLS LAST, p.id
                """, (rs, i) -> {
            com.fasterxml.jackson.databind.JsonNode ent;
            try {
                ent = new com.fasterxml.jackson.databind.ObjectMapper()
                        .readTree(rs.getString("entitlements"));
            } catch (Exception e) {
                ent = null;
            }

            java.util.List<String> highlights = new java.util.ArrayList<>();
            addHighlight(highlights, ent, "devices.total", "devices");
            addHighlight(highlights, ent, "automations.max_rules", "automations");
            addHighlight(highlights, ent, "scenes.max_scenes", "scenes");
            addHighlight(highlights, ent, "members.max_members", "members");
            if (ent != null && ent.path("voice.custom_commands").asBoolean(false)) {
                highlights.add("Custom voice commands");
            }
            if (ent != null && ent.path("voice.secret_commands").asBoolean(false)) {
                highlights.add("Secret voice commands");
            }
            if (ent != null && ent.path("analytics.advanced").asBoolean(false)) {
                highlights.add("Advanced analytics");
            }
            if (ent != null && ent.path("support.priority").asBoolean(false)) {
                highlights.add("Priority support");
            }

            java.util.Map<String, Object> row = new LinkedHashMap<>();
            row.put("planId", rs.getString("id"));
            row.put("code", rs.getString("legacy_plan"));
            row.put("name", rs.getString("name"));
            row.put("tier", rs.getString("tier"));
            row.put("version", rs.getInt("version"));
            row.put("monthly", rs.getBigDecimal("price_etb"));
            row.put("annual", rs.getBigDecimal("price_etb_annual"));
            row.put("customPricing", rs.getBoolean("custom_pricing"));
            row.put("highlights", highlights);
            return row;
        });
    }

    /** "-1" renders as "Unlimited"; a missing key simply contributes nothing. */
    private static void addHighlight(java.util.List<String> out,
                                     com.fasterxml.jackson.databind.JsonNode ent,
                                     String key, String label) {
        if (ent == null || !ent.has(key)) {
            return;
        }
        int v = ent.path(key).asInt();
        out.add(v == -1 ? "Unlimited " + label : v + " " + label);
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
