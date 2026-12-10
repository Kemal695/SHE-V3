package et.she.v3.entitlement;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.errors.SheException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Plan catalogue management: list, draft, edit, publish, apply, deprecate.
 *
 * <p>Started as PR 1.1 of the implementation guide (publishing only). Without
 * publishing, the seeded BASIC / STANDARD / PREMIUM versions stay DRAFT forever
 * and a <b>paid subscription grants nothing</b>: the engine only reads versions
 * with {@code published_at} set, so it falls back to Free. Found on 2026-11-29
 * while checking whether payments reach entitlements — the payment bridge was
 * working and the customer still saw Free, because the plan they paid for had
 * never been published.
 *
 * <p>2026-12-10 — the edit path. Until now the ONLY way to change what a plan
 * offers was to hand-write a SQL migration: {@code plan_versions} rows entered
 * the database exclusively through V46/V47/V49. That is correct for a seed and
 * hopeless as an operating procedure ("we want Free to have 8 devices" should
 * not require a developer). The flow added here is the one the schema was built
 * for (D-05/D-06, append-only history):
 *
 * <ol>
 *   <li><b>Create a draft</b> — clones the newest version's entitlements so the
 *       operator edits a diff, not 50 keys from memory. One unpublished draft
 *       per plan; version numbers are handed out by the service.</li>
 *   <li><b>Edit the draft</b> — entitlements (validated against the catalog,
 *       D-17/D-14), changelog, prices. Published versions are immutable: 409.</li>
 *   <li><b>Publish</b> — unchanged semantics: price required unless
 *       custom-pricing, one-way, stamps {@code published_at/by}. New customers
 *       and renewals resolve to it immediately; existing subscribers stay
 *       pinned to their version (snapshot isolation).</li>
 *   <li><b>Apply to subscribers</b> (optional) — the explicit migration V47 did
 *       with an UPDATE statement, now a guarded admin action. BREAKING versions
 *       require {@code confirmBreaking}: the default is to grandfather, because
 *       a version that takes something away must never silently reach a paying
 *       customer mid-cycle.</li>
 *   <li><b>Deprecate</b> — hides the plan from checkout (D-19: existing
 *       subscribers keep their entitlements). The Free tier cannot be
 *       deprecated; it is the fallback every customer resolves to.</li>
 * </ol>
 */
@Service
public class PlanPublishService {

    private final JdbcTemplate jdbc;
    private final ObjectMapper json;

    public PlanPublishService(JdbcTemplate jdbc, ObjectMapper json) {
        this.jdbc = jdbc;
        this.json = json;
    }

    // ───────────────────────────────────────────────────────────────────────────

    public record PlanView(String id, String tier, String name, String status,
                           boolean customPricing, String legacyPlan,
                           int version, String changeType, BigDecimal priceEtb,
                           BigDecimal priceEtbAnnual,
                           boolean published, OffsetDateTime publishedAt,
                           int entitlementCount, long subscribers) {}

    @Transactional(readOnly = true)
    public List<PlanView> list() {
        return jdbc.query("""
                SELECT p.id, p.tier, p.name, p.status, p.custom_pricing, p.legacy_plan,
                       v.version, v.change_type, v.price_etb, v.price_etb_annual,
                       v.published_at,
                       (v.published_at IS NOT NULL) AS published,
                       (SELECT count(*) FROM jsonb_object_keys(v.entitlements)) AS ent_count,
                       (SELECT count(*) FROM subscriptions s
                         WHERE s.plan = p.legacy_plan) AS subscribers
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
                        rs.getInt("ent_count"),
                        rs.getLong("subscribers")));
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

    // ───────────────────────────────────────────────────────────────────────────
    // Version editing (2026-12-10): draft → edit → publish → apply
    // ───────────────────────────────────────────────────────────────────────────

    /** Full detail of one version — the shape the console editor needs. */
    public record VersionDetail(String planId, String planName, String planStatus,
                                boolean customPricing, String legacyPlan,
                                int version, String changeType, String changelog,
                                Map<String, Object> entitlements,
                                BigDecimal priceEtb, BigDecimal priceEtbAnnual,
                                boolean published, OffsetDateTime publishedAt,
                                long subscribersOnThisVersion) {}

    @Transactional(readOnly = true)
    public VersionDetail versionDetail(String planId, int version) {
        requirePlan(planId);
        List<Map<String, Object>> rows = jdbc.queryForList("""
                SELECT p.name, p.status, p.custom_pricing, p.legacy_plan,
                       v.change_type, v.changelog, v.entitlements::text AS ents,
                       v.price_etb, v.price_etb_annual, v.published_at,
                       (SELECT count(*) FROM subscriptions s
                         WHERE s.plan = p.legacy_plan AND s.plan_version = v.version
                       ) AS subs
                  FROM plans p
                  JOIN plan_versions v ON v.plan_id = p.id
                 WHERE p.id = ? AND v.version = ?
                """, planId, version);
        if (rows.isEmpty()) {
            throw new SheException("NOT_FOUND",
                    "Plan " + planId + " has no version " + version, 404);
        }
        Map<String, Object> r = rows.get(0);
        OffsetDateTime publishedAt = r.get("published_at") instanceof OffsetDateTime odt
                ? odt : null;
        return new VersionDetail(
                planId,
                (String) r.get("name"),
                (String) r.get("status"),
                Boolean.TRUE.equals(r.get("custom_pricing")),
                (String) r.get("legacy_plan"),
                version,
                (String) r.get("change_type"),
                (String) r.get("changelog"),
                parseEntitlements(String.valueOf(r.get("ents"))),
                r.get("price_etb") instanceof BigDecimal bd ? bd : null,
                r.get("price_etb_annual") instanceof BigDecimal bd2 ? bd2 : null,
                publishedAt != null,
                publishedAt,
                r.get("subs") instanceof Number n ? n.longValue() : 0L);
    }

    /** How many subscriptions sit on each version — the apply-impact preview. */
    @Transactional(readOnly = true)
    public Map<String, Object> subscribers(String planId) {
        Map<String, Object> plan = requirePlan(planId);
        Object legacy = plan.get("legacy_plan");
        List<Map<String, Object>> byVersion = legacy == null ? List.of() : jdbc.queryForList("""
                SELECT plan_version AS version, status, count(*) AS count
                  FROM subscriptions
                 WHERE plan = ?
                 GROUP BY plan_version, status
                 ORDER BY plan_version DESC
                """, legacy).stream().map(r -> {
            Map<String, Object> row = new LinkedHashMap<String, Object>();
            row.put("version", ((Number) r.get("version")).intValue());
            row.put("status", r.get("status"));
            row.put("count", ((Number) r.get("count")).longValue());
            return row;
        }).toList();
        long total = byVersion.stream().mapToLong(r -> (Long) r.get("count")).sum();
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("planId", planId);
        out.put("legacyPlan", legacy);
        out.put("total", total);
        out.put("byVersion", byVersion);
        return out;
    }

    public record CreateVersionRequest(String changeType, String changelog,
                                       Map<String, Object> entitlements,
                                       BigDecimal priceEtb, BigDecimal priceEtbAnnual) {}

    /**
     * Create the next version as a DRAFT, cloning the newest version's
     * entitlements when none are supplied — the operator then edits a diff
     * instead of retyping 50 keys.
     */
    @Transactional
    public VersionDetail createDraftVersion(String planId, CreateVersionRequest req) {
        Map<String, Object> plan = requirePlan(planId);

        Integer max = jdbc.queryForObject(
                "SELECT max(version) FROM plan_versions WHERE plan_id = ?", Integer.class, planId);
        int next = (max == null ? 0 : max) + 1;

        if (max != null) {
            Integer openDrafts = jdbc.queryForObject("""
                    SELECT count(*) FROM plan_versions
                     WHERE plan_id = ? AND published_at IS NULL
                    """, Integer.class, planId);
            if (openDrafts != null && openDrafts > 0) {
                throw new SheException("DRAFT_EXISTS",
                        "Plan " + planId + " already has an unpublished draft — finish it "
                                + "(publish or delete it) before starting another", 409);
            }
        }

        String changeType = normaliseChangeType(req == null ? null : req.changeType());
        String changelog = defaultChangelog(req == null ? null : req.changelog(), max);

        // Entitlements: explicit, or cloned from the newest version.
        Map<String, EntitlementValue> ents;
        if (req != null && req.entitlements() != null && !req.entitlements().isEmpty()) {
            ents = validateEntitlements(req.entitlements());
        } else if (max != null) {
            List<String> cloned = jdbc.queryForList("""
                    SELECT v.entitlements::text FROM plan_versions v
                     WHERE v.plan_id = ? ORDER BY v.version DESC LIMIT 1
                    """, String.class, planId);
            if (cloned.isEmpty() || cloned.get(0) == null || cloned.get(0).isBlank()) {
                throw bad("plan " + planId + " has no version to clone entitlements from — "
                        + "send an explicit entitlements map");
            }
            ents = toTyped(parseEntitlements(cloned.get(0)));
        } else {
            throw bad("plan " + planId + " has no versions — send an explicit entitlements map");
        }

        jdbc.update("""
                INSERT INTO plan_versions
                    (plan_id, version, change_type, changelog, entitlements,
                     price_etb, price_etb_annual)
                VALUES (?, ?, ?, ?, ?::jsonb, ?, ?)
                """,
                planId, next, changeType, changelog, toJson(ents),
                req == null ? null : req.priceEtb(),
                req == null ? null : req.priceEtbAnnual());

        return versionDetail(planId, next);
    }

    public record UpdateVersionRequest(String changeType, String changelog,
                                       Map<String, Object> entitlements,
                                       BigDecimal priceEtb, BigDecimal priceEtbAnnual) {}

    /** Edit a DRAFT. Published versions are history: refuse with 409. */
    @Transactional
    public VersionDetail updateDraftVersion(String planId, int version,
                                            UpdateVersionRequest req) {
        requireVersion(planId, version, /* mustBeDraft = */ true);

        if (req != null) {
            if (req.changeType() != null) {
                jdbc.update("UPDATE plan_versions SET change_type = ? "
                        + "WHERE plan_id = ? AND version = ?",
                        normaliseChangeType(req.changeType()), planId, version);
            }
            if (req.changelog() != null && !req.changelog().isBlank()) {
                jdbc.update("UPDATE plan_versions SET changelog = ? "
                        + "WHERE plan_id = ? AND version = ?",
                        req.changelog().trim(), planId, version);
            }
            if (req.entitlements() != null && !req.entitlements().isEmpty()) {
                jdbc.update("UPDATE plan_versions SET entitlements = ?::jsonb "
                        + "WHERE plan_id = ? AND version = ?",
                        toJson(validateEntitlements(req.entitlements())), planId, version);
            }
            if (req.priceEtb() != null) {
                jdbc.update("UPDATE plan_versions SET price_etb = ? "
                        + "WHERE plan_id = ? AND version = ?",
                        req.priceEtb(), planId, version);
            }
            if (req.priceEtbAnnual() != null) {
                jdbc.update("UPDATE plan_versions SET price_etb_annual = ? "
                        + "WHERE plan_id = ? AND version = ?",
                        req.priceEtbAnnual(), planId, version);
            }
        }
        return versionDetail(planId, version);
    }

    /**
     * Delete an abandoned draft. Published versions can never be deleted — the
     * history is the audit trail (D-06), and a subscription may still be pinned
     * to it.
     */
    @Transactional
    public Map<String, Object> deleteDraftVersion(String planId, int version) {
        requireVersion(planId, version, /* mustBeDraft = */ true);
        jdbc.update("DELETE FROM plan_versions WHERE plan_id = ? AND version = ?",
                planId, version);
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("planId", planId);
        out.put("version", version);
        out.put("deleted", true);
        return out;
    }

    public record ApplyRequest(Boolean confirmBreaking) {}

    /**
     * Move every subscriber of this plan pinned to an OLDER version onto this
     * one — the migration V47 performed with a hand-written UPDATE, now an
     * explicit, guarded admin action.
     *
     * <p>Publishing alone never touches existing subscribers (snapshot
     * isolation): they keep their pinned version until renewal re-pins them to
     * the newest published one. When a change should reach everyone NOW —
     * "Free gets 8 devices tonight" — this is the lever.
     *
     * <p>A BREAKING version (one that removes or reduces anything) must be
     * confirmed explicitly: grandfathering is the safe default for paying
     * customers mid-cycle.
     */
    @Transactional
    public Map<String, Object> applyToSubscribers(String planId, int version,
                                                  ApplyRequest req) {
        Map<String, Object> plan = requirePlan(planId);
        Map<String, Object> row = requireVersion(planId, version, /* mustBeDraft = */ false);
        if (row.get("published_at") == null) {
            throw new SheException("NOT_PUBLISHED",
                    "Version " + version + " of " + planId
                            + " is a draft — publish it before applying it to subscribers", 409);
        }
        if ("BREAKING".equals(row.get("change_type"))
                && (req == null || !Boolean.TRUE.equals(req.confirmBreaking()))) {
            throw new SheException("BREAKING_CONFIRM_REQUIRED",
                    "Version " + version + " of " + planId + " is BREAKING (it removes or "
                            + "reduces benefits). Re-send with confirmBreaking: true to move "
                            + "existing subscribers onto it.", 422);
        }

        Object legacy = plan.get("legacy_plan");
        int migrated = legacy == null ? 0 : jdbc.update("""
                UPDATE subscriptions
                   SET plan_version = ?, updated_at = now()
                 WHERE plan = ? AND plan_version < ?
                """, version, legacy, version);

        Map<String, Object> out = new LinkedHashMap<>();
        out.put("planId", planId);
        out.put("version", version);
        out.put("migrated", migrated);
        return out;
    }

    /**
     * Hide the plan from checkout (D-19). Existing subscribers keep their
     * entitlements — deprecating is "stop selling", never "cut people off".
     * The Free tier cannot be deprecated: it is the fallback every customer
     * resolves to when there is no paying subscription.
     */
    @Transactional
    public Map<String, Object> deprecate(String planId) {
        Map<String, Object> plan = requirePlan(planId);
        if ("FREE".equals(plan.get("tier"))) {
            throw bad("the Free tier cannot be deprecated — it is the fallback "
                    + "for every customer without a paying subscription");
        }
        return setStatus(planId, "DEPRECATED");
    }

    /** Put a deprecated plan back on sale. */
    @Transactional
    public Map<String, Object> restore(String planId) {
        requirePlan(planId);
        return setStatus(planId, "ACTIVE");
    }

    private Map<String, Object> setStatus(String planId, String status) {
        jdbc.update("UPDATE plans SET status = ?, updated_at = now() WHERE id = ?",
                status, planId);
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("planId", planId);
        out.put("status", status);
        return out;
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Validation + helpers
    // ───────────────────────────────────────────────────────────────────────────

    /** JSONB → plain map of scalars (what the console sent, mirrored back). */
    private Map<String, Object> parseEntitlements(String raw) {
        try {
            Map<String, Object> out = new LinkedHashMap<>();
            json.readTree(raw).fields().forEachRemaining(e ->
                    out.put(e.getKey(), scalar(e.getValue())));
            return out;
        } catch (Exception e) {
            throw new IllegalStateException("Cannot parse entitlements JSON", e);
        }
    }

    private static Object scalar(com.fasterxml.jackson.databind.JsonNode v) {
        if (v.isBoolean()) return v.asBoolean();
        if (v.isNumber()) return v.asInt();
        return null;
    }

    private Map<String, EntitlementValue> toTyped(Map<String, Object> raw) {
        Map<String, EntitlementValue> out = new LinkedHashMap<>();
        raw.forEach((k, v) -> {
            if (v instanceof Boolean b) out.put(k, EntitlementValue.flag(b));
            else if (v instanceof Number n) out.put(k, EntitlementValue.num(n.intValue()));
        });
        return out;
    }

    private String toJson(Map<String, EntitlementValue> pkg) {
        Map<String, Object> out = new LinkedHashMap<>();
        pkg.forEach((k, v) -> out.put(k,
                v instanceof EntitlementValue.Num n ? n.value()
                        : v instanceof EntitlementValue.Flag f ? f.value() : null));
        try {
            return json.writeValueAsString(out);
        } catch (Exception e) {
            throw new IllegalStateException("Cannot serialise entitlements", e);
        }
    }

    /**
     * D-17 (unknown key → 422) and D-14 (typed absolute values), the same
     * contract as campaign packages — a plan baseline must never carry a key
     * the engine does not know or a value of the wrong type.
     */
    private Map<String, EntitlementValue> validateEntitlements(Map<String, Object> raw) {
        if (raw == null || raw.isEmpty()) {
            throw bad("entitlements must contain at least one key");
        }
        Map<String, EntitlementValue> out = new LinkedHashMap<>();
        for (Map.Entry<String, Object> e : raw.entrySet()) {
            EntitlementCatalog.Key key;
            try {
                key = EntitlementCatalog.require(e.getKey());
            } catch (IllegalArgumentException unknownKey) {
                throw bad("unknown entitlement key '" + e.getKey() + "'");
            }
            EntitlementValue value = switch (key.type()) {
                case NUMBER -> {
                    if (!(e.getValue() instanceof Number n)) {
                        throw bad("'" + e.getKey() + "' expects a number (use -1 for unlimited)");
                    }
                    int v = n.intValue();
                    if (v < -1) throw bad("'" + e.getKey() + "' must be >= -1 (-1 = unlimited)");
                    yield EntitlementValue.num(v);
                }
                case BOOLEAN -> {
                    if (!(e.getValue() instanceof Boolean b)) {
                        throw bad("'" + e.getKey() + "' expects true or false");
                    }
                    yield EntitlementValue.flag(b);
                }
            };
            out.put(key.name(), value);
        }
        return out;
    }

    private static String normaliseChangeType(String changeType) {
        String t = changeType == null ? "" : changeType.trim().toUpperCase();
        if (!t.equals("ADDITIVE") && !t.equals("BREAKING")) {
            throw bad("changeType must be ADDITIVE or BREAKING (BREAKING = removes or "
                    + "reduces a benefit; existing subscribers are grandfathered by default)");
        }
        return t;
    }

    private static String defaultChangelog(String changelog, Integer clonedFrom) {
        if (changelog != null && !changelog.trim().isEmpty()) {
            return changelog.trim();
        }
        return clonedFrom == null
                ? "Initial draft"
                : "Draft prepared from v" + clonedFrom;
    }

    private Map<String, Object> requirePlan(String planId) {
        try {
            return jdbc.queryForMap(
                    "SELECT id, tier, name, status, custom_pricing, legacy_plan "
                            + "FROM plans WHERE id = ?", planId);
        } catch (org.springframework.dao.EmptyResultDataAccessException e) {
            throw new SheException("NOT_FOUND", "No plan " + planId, 404);
        }
    }

    /**
     * Fetch one version row; when {@code mustBeDraft} and the version is already
     * published, refuse — published history is immutable.
     */
    private Map<String, Object> requireVersion(String planId, int version, boolean mustBeDraft) {
        List<Map<String, Object>> rows = jdbc.queryForList("""
                SELECT version, change_type, changelog, price_etb, published_at
                  FROM plan_versions WHERE plan_id = ? AND version = ?
                """, planId, version);
        if (rows.isEmpty()) {
            throw new SheException("NOT_FOUND",
                    "Plan " + planId + " has no version " + version, 404);
        }
        if (mustBeDraft && rows.get(0).get("published_at") != null) {
            throw new SheException("PUBLISHED_IMMUTABLE",
                    "Version " + version + " of " + planId + " is already published — "
                            + "published history cannot be edited. Create a new version instead.",
                    409);
        }
        return rows.get(0);
    }

    private static SheException bad(String msg) {
        return new SheException("VALIDATION_FAILED", msg, 422);
    }
}
