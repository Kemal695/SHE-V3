package et.she.v3.entitlement;

import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.errors.SheException;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.sql.Timestamp;
import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;

/**
 * Promotion-campaign lifecycle and enrollment (the giveaway layer of the
 * dynamic entitlement system).
 *
 * <p>The engine has read {@code campaign_enrollments} since V46, but nothing
 * could create a campaign or hand one to a customer — the tables were
 * write-only via SQL. This service is that missing write path, built for the
 * product question that opened it (2026-12-05): "give customers some giveaways
 * without touching their plan".
 *
 * <p>Design rules inherited from the schema and engine:
 * <ul>
 *   <li><b>D-06</b> — the package is snapshotted into the enrollment at grant
 *       time; editing a campaign never changes gifts already handed out.</li>
 *   <li><b>D-12</b> — enrollment is idempotent per (campaign, customer): the
 *       unique index is the backstop, this service the friendly path.</li>
 *   <li><b>D-14</b> — packages carry ABSOLUTE values only (no deltas), so a
 *       campaign can never depend on the plan it lands on.</li>
 *   <li><b>Exclusive</b> — a campaign flagged {@code exclusive} replaces the
 *       customer's other active gifts when they are enrolled: combining is
 *       opt-in, not the default.</li>
 *   <li>Overrides always beat campaigns in the engine — a support restriction
 *       is never undone by a giveaway.</li>
 * </ul>
 */
@Service
public class CampaignService {

    private static final Logger log = LoggerFactory.getLogger(CampaignService.class);

    /** Campaign lifecycle, mirroring the {@code promotion_campaigns.status} CHECK. */
    public enum Status { DRAFT, ACTIVE, ENDED, CANCELED }

    public enum Type {
        HOLIDAY, BIRTHDAY, SIGNUP, REFERRAL, LOYALTY, COMPENSATION, BETA, TENANT_EXCLUSIVE
    }

    public record CreateRequest(
            String name,
            String type,
            List<String> segmentPlans,
            Map<String, Object> entitlementPackage,
            Integer durationDays,
            Instant startsAt,
            Instant endsAt,
            Boolean exclusive,
            String status) {}

    public record CampaignView(
            UUID id,
            String name,
            String type,
            List<String> segmentPlans,
            Map<String, Object> entitlementPackage,
            int durationDays,
            Instant startsAt,
            Instant endsAt,
            boolean exclusive,
            String status,
            Instant createdAt) {}

    public record EnrollmentView(
            UUID id,
            UUID campaignId,
            UUID customerUserId,
            Instant grantedAt,
            Instant expiresAt,
            Map<String, Object> packageSnapshot,
            String source,
            String status) {}

    private static final Set<String> TYPES = Set.of(
            "HOLIDAY", "BIRTHDAY", "SIGNUP", "REFERRAL", "LOYALTY",
            "COMPENSATION", "BETA", "TENANT_EXCLUSIVE");

    private final JdbcTemplate jdbc;
    private final ObjectMapper json;

    public CampaignService(JdbcTemplate jdbc, ObjectMapper json) {
        this.jdbc = jdbc;
        this.json = json;
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Campaign lifecycle
    // ───────────────────────────────────────────────────────────────────────────

    @Transactional
    public CampaignView create(UUID tenantId, UUID actorUserId, CreateRequest req) {
        Map<String, EntitlementValue> pkg = validateForCreate(req);   // D-14/D-17

        UUID id = UUID.randomUUID();
        jdbc.update("""
                INSERT INTO promotion_campaigns
                    (id, tenant_id, name, type, segment_plans, package,
                     duration_days, starts_at, ends_at, exclusive, status, created_by)
                VALUES (?, ?, ?, ?, ?::text[], ?::jsonb, ?, ?, ?, ?, ?, ?)
                """,
                id, tenantId, req.name().trim(), req.type().trim().toUpperCase(),
                toArrayLiteral(req.segmentPlans()), toJson(pkg),
                req.durationDays(),
                OffsetDateTime.ofInstant(req.startsAt(), ZoneOffset.UTC),
                OffsetDateTime.ofInstant(req.endsAt(), ZoneOffset.UTC),
                Boolean.TRUE.equals(req.exclusive()),
                req.status() == null ? "DRAFT" : req.status().trim().toUpperCase(),
                actorUserId);

        return get(tenantId, id);
    }

    /** Validate the request and normalise the package to typed values. */
    Map<String, EntitlementValue> validateForCreate(CreateRequest req) {
        if (req == null) throw bad("body is required");
        if (req.name() == null || req.name().trim().isEmpty()) throw bad("name is required");
        if (req.name().trim().length() > 120) throw bad("name must be at most 120 characters");

        if (req.type() == null || !TYPES.contains(req.type().trim().toUpperCase())) {
            throw bad("type must be one of " + String.join(", ", TYPES));
        }
        if (req.segmentPlans() == null || req.segmentPlans().isEmpty()) {
            throw bad("segmentPlans is required (which plans this campaign targets)");
        }
        if (req.entitlementPackage() == null || req.entitlementPackage().isEmpty()) {
            throw bad("entitlementPackage is required (at least one key)");
        }
        if (req.durationDays() == null || req.durationDays() < 1 || req.durationDays() > 365) {
            throw bad("durationDays must be between 1 and 365");
        }
        if (req.startsAt() == null || req.endsAt() == null || !req.endsAt().isAfter(req.startsAt())) {
            throw bad("endsAt must be after startsAt");
        }
        String status = req.status() == null ? "DRAFT" : req.status().trim().toUpperCase();
        if (!status.equals("DRAFT") && !status.equals("ACTIVE")) {
            throw bad("a new campaign starts as DRAFT or ACTIVE");
        }

        // D-17: every key must exist in the catalog; D-14: absolute typed values only.
        Map<String, EntitlementValue> pkg = new LinkedHashMap<>();
        for (Map.Entry<String, Object> e : req.entitlementPackage().entrySet()) {
            EntitlementCatalog.Key key;
            try {
                key = EntitlementCatalog.require(e.getKey());
            } catch (IllegalArgumentException unknownKey) {
                // A typo must be a 422 the console can show, not a 500.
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
            if (!EntitlementCatalog.accepts(key.name(), value)) {
                throw bad("'" + e.getKey() + "' does not accept that value type");
            }
            pkg.put(key.name(), value);
        }
        return pkg;
    }

    private static SheException bad(String msg) {
        return new SheException("VALIDATION_FAILED", msg, 422);
    }

    @Transactional
    public CampaignView activate(UUID tenantId, UUID id) {
        Status current = statusOf(tenantId, id);
        if (current != Status.DRAFT) {
            throw new SheException("CONFLICT_CAMPAIGN_STATE",
                    "Only a DRAFT campaign can be activated (current: " + current + ")", 409);
        }
        jdbc.update("UPDATE promotion_campaigns SET status = 'ACTIVE' WHERE id = ? AND tenant_id = ?",
                id, tenantId);

        // V3.4 review H14 — "Target plans" used to be decorative: the field was
        // required, stored and echoed back, but nothing ever evaluated it, so a
        // campaign showed ACTIVE with a target segment and reached no customer.
        // Activation now enrolls every current subscriber of the target plans
        // (source='AUTO'); manual enrollment stays available for everyone else.
        int enrolled = autoEnrollSegment(tenantId, id);

        CampaignView view = get(tenantId, id);
        log.info("Campaign {} activated: auto-enrolled {} subscriber(s) from the target plans",
                id, enrolled);
        return view;
    }

    /**
     * Enroll every customer whose ACTIVE subscription is on one of the campaign's
     * target plans. Idempotent: an existing enrollment (any state) is skipped, so
     * re-activation or a later sweep cannot double-grant. V3.4 review H14.
     */
    @Transactional
    public int autoEnrollSegment(UUID tenantId, UUID campaignId) {
        Map<String, Object> c = jdbc.queryForList(
                "SELECT * FROM promotion_campaigns WHERE id = ? AND tenant_id = ?",
                campaignId, tenantId).stream().findFirst().orElseThrow(() ->
                new SheException("CAMPAIGN_NOT_FOUND", "No campaign " + campaignId, 404));
        if (!"ACTIVE".equals(c.get("status"))) {
            throw new SheException("CONFLICT_CAMPAIGN_STATE",
                    "Only an ACTIVE campaign can auto-enroll its segment", 409);
        }
        List<String> segment = fromArrayLiteral(c.get("segment_plans"));
        if (segment.isEmpty()) return 0;

        String placeholders = String.join(",", segment.stream().map(s -> "?").toList());
        List<UUID> customers = jdbc.queryForList(
                "SELECT DISTINCT customer_user_id FROM subscriptions "
                        + "WHERE status = 'ACTIVE' AND plan IN (" + placeholders + ") "
                        + "AND customer_user_id IS NOT NULL",
                UUID.class, segment.toArray());

        Instant endsAt = toInstant(c.get("ends_at"));
        if (endsAt != null && !Instant.now().isBefore(endsAt)) return 0;

        int durationDays = ((Number) c.get("duration_days")).intValue();
        Instant expiresAt = Instant.now().plusSeconds(durationDays * 24L * 3600L);
        String snapshot = String.valueOf(c.get("package"));
        boolean exclusive = Boolean.TRUE.equals(c.get("exclusive"));

        int enrolled = 0;
        for (UUID customerId : customers) {
            // Skip anyone who already has an enrollment for this campaign —
            // including a CANCELED one the operator ended deliberately.
            Long existing = jdbc.queryForObject(
                    "SELECT count(*) FROM campaign_enrollments WHERE campaign_id = ? AND customer_user_id = ?",
                    Long.class, campaignId, customerId);
            if (existing != null && existing > 0) continue;

            UUID rowTenantId = customerTenantId(customerId);
            if (exclusive) {
                jdbc.update("""
                        UPDATE campaign_enrollments SET status = 'CANCELED'
                         WHERE tenant_id = ? AND customer_user_id = ?
                           AND campaign_id <> ? AND status = 'ACTIVE'
                        """, rowTenantId, customerId, campaignId);
            }
            jdbc.update("""
                    INSERT INTO campaign_enrollments
                        (id, tenant_id, campaign_id, customer_user_id, granted_at,
                         expires_at, package_snapshot, source, status)
                    VALUES (?, ?, ?, ?, now(), ?, ?::jsonb, 'AUTO', 'ACTIVE')
                    """,
                    UUID.randomUUID(), rowTenantId, campaignId, customerId,
                    OffsetDateTime.ofInstant(expiresAt, ZoneOffset.UTC), snapshot);
            enrolled++;
        }
        return enrolled;
    }

    @Transactional
    public CampaignView end(UUID tenantId, UUID id) {
        Status current = statusOf(tenantId, id);
        if (current != Status.ACTIVE) {
            throw new SheException("CONFLICT_CAMPAIGN_STATE",
                    "Only an ACTIVE campaign can be ended (current: " + current + ")", 409);
        }
        jdbc.update("UPDATE promotion_campaigns SET status = 'ENDED' WHERE id = ? AND tenant_id = ?",
                id, tenantId);
        return get(tenantId, id);
    }

    /**
     * Cancel revokes the gifts too: a withdrawn campaign whose enrollments kept
     * granting benefits would be the opposite of what "cancel" promises.
     */
    @Transactional
    public CampaignView cancel(UUID tenantId, UUID id) {
        Status current = statusOf(tenantId, id);
        if (current != Status.DRAFT && current != Status.ACTIVE) {
            throw new SheException("CONFLICT_CAMPAIGN_STATE",
                    "Only a DRAFT or ACTIVE campaign can be canceled (current: " + current + ")", 409);
        }
        jdbc.update("UPDATE promotion_campaigns SET status = 'CANCELED' WHERE id = ? AND tenant_id = ?",
                id, tenantId);
        jdbc.update("""
                UPDATE campaign_enrollments SET status = 'CANCELED'
                 WHERE campaign_id = ? AND tenant_id = ? AND status = 'ACTIVE'
                """, id, tenantId);
        return get(tenantId, id);
    }

    public List<CampaignView> list(UUID tenantId, String status) {
        List<Map<String, Object>> rows = status == null || status.isBlank()
                ? jdbc.queryForList(
                        "SELECT * FROM promotion_campaigns WHERE tenant_id = ? ORDER BY created_at DESC",
                        tenantId)
                : jdbc.queryForList("""
                        SELECT * FROM promotion_campaigns
                         WHERE tenant_id = ? AND status = ? ORDER BY created_at DESC
                        """, tenantId, status.trim().toUpperCase());
        return rows.stream().map(this::toView).toList();
    }

    public CampaignView get(UUID tenantId, UUID id) {
        List<Map<String, Object>> rows = jdbc.queryForList(
                "SELECT * FROM promotion_campaigns WHERE id = ? AND tenant_id = ?", id, tenantId);
        if (rows.isEmpty()) {
            throw new SheException("CAMPAIGN_NOT_FOUND", "No campaign " + id, 404);
        }
        return toView(rows.get(0));
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Enrollment
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Hand the campaign to one customer. Idempotent (D-12): an ACTIVE
     * enrollment is returned untouched; a previously canceled/expired one is
     * re-granted with a fresh snapshot and a fresh window.
     */
    @Transactional
    public EnrollmentView enroll(UUID tenantId, UUID campaignId, UUID customerId) {
        Map<String, Object> c = jdbc.queryForList(
                "SELECT * FROM promotion_campaigns WHERE id = ? AND tenant_id = ?",
                campaignId, tenantId).stream().findFirst().orElseThrow(() ->
                new SheException("CAMPAIGN_NOT_FOUND", "No campaign " + campaignId, 404));

        if (!"ACTIVE".equals(c.get("status"))) {
            throw new SheException("CONFLICT_CAMPAIGN_STATE",
                    "Customers can only be enrolled in an ACTIVE campaign", 409);
        }
        Instant endsAt = toInstant(c.get("ends_at"));
        if (endsAt != null && !Instant.now().isBefore(endsAt)) {
            throw new SheException("CONFLICT_CAMPAIGN_STATE",
                    "This campaign's window has ended", 409);
        }

        // V3.4 review H7 — enrollments are read by evaluate(customer) under the
        // CUSTOMER's tenant window, so the row must carry the customer's tenant,
        // not the acting admin's. Resolved here while the platform-admin window
        // is still open; the actor tenant stays the campaign's owner above.
        // Resolve only after the campaign guards, so an invalid campaign reports
        // CONFLICT_CAMPAIGN_STATE rather than a customer lookup failure.
        UUID rowTenantId = customerTenantId(customerId);

        boolean exclusive = Boolean.TRUE.equals(c.get("exclusive"));
        if (exclusive) {
            jdbc.update("""
                    UPDATE campaign_enrollments SET status = 'CANCELED'
                     WHERE tenant_id = ? AND customer_user_id = ?
                       AND campaign_id <> ? AND status = 'ACTIVE'
                    """, rowTenantId, customerId, campaignId);
        }

        List<Map<String, Object>> existing = jdbc.queryForList("""
                SELECT id, status FROM campaign_enrollments
                 WHERE campaign_id = ? AND customer_user_id = ?
                """, campaignId, customerId);

        int durationDays = ((Number) c.get("duration_days")).intValue();
        Instant expiresAt = Instant.now().plusSeconds(durationDays * 24L * 3600L);
        String snapshot = String.valueOf(c.get("package"));

        if (!existing.isEmpty()) {
            String st = String.valueOf(existing.get(0).get("status"));
            if ("ACTIVE".equals(st)) {
                return enrollmentView(rowTenantId, campaignId, customerId);   // idempotent
            }
            jdbc.update("""
                    UPDATE campaign_enrollments
                       SET granted_at = now(), expires_at = ?, package_snapshot = ?::jsonb,
                           source = 'MANUAL', status = 'ACTIVE'
                     WHERE campaign_id = ? AND customer_user_id = ?
                    """,
                    OffsetDateTime.ofInstant(expiresAt, ZoneOffset.UTC), snapshot,
                    campaignId, customerId);
            return enrollmentView(rowTenantId, campaignId, customerId);
        }

        jdbc.update("""
                INSERT INTO campaign_enrollments
                    (id, tenant_id, campaign_id, customer_user_id, granted_at,
                     expires_at, package_snapshot, source, status)
                VALUES (?, ?, ?, ?, now(), ?, ?::jsonb, 'MANUAL', 'ACTIVE')
                """,
                UUID.randomUUID(), rowTenantId, campaignId, customerId,
                OffsetDateTime.ofInstant(expiresAt, ZoneOffset.UTC), snapshot);

        return enrollmentView(rowTenantId, campaignId, customerId);
    }

    @Transactional
    public EnrollmentView cancelEnrollment(UUID tenantId, UUID campaignId, UUID customerId) {
        // V3.4 review H7 — the row lives in the customer's tenant (see enroll).
        UUID rowTenantId = customerTenantId(customerId);
        int n = jdbc.update("""
                UPDATE campaign_enrollments SET status = 'CANCELED'
                 WHERE campaign_id = ? AND customer_user_id = ? AND tenant_id = ?
                   AND status = 'ACTIVE'
                """, campaignId, customerId, rowTenantId);
        if (n == 0) {
            throw new SheException("ENROLLMENT_NOT_FOUND",
                    "No active enrollment for this customer in this campaign", 404);
        }
        return enrollmentView(rowTenantId, campaignId, customerId);
    }

    public List<EnrollmentView> listEnrollments(UUID tenantId, UUID campaignId) {
        return jdbc.queryForList("""
                        SELECT * FROM campaign_enrollments
                         WHERE campaign_id = ? AND tenant_id = ?
                         ORDER BY granted_at DESC
                        """, campaignId, tenantId)
                .stream().map(this::toEnrollmentView).toList();
    }

    private EnrollmentView enrollmentView(UUID tenantId, UUID campaignId, UUID customerId) {
        return jdbc.queryForList("""
                        SELECT * FROM campaign_enrollments
                         WHERE campaign_id = ? AND customer_user_id = ? AND tenant_id = ?
                        """, campaignId, customerId, tenantId)
                .stream().findFirst().map(this::toEnrollmentView)
                .orElseThrow(() -> new SheException("ENROLLMENT_NOT_FOUND",
                        "Enrollment disappeared mid-transaction", 500));
    }

    /** V3.4 review H7 — the tenant an enrollment ROW must carry (the customer's). */
    private UUID customerTenantId(UUID customerId) {
        List<UUID> ids = jdbc.queryForList(
                "SELECT tenant_id FROM users WHERE id = ?", UUID.class, customerId);
        if (ids.isEmpty() || ids.get(0) == null) {
            throw new SheException("NOT_FOUND", "Customer not found", 404);
        }
        return ids.get(0);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Mapping helpers
    // ───────────────────────────────────────────────────────────────────────────

    private Status statusOf(UUID tenantId, UUID id) {
        return Status.valueOf(get(tenantId, id).status());
    }

    private CampaignView toView(Map<String, Object> r) {
        return new CampaignView(
                (UUID) r.get("id"),
                (String) r.get("name"),
                (String) r.get("type"),
                fromArrayLiteral(r.get("segment_plans")),
                parseJson(String.valueOf(r.get("package"))),
                ((Number) r.get("duration_days")).intValue(),
                toInstant(r.get("starts_at")),
                toInstant(r.get("ends_at")),
                Boolean.TRUE.equals(r.get("exclusive")),
                (String) r.get("status"),
                toInstant(r.get("created_at")));
    }

    private EnrollmentView toEnrollmentView(Map<String, Object> r) {
        return new EnrollmentView(
                (UUID) r.get("id"),
                (UUID) r.get("campaign_id"),
                (UUID) r.get("customer_user_id"),
                toInstant(r.get("granted_at")),
                toInstant(r.get("expires_at")),
                parseJson(String.valueOf(r.get("package_snapshot"))),
                (String) r.get("source"),
                (String) r.get("status"));
    }

    private Instant toInstant(Object ts) {
        if (ts == null) return null;
        if (ts instanceof Timestamp t) return t.toInstant();
        if (ts instanceof OffsetDateTime o) return o.toInstant();
        if (ts instanceof java.time.LocalDateTime l) return l.toInstant(ZoneOffset.UTC);
        return Instant.parse(String.valueOf(ts));
    }

    private Map<String, Object> parseJson(String raw) {
        try {
            return json.readValue(raw, new TypeReference<LinkedHashMap<String, Object>>() {});
        } catch (Exception e) {
            throw new IllegalStateException("Stored entitlement package is not valid JSON", e);
        }
    }

    private String toJson(Map<String, EntitlementValue> pkg) {
        Map<String, Object> out = new LinkedHashMap<>();
        pkg.forEach((k, v) -> out.put(k, scalar(v)));
        try {
            return json.writeValueAsString(out);
        } catch (Exception e) {
            throw new IllegalStateException("Cannot serialise entitlement package", e);
        }
    }

    private static Object scalar(EntitlementValue v) {
        if (v instanceof EntitlementValue.Num n) return n.value();
        if (v instanceof EntitlementValue.Flag f) return f.value();
        return null;
    }

    private static String toArrayLiteral(List<String> plans) {
        List<String> clean = new ArrayList<>();
        for (String p : plans) {
            if (p == null || p.isBlank()) continue;
            String upper = p.trim().toUpperCase();
            if (!upper.matches("[A-Z0-9_]{1,40}")) {
                throw bad("segmentPlans entries must be plan identifiers like B2C_FREE");
            }
            clean.add(upper);
        }
        return "{" + String.join(",", clean) + "}";
    }

    /**
     * Read a Postgres {@code text[]} column whatever shape the driver hands back.
     *
     * <p>{@code JdbcTemplate.queryForList} over {@code SELECT *} yields
     * {@code org.postgresql.jdbc.PgArray} for array columns; casting straight to
     * {@code String[]} throws {@link ClassCastException}. That was a live failure
     * on {@code POST /api/admin/campaigns} (2026-12-05, req-aa2bf6f8) — the insert
     * succeeded inside the transaction, then the read-back blew up and rolled the
     * whole thing back, so the campaign silently vanished. Accept every shape the
     * driver can produce so the mapping never depends on the fetch path.
     */
    private static List<String> fromArrayLiteral(Object raw) {
        if (raw == null) return List.of();

        if (raw instanceof java.sql.Array sqlArray) {
            try {
                return fromArrayLiteral(sqlArray.getArray());
            } catch (java.sql.SQLException e) {
                throw new IllegalStateException("Cannot read segment_plans array", e);
            }
        }

        if (raw instanceof Object[] arr) {
            List<String> out = new ArrayList<>(arr.length);
            for (Object o : arr) {
                if (o != null) out.add(String.valueOf(o));
            }
            return out;
        }

        if (raw instanceof java.util.Collection<?> c) {
            List<String> out = new ArrayList<>(c.size());
            for (Object o : c) {
                if (o != null) out.add(String.valueOf(o));
            }
            return out;
        }

        // Postgres array literal text form: {FREE,PREMIUM} or {"A","B"}
        String s = String.valueOf(raw).trim();
        if (s.startsWith("{") && s.endsWith("}")) {
            String body = s.substring(1, s.length() - 1).trim();
            if (body.isEmpty()) return List.of();
            List<String> out = new ArrayList<>();
            for (String part : body.split(",")) {
                String v = part.trim().replaceAll("^\"|\"$", "");
                if (!v.isEmpty()) out.add(v);
            }
            return out;
        }

        return s.isEmpty() ? List.of() : List.of(s);
    }
}
