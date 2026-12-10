package et.she.v3.entitlement;

import com.fasterxml.jackson.databind.JsonNode;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.security.TenantContextInterceptor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.math.BigDecimal;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Loads the four layers from the database, hands them to the pure
 * {@link EntitlementEngine}, and answers the two questions the rest of the
 * platform asks:
 *
 * <ul>
 *   <li>"may this customer do X?" — {@link #check}</li>
 *   <li>"what can this customer do?" — {@link #evaluate} / {@link #me}</li>
 * </ul>
 *
 * <p>Every method is {@code @Transactional(readOnly = true)} for a reason that is
 * not decorative: the entitlement tables are row-level secured, and
 * {@link TenantContextInterceptor#setRlsGucs} issues {@code SET LOCAL}, which
 * Postgres discards outside a transaction. Without the boundary the reads return
 * zero rows and every customer would silently look like Free.
 */
@Service
public class EntitlementService {

    /** Fallback plan id — the baseline for absent/expired/past-grace subscriptions. */
    private static final String FREE_PLAN_ID = "plan_free";

    private final JdbcTemplate jdbc;
    private final UsageResolver usage;
    private final TenantContextInterceptor tenantContext;
    private final ObjectMapper json;

    public EntitlementService(JdbcTemplate jdbc,
                              UsageResolver usage,
                              TenantContextInterceptor tenantContext,
                              ObjectMapper json) {
        this.jdbc = jdbc;
        this.usage = usage;
        this.tenantContext = tenantContext;
        this.json = json;
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Evaluate
    // ───────────────────────────────────────────────────────────────────────────

    @Transactional(readOnly = true)
    public EvaluationResult evaluate(UUID customerUserId) {
        UUID tenantId = tenantOf(customerUserId);
        tenantContext.setRlsGucs(tenantId, false);

        Instant now = Instant.now();
        SubscriptionRow subRow = loadSubscription(customerUserId, tenantId);

        // Plan baseline. With no subscription row the tenant's own plan column is
        // the best evidence of what was bought; the engine still decides whether
        // it applies (status matrix), so this is input, not a decision.
        String planKey = subRow != null && subRow.plan != null ? subRow.plan : tenantPlan(tenantId);
        int version = subRow != null ? subRow.planVersion : 1;

        Map<String, EntitlementValue> planEntitlements = loadPlanEntitlements(planKey, version);
        Map<String, EntitlementValue> freeEntitlements = loadFreeEntitlements();

        SubscriptionSnapshot sub = subRow == null ? null : new SubscriptionSnapshot(
                customerUserId, tenantId, planKey, version,
                parseStatus(subRow.status), toInstant(subRow.periodEnd), toInstant(subRow.graceUntil));

        List<EntitlementOverride> overrides = loadOverrides(customerUserId, tenantId);
        List<EntitlementOverride> customerOverrides = overrides.stream()
                .filter(o -> o.scopeType() == EntitlementOverride.ScopeType.CUSTOMER).toList();
        List<EntitlementOverride> tenantOverrides = overrides.stream()
                .filter(o -> o.scopeType() == EntitlementOverride.ScopeType.TENANT).toList();

        EvaluationInput input = new EvaluationInput(now, customerUserId, sub,
                planEntitlements, freeEntitlements, customerOverrides, tenantOverrides,
                loadEnrollments(customerUserId));

        return EntitlementEngine.evaluate(input);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Tenant-scope evaluation
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Evaluate for a TENANT rather than a customer (06 §4:
     * {@code GET /admin/v1/tenants/{id}/entitlements/explain}).
     *
     * <p>The schema has supported tenant-scope overrides since V46, but nothing
     * ever evaluated them — a tenant override was storable and inert. This is the
     * read path that makes it mean something.
     *
     * <p>Differences from the customer path, all deliberate:
     * <ul>
     *   <li>Baseline comes from {@code tenants.plan}, not a subscription row —
     *       B2B tenancies are provisioned, not subscribed per-user.</li>
     *   <li>{@code tenants.status} drives the state machine: TRIAL/ACTIVE keep the
     *       plan, SUSPENDED/TERMINATED fall to Free. A suspended tenant keeping
     *       its entitlements would be the wrong way round.</li>
     *   <li>No campaigns: enrollments are per-customer by design (D-06), so there
     *       is nothing tenant-scoped to apply.</li>
     * </ul>
     */
    @Transactional(readOnly = true)
    public EvaluationResult evaluateForTenant(UUID tenantId) {
        tenantContext.setRlsGucs(tenantId, false);

        Map<String, Object> tenant;
        try {
            tenant = jdbc.queryForMap("SELECT plan, status FROM tenants WHERE id = ?", tenantId);
        } catch (org.springframework.dao.EmptyResultDataAccessException e) {
            throw new IllegalArgumentException("No tenant " + tenantId);
        }

        String planKey = tenant.get("plan") == null ? null : String.valueOf(tenant.get("plan"));
        String status = tenant.get("status") == null ? "ACTIVE" : String.valueOf(tenant.get("status"));

        // Suspended or terminated tenants fall to the Free baseline; trial and
        // active keep what they were provisioned with.
        SubscriptionStatus state = switch (status) {
            case "TRIAL", "ACTIVE" -> SubscriptionStatus.ACTIVE;
            default -> SubscriptionStatus.EXPIRED;
        };

        SubscriptionSnapshot sub = new SubscriptionSnapshot(
                null, tenantId, planKey, 1, state, null, null);

        List<EntitlementOverride> overrides = loadOverrides(null, tenantId).stream()
                .filter(o -> o.scopeType() == EntitlementOverride.ScopeType.TENANT)
                .toList();

        return EntitlementEngine.evaluate(new EvaluationInput(
                Instant.now(), null, sub,
                loadPlanEntitlements(planKey, 1), loadFreeEntitlements(),
                List.of(), overrides, List.of()));
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Check (the call every enforcement point makes)
    // ───────────────────────────────────────────────────────────────────────────

    public record CheckResult(boolean allowed,
                              String key,
                              EntitlementValue value,
                              Integer limit,
                              Integer used,
                              String lockedReason,
                              Map<String, String> upsellHint) {}

    /**
     * Numeric quota check. {@code used} defaults to the live count from
     * {@link UsageResolver}; pass it explicitly when the caller already has it
     * (and has taken a lock — see the race-safety note in the design review).
     */
    @Transactional(readOnly = true)
    public CheckResult check(UUID customerUserId, String key, Integer usedOverride) {
        EntitlementCatalog.require(key);
        EvaluationResult result = evaluate(customerUserId);

        EntitlementValue value = result.effective().get(key);

        if (value instanceof EntitlementValue.Flag flag) {
            boolean allowed = flag.value();
            return new CheckResult(allowed, key, value, null, null,
                    allowed ? null : lockedReason(result, key), allowed ? null : upsellHint(key));
        }

        if (!(value instanceof EntitlementValue.Num)) {
            // Unknown key in the effective map: deny, fail closed.
            return new CheckResult(false, key, null, null, null, "PLAN", upsellHint(key));
        }

        int used;
        if (usedOverride != null) {
            used = usedOverride;
        } else {
            try {
                used = usage.currentUsage(customerUserId, key);
            } catch (IllegalArgumentException noCounter) {
                // Fail loudly instead of guessing: a quota key with no customer-wide
                // counter must be checked by the caller, which knows the number
                // (e.g. "this rule has 3 actions" for max_actions_per_rule).
                throw new IllegalArgumentException(
                        "currentUsage is required for entitlement key: " + key);
            }
        }
        EntitlementEngine.LimitCheck check = EntitlementEngine.withinLimit(result, key, used);

        return new CheckResult(check.allowed(), key, value, check.limit(), used,
                check.allowed() ? null : lockedReason(result, key),
                check.allowed() ? null : upsellHint(key));
    }

    private static String lockedReason(EvaluationResult result, String key) {
        KeyLineage lineage = result.lineage().get(key);
        if (lineage != null && lineage.source() == LineageSource.OVERRIDE) {
            return "OVERRIDE";            // a human restricted it on purpose
        }
        EntitlementValue v = result.effective().get(key);
        if (v instanceof EntitlementValue.Flag flag) {
            return flag.value() ? null : "PLAN";   // the tier does not include it
        }
        if (v instanceof EntitlementValue.Num num && num.value() == 0) {
            return "PLAN";                // included, but with an empty quota
        }
        return "LIMIT_REACHED";
    }

    private static Map<String, String> upsellHint(String key) {
        return Map.of("feature", key, "plan", "PREMIUM");
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Customer-facing view
    // ───────────────────────────────────────────────────────────────────────────

    public record MeEntry(String key, EntitlementValue value, Integer used,
                          String unit, String lockedReason, Map<String, String> upsellHint) {}

    /**
     * The COMPLETE catalog for this customer, with live usage where a counter
     * exists.
     *
     * <p>Every catalog key is published, even when the plan does not define it:
     * a boolean the plan omits becomes {@code false} and a number becomes
     * {@code 0}, both locked with reason {@code PLAN}. This is what makes the
     * client-side gate sound. Until 2026-12-10 an omitted key was simply absent
     * from the payload, and the app's advisory check treats an absent key as
     * "the backend has not heard of this feature, let the request through" —
     * so a Free customer could switch on Robi's hands-free wake word, because
     * the Free plan has no {@code voice.wake_word} row and the client read the
     * silence as permission. The server is still the authority; this only makes
     * the answer unambiguous before a request is sent.
     */
    @Transactional(readOnly = true)
    public List<MeEntry> me(UUID customerUserId) {
        return meEntries(evaluate(customerUserId), customerUserId, usage::currentUsage);
    }

    /** Usage lookup, abstracted so the shaping below is testable without a database. */
    @FunctionalInterface
    interface UsageLookup {
        Integer currentUsage(UUID customerId, String key);
    }

    /**
     * The pure shaping behind {@link #me}: every catalog key, in catalog order,
     * with usage where a counter exists and a typed default where the plan says
     * nothing. See {@link #me} for why an absent key must be published rather
     * than omitted.
     */
    static List<MeEntry> meEntries(EvaluationResult result, UUID customerUserId,
                                   UsageLookup lookup) {
        List<MeEntry> out = new ArrayList<>();

        for (EntitlementCatalog.Key catalogKey : EntitlementCatalog.all()) {
            String key = catalogKey.name();
            EntitlementValue v = result.effective().get(key);
            boolean omitted = v == null;
            if (omitted) {
                // The plan (and every layer above it) says nothing about this
                // key. "Not included" is the answer — publish the typed default
                // rather than leaving a hole a client can read as allowed.
                v = catalogKey.type() == EntitlementCatalog.Type.BOOLEAN
                        ? EntitlementValue.flag(false)
                        : EntitlementValue.num(0);
            }
            // An omitted key is locked by the plan itself, not by a quota.
            final String locked = omitted ? "PLAN" : null;

            if (v instanceof EntitlementValue.Num num) {
                Integer used;
                try {
                    used = lookup.currentUsage(customerUserId, key);
                } catch (IllegalArgumentException noCounter) {
                    // A per-object cap (max_actions_per_rule, devices.per_home) or a
                    // retention window (history_days) has no customer-wide counter.
                    // Reporting used=0 would be a lie; reporting "locked" would be
                    // worse, so the quota is published without a usage figure.
                    boolean allowed = num.isUnlimited() || num.value() > 0;
                    out.add(new MeEntry(key, v, null, "count",
                            allowed ? null : (omitted ? locked : lockedReason(result, key)),
                            allowed ? null : upsellHint(key)));
                    continue;
                }
                boolean allowed = num.isUnlimited() || used < num.value();
                out.add(new MeEntry(key, v, used, "count",
                        allowed ? null : (omitted ? locked : lockedReason(result, key)),
                        allowed ? null : upsellHint(key)));
            } else {
                boolean allowed = EntitlementEngine.isAllowed(result, key);
                out.add(new MeEntry(key, v, null, "boolean",
                        allowed ? null : (omitted ? locked : lockedReason(result, key)),
                        allowed ? null : upsellHint(key)));
            }
        }
        return out;
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Active grants (what the customer was given beyond — or had restricted from — the plan)
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * One row per benefit currently lifting or restricting this customer
     * beyond their plan: active customer-scope overrides and active campaign
     * enrollments, with campaign packages exploded per key so a plan card can
     * render "+5 devices · until Jan 5" without re-deriving the merge.
     *
     * <p>Overrides are listed even when they DISABLE something — "support set
     * your automation limit to 0" is information the customer may need. The
     * engine remains the enforcement authority; this is the visibility mirror
     * of the same two tables.
     */
    public record GrantView(String source, String key, String operation, Object value,
                            Instant grantedAt, Instant expiresAt, String reason, String name) {}

    @Transactional(readOnly = true)
    public List<GrantView> activeGrants(UUID customerUserId) {
        UUID tenantId = tenantOf(customerUserId);
        tenantContext.setRlsGucs(tenantId, false);
        Instant now = Instant.now();
        List<GrantView> out = new ArrayList<>();

        // 1. Support overrides on this customer (grants and restrictions alike)
        List<Map<String, Object>> overrides = jdbc.queryForList("""
                SELECT entitlement_key, operation, value, created_at, expires_at, reason
                  FROM entitlement_overrides
                 WHERE scope_type = 'CUSTOMER' AND scope_id = ?
                   AND status = 'ACTIVE'
                   AND (expires_at IS NULL OR expires_at > ?)
                 ORDER BY created_at DESC
                """, customerUserId, OffsetDateTime.ofInstant(now, java.time.ZoneOffset.UTC));
        for (Map<String, Object> r : overrides) {
            out.add(new GrantView("OVERRIDE",
                    (String) r.get("entitlement_key"),
                    (String) r.get("operation"),
                    parseStoredValue(r.get("value")),
                    toInstant(r.get("created_at")),
                    toInstant(r.get("expires_at")),
                    (String) r.get("reason"),
                    null));
        }

        // 2. Campaign giveaways — one row per package key, named after the campaign
        List<Map<String, Object>> enrollments = jdbc.queryForList("""
                SELECT ce.package_snapshot, ce.granted_at, ce.expires_at, pc.name
                  FROM campaign_enrollments ce
                  JOIN promotion_campaigns pc ON pc.id = ce.campaign_id
                 WHERE ce.customer_user_id = ?
                   AND ce.status = 'ACTIVE'
                   AND ce.expires_at > ?
                 ORDER BY ce.granted_at DESC
                """, customerUserId, OffsetDateTime.ofInstant(now, java.time.ZoneOffset.UTC));
        for (Map<String, Object> r : enrollments) {
            Map<String, Object> pkg;
            try {
                pkg = json.readValue(String.valueOf(r.get("package_snapshot")),
                        new com.fasterxml.jackson.core.type.TypeReference<
                                LinkedHashMap<String, Object>>() {});
            } catch (Exception malformedSnapshot) {
                continue;   // one bad row must not take the whole grants read down
            }
            for (Map.Entry<String, Object> e : pkg.entrySet()) {
                out.add(new GrantView("CAMPAIGN", e.getKey(), null, e.getValue(),
                        toInstant(r.get("granted_at")), toInstant(r.get("expires_at")),
                        null, (String) r.get("name")));
            }
        }
        return out;
    }

    /** JSONB scalar from {@code entitlement_overrides.value}: number or boolean. */
    private Object parseStoredValue(Object raw) {
        if (raw == null) return null;
        try {
            return json.readValue(String.valueOf(raw), Object.class);
        } catch (Exception e) {
            return null;
        }
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Plan view (what the customer is on — the /me companion to the key list)
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * The customer's plan, resolved exactly the way the engine resolves it.
     *
     * <p>Added for SEC-06 closure (product decision 2026-12-04): with enforcement
     * on, "what plan am I on?" must be answerable from the same source of truth
     * that denies the request — not from a second code path that can disagree.
     * {@code effectiveTier} applies the same status matrix as
     * {@link EntitlementEngine#resolveBaseline}: a PAST_DUE subscription past
     * grace evaluates as FREE even though the row still names the paid plan.
     *
     * @param planId           catalog id, e.g. {@code plan_premium}
     * @param tier             {@code FREE | BASIC | STANDARD | PREMIUM | BUSINESS}
     * @param name             display name, e.g. {@code Premium}
     * @param legacyPlan       the {@code subscriptions.plan} value, e.g. {@code B2C_PREMIUM}
     * @param source           {@code SUBSCRIPTION | TENANT | FREE_FALLBACK}
     * @param status           raw subscription status, null when no row exists
     * @param periodEnd        paid-through date, null when no row / non-recurring
     * @param graceUntil       dunning grace deadline, null when not in dunning
     * @param priceEtb         monthly price of the resolved published version
     * @param priceEtbAnnual   annual price, null when annual billing is not offered
     * @param effectiveTier    what the engine applies right now — the honest answer
     */
    public record PlanView(
            String planId,
            String tier,
            String name,
            String legacyPlan,
            String source,
            String status,
            Instant periodEnd,
            Instant graceUntil,
            BigDecimal priceEtb,
            BigDecimal priceEtbAnnual,
            String effectiveTier) {}

    @Transactional(readOnly = true)
    public PlanView planOf(UUID customerUserId) {
        UUID tenantId = tenantOf(customerUserId);
        tenantContext.setRlsGucs(tenantId, false);

        SubscriptionRow subRow = loadSubscription(customerUserId, tenantId);

        // No row at all: the engine's baseline is Free (D-26), whatever the
        // tenants.plan column says — report Free, not a plan that is not applied.
        if (subRow == null) {
            return freeView("FREE_FALLBACK", null, null, null);
        }

        String legacyPlan = subRow.plan != null ? subRow.plan : tenantPlan(tenantId);
        String source = subRow.customerUserId == null ? "TENANT" : "SUBSCRIPTION";
        if (legacyPlan == null || legacyPlan.isBlank()) {
            return freeView(source, subRow.status,
                    toInstant(subRow.periodEnd), toInstant(subRow.graceUntil));
        }

        PlanRow row = loadPlanRow(legacyPlan, subRow.planVersion);
        if (row == null) {
            // Unknown legacy_plan: loadPlanEntitlements returns null and the
            // engine substitutes the Free baseline — mirror that here.
            return freeView(source, subRow.status,
                    toInstant(subRow.periodEnd), toInstant(subRow.graceUntil));
        }

        String effectiveTier = effectiveTier(parseStatus(subRow.status),
                row.tier(), subRow.periodEnd(), subRow.graceUntil());
        return new PlanView(row.id(), row.tier(), row.name(), legacyPlan, source,
                subRow.status, toInstant(subRow.periodEnd), toInstant(subRow.graceUntil),
                row.priceEtb(), row.priceEtbAnnual(), effectiveTier);
    }

    private PlanView freeView(String source, String status,
                              Instant periodEnd, Instant graceUntil) {
        PlanRow free = loadPlanRow("B2C_FREE", 2);
        String name = free != null ? free.name() : "Free";
        BigDecimal zero = BigDecimal.ZERO;
        return new PlanView(free != null ? free.id() : FREE_PLAN_ID, "FREE", name,
                "B2C_FREE", source, status, periodEnd, graceUntil,
                free != null && free.priceEtb() != null ? free.priceEtb() : zero,
                free != null ? free.priceEtbAnnual() : zero,
                "FREE");
    }

    /** The engine's status matrix (resolveBaseline), expressed on the tier. */
    private String effectiveTier(SubscriptionStatus status, String paidTier,
                                 OffsetDateTime periodEnd, OffsetDateTime graceUntil) {
        Instant now = Instant.now();
        return switch (status) {
            case TRIALING, ACTIVE -> paidTier;
            // Missing graceUntil means "still within grace" — fail safe to paid.
            case PAST_DUE -> (graceUntil == null || now.isBefore(graceUntil.toInstant()))
                    ? paidTier : "FREE";
            case CANCELED -> (periodEnd != null && now.isBefore(periodEnd.toInstant()))
                    ? paidTier : "FREE";
            case EXPIRED, PAUSED -> "FREE";
        };
    }

    private record PlanRow(String id, String tier, String name,
                           BigDecimal priceEtb, BigDecimal priceEtbAnnual) {}

    /** Plans row + the published version the subscription pins (same preference
     *  order as {@link #loadPlanEntitlements}: pinned version, else newest). */
    private PlanRow loadPlanRow(String legacyPlan, int pinnedVersion) {
        List<PlanRow> rows = jdbc.query("""
                SELECT p.id, p.tier, p.name, v.price_etb, v.price_etb_annual
                  FROM plans p
                  LEFT JOIN LATERAL (
                        SELECT price_etb, price_etb_annual
                          FROM plan_versions
                         WHERE plan_id = p.id AND published_at IS NOT NULL
                         ORDER BY (version = ?) DESC, version DESC
                         LIMIT 1
                  ) v ON true
                 WHERE p.legacy_plan = ?
                 LIMIT 1
                """, (rs, i) -> new PlanRow(
                        rs.getString("id"),
                        rs.getString("tier"),
                        rs.getString("name"),
                        rs.getBigDecimal("price_etb"),
                        rs.getBigDecimal("price_etb_annual")),
                pinnedVersion, legacyPlan);
        return rows.isEmpty() ? null : rows.get(0);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Loading
    // ───────────────────────────────────────────────────────────────────────────

    private record SubscriptionRow(UUID customerUserId, String plan, int planVersion,
                                   String status,
                                   OffsetDateTime periodEnd, OffsetDateTime graceUntil) {}

    private UUID tenantOf(UUID customerUserId) {
        UUID tenantId = jdbc.queryForObject(
                "SELECT tenant_id FROM users WHERE id = ?", UUID.class, customerUserId);
        if (tenantId == null) {
            throw new IllegalArgumentException("No tenant for user " + customerUserId);
        }
        return tenantId;
    }

    private String tenantPlan(UUID tenantId) {
        List<String> rows = jdbc.queryForList(
                "SELECT plan FROM tenants WHERE id = ?", String.class, tenantId);
        return rows.isEmpty() ? null : rows.get(0);
    }

    /**
     * The subscription that governs this customer.
     *
     * <p><b>Two mismatches with the payment code had to be bridged here</b>, and
     * both were silently fatal — a customer who paid stayed on Free:
     *
     * <ol>
     *   <li>{@code PaymentService.activateOrExtendSubscription} writes
     *       {@code tenant_id} and never {@code customer_user_id}. A query keyed
     *       only on the customer therefore never sees a payment at all. So the
     *       lookup is: the customer's own row if there is one, otherwise the
     *       tenant-level row ({@code customer_user_id IS NULL}), which is what a
     *       B2C payment produces and what a B2B tenancy is.</li>
     *   <li>Payments set {@code expires_at}; the state machine reads
     *       {@code period_end}. {@code COALESCE} lets one column stand in for the
     *       other instead of rewriting payment history.</li>
     * </ol>
     *
     * <p>The customer-scoped row wins when both exist, because a per-customer
     * subscription is the more specific fact.
     */
    private SubscriptionRow loadSubscription(UUID customerUserId, UUID tenantId) {
        List<SubscriptionRow> rows = jdbc.query("""
                SELECT customer_user_id, plan, plan_version, status,
                       COALESCE(period_end, expires_at) AS period_end, grace_until
                  FROM subscriptions
                 WHERE customer_user_id = ?
                    OR (customer_user_id IS NULL AND tenant_id = ?)
                 ORDER BY (customer_user_id IS NOT NULL) DESC, updated_at DESC
                 LIMIT 1
                """, (rs, i) -> new SubscriptionRow(
                        rs.getObject("customer_user_id", UUID.class),
                        rs.getString("plan"),
                        rs.getInt("plan_version"),
                        rs.getString("status"),
                        rs.getObject("period_end", OffsetDateTime.class),
                        rs.getObject("grace_until", OffsetDateTime.class)),
                customerUserId, tenantId);
        return rows.isEmpty() ? null : rows.get(0);
    }

    /**
     * Entitlements of the plan version the subscription is pinned to.
     *
     * <p><b>The pinned version may not exist on the new plan.</b> {@code plan_version}
     * is a per-plan number, so a subscription pinned at 2 that moves to a plan with
     * only version 1 used to resolve to nothing and fall silently to Free — found
     * on 2026-11-29 when a B2C_FREE customer (migrated to Free v2 by V47) upgraded
     * to Premium and stayed on 5 devices. The ORDER BY prefers the pinned version
     * and falls back to the newest published one, which is the behaviour a customer
     * who just paid expects.
     */
    private Map<String, EntitlementValue> loadPlanEntitlements(String legacyPlan, int version) {
        if (legacyPlan == null) {
            return null;
        }
        List<String> rows = jdbc.queryForList("""
                SELECT v.entitlements::text
                  FROM plans p
                  JOIN plan_versions v ON v.plan_id = p.id
                 WHERE p.legacy_plan = ?
                   AND v.published_at IS NOT NULL
                 ORDER BY (v.version = ?) DESC, v.version DESC
                 LIMIT 1
                """, String.class, legacyPlan, version);
        return rows.isEmpty() ? null : parseMap(rows.get(0));
    }

    private Map<String, EntitlementValue> loadFreeEntitlements() {
        List<String> rows = jdbc.queryForList("""
                SELECT v.entitlements::text
                  FROM plan_versions v
                 WHERE v.plan_id = ? AND v.published_at IS NOT NULL
                 ORDER BY v.version DESC
                 LIMIT 1
                """, String.class, FREE_PLAN_ID);
        return rows.isEmpty() ? Map.of() : parseMap(rows.get(0));
    }

    private List<EntitlementOverride> loadOverrides(UUID customerUserId, UUID tenantId) {
        return jdbc.query("""
                SELECT id, scope_type, scope_id, entitlement_key, operation, value::text,
                       priority, starts_at, expires_at, status, reason, created_by,
                       approved_by, superseded_by
                  FROM entitlement_overrides
                 WHERE status = 'ACTIVE'
                   AND ((scope_type = 'CUSTOMER' AND scope_id = ?)
                     OR (scope_type = 'TENANT'   AND scope_id = ?))
                """, (rs, i) -> EntitlementOverride.builder()
                        .id(rs.getObject("id", UUID.class))
                        .scope(EntitlementOverride.ScopeType.valueOf(rs.getString("scope_type")),
                                rs.getObject("scope_id", UUID.class))
                        .key(rs.getString("entitlement_key"))
                        .operation(OverrideOperation.valueOf(rs.getString("operation")))
                        .value(parseValue(rs.getString("value")))
                        .priority(rs.getInt("priority"))
                        .startsAt(toInstant(rs.getObject("starts_at", OffsetDateTime.class)))
                        .expiresAt(toInstant(rs.getObject("expires_at", OffsetDateTime.class)))
                        .status(OverrideStatus.valueOf(rs.getString("status")))
                        .reason(rs.getString("reason"))
                        .createdBy(rs.getObject("created_by", UUID.class))
                        .approvedBy(rs.getObject("approved_by", UUID.class))
                        .supersededBy(rs.getObject("superseded_by", UUID.class))
                        .build(),
                customerUserId, tenantId);
    }

    private List<CampaignEnrollment> loadEnrollments(UUID customerUserId) {
        return jdbc.query("""
                SELECT id, campaign_id, customer_user_id, granted_at, expires_at,
                       package_snapshot::text, status
                  FROM campaign_enrollments
                 WHERE customer_user_id = ?
                   AND status = 'ACTIVE'
                """, (rs, i) -> new CampaignEnrollment(
                        rs.getObject("id", UUID.class),
                        rs.getObject("campaign_id", UUID.class),
                        rs.getObject("customer_user_id", UUID.class),
                        toInstant(rs.getObject("granted_at", OffsetDateTime.class)),
                        toInstant(rs.getObject("expires_at", OffsetDateTime.class)),
                        parseMap(rs.getString("package_snapshot")),
                        CampaignEnrollment.Status.valueOf(rs.getString("status"))),
                customerUserId);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Parsing
    // ───────────────────────────────────────────────────────────────────────────

    private Map<String, EntitlementValue> parseMap(String jsonText) {
        if (jsonText == null || jsonText.isBlank()) {
            return Map.of();
        }
        try {
            JsonNode root = json.readTree(jsonText);
            Map<String, EntitlementValue> out = new LinkedHashMap<>();
            root.properties().forEach(e -> {
                EntitlementValue v = toValue(e.getValue());
                if (v != null) {
                    out.put(e.getKey(), v);
                }
            });
            return out;
        } catch (Exception e) {
            throw new IllegalStateException("Malformed entitlement JSON: " + e.getMessage(), e);
        }
    }

    private EntitlementValue parseValue(String jsonText) {
        if (jsonText == null || jsonText.isBlank() || "null".equals(jsonText)) {
            return null;
        }
        try {
            return toValue(json.readTree(jsonText));
        } catch (Exception e) {
            throw new IllegalStateException("Malformed override value: " + e.getMessage(), e);
        }
    }

    private EntitlementValue toValue(JsonNode node) {
        if (node == null || node.isNull()) {
            return null;
        }
        if (node.isBoolean()) {
            return EntitlementValue.flag(node.booleanValue());
        }
        if (node.isNumber()) {
            return EntitlementValue.num(node.intValue());
        }
        return null;
    }

    /** The database accepts both CANCELED (state machine) and CANCELLED (legacy V15). */
    private SubscriptionStatus parseStatus(String raw) {
        if (raw == null) {
            return SubscriptionStatus.ACTIVE;
        }
        return switch (raw) {
            case "CANCELLED" -> SubscriptionStatus.CANCELED;
            case "SUSPENDED" -> SubscriptionStatus.PAUSED;
            default -> SubscriptionStatus.valueOf(raw);
        };
    }

    private Instant toInstant(OffsetDateTime odt) {
        return odt == null ? null : odt.toInstant();
    }

    /** JDBC returns TIMESTAMPTZ as Timestamp/OffsetDateTime depending on the driver path. */
    private Instant toInstant(Object ts) {
        if (ts == null) return null;
        if (ts instanceof java.sql.Timestamp t) return t.toInstant();
        if (ts instanceof OffsetDateTime odt) return odt.toInstant();
        if (ts instanceof java.time.LocalDateTime ldt) return ldt.toInstant(java.time.ZoneOffset.UTC);
        return Instant.parse(String.valueOf(ts));
    }
}
