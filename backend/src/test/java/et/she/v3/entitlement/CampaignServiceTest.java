package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentMatchers;

import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * Giveaway layer (2026-12-05): campaign creation validation, lifecycle guards
 * and enrollment semantics — the write path that was missing while the engine
 * could already read campaigns.
 */
class CampaignServiceTest {

    private final JdbcTemplateStub jdbc = new JdbcTemplateStub();
    private final CampaignService svc =
            new CampaignService(jdbc.mock, new ObjectMapper());

    private static final UUID TENANT = UUID.randomUUID();
    private static final UUID ACTOR = UUID.randomUUID();
    private static final UUID CUSTOMER = UUID.randomUUID();
    private static final UUID CAMPAIGN = UUID.randomUUID();

    private static Instant inDays(long d) {
        return Instant.now().plusSeconds(d * 24L * 3600L);
    }

    private static CampaignService.CreateRequest request() {
        Map<String, Object> pkg = new LinkedHashMap<>();
        pkg.put("devices.total", 10);
        pkg.put("energy.basic_monitoring", true);
        return new CampaignService.CreateRequest(
                "Holiday giveaway", "HOLIDAY", List.of("B2C_FREE", "b2c_premium"),
                pkg, 30, inDays(0), inDays(60), true, "ACTIVE");
    }

    // ── create validation (pure) ───────────────────────────────────────────────

    @Test
    @DisplayName("valid package is normalised to typed absolute values")
    void createNormalisesPackage() {
        Map<String, EntitlementValue> out = svc.validateForCreate(request());
        assertEquals(10, ((EntitlementValue.Num) out.get("devices.total")).value());
        assertEquals(true, ((EntitlementValue.Flag) out.get("energy.basic_monitoring")).value());
    }

    @Test
    @DisplayName("unknown catalog key is rejected (D-17)")
    void unknownKeyRejected() {
        CampaignService.CreateRequest base = request();
        Map<String, Object> pkg = new LinkedHashMap<>();
        pkg.put("devices.not_a_key", 5);
        CampaignService.CreateRequest bad = new CampaignService.CreateRequest(
                base.name(), base.type(), base.segmentPlans(), pkg, base.durationDays(),
                base.startsAt(), base.endsAt(), base.exclusive(), base.status());
        SheException ex = assertThrows(SheException.class, () -> svc.validateForCreate(bad));
        assertEquals(422, ex.getHttpStatus());
    }

    @Test
    @DisplayName("deltas are not absolute values — a string value is rejected (D-14)")
    void nonAbsoluteValueRejected() {
        CampaignService.CreateRequest base = request();
        Map<String, Object> pkg = new LinkedHashMap<>();
        pkg.put("devices.total", "+5");
        CampaignService.CreateRequest bad = new CampaignService.CreateRequest(
                base.name(), base.type(), base.segmentPlans(), pkg, base.durationDays(),
                base.startsAt(), base.endsAt(), base.exclusive(), base.status());
        assertThrows(SheException.class, () -> svc.validateForCreate(bad));
    }

    @Test
    @DisplayName("duration must be 1..365")
    void durationBounds() {
        CampaignService.CreateRequest base = request();
        CampaignService.CreateRequest bad = new CampaignService.CreateRequest(
                base.name(), base.type(), base.segmentPlans(), base.entitlementPackage(),
                400, base.startsAt(), base.endsAt(), base.exclusive(), base.status());
        SheException ex = assertThrows(SheException.class, () -> svc.validateForCreate(bad));
        assertEquals("VALIDATION_FAILED", ex.getCode());
    }

    @Test
    @DisplayName("endsAt must be after startsAt; a new campaign may only start DRAFT or ACTIVE")
    void windowAndStatusGuards() {
        CampaignService.CreateRequest base = request();

        CampaignService.CreateRequest badWindow = new CampaignService.CreateRequest(
                base.name(), base.type(), base.segmentPlans(), base.entitlementPackage(),
                base.durationDays(), inDays(10), inDays(5), base.exclusive(), base.status());
        assertThrows(SheException.class, () -> svc.validateForCreate(badWindow));

        CampaignService.CreateRequest badStatus = new CampaignService.CreateRequest(
                base.name(), base.type(), base.segmentPlans(), base.entitlementPackage(),
                base.durationDays(), base.startsAt(), base.endsAt(), base.exclusive(), "ENDED");
        assertThrows(SheException.class, () -> svc.validateForCreate(badStatus));
    }

    @Test
    @DisplayName("campaign type must be one of the schema CHECK values")
    void badTypeRejected() {
        CampaignService.CreateRequest base = request();
        CampaignService.CreateRequest bad = new CampaignService.CreateRequest(
                base.name(), "FLASH_SALE", base.segmentPlans(), base.entitlementPackage(),
                base.durationDays(), base.startsAt(), base.endsAt(), base.exclusive(), base.status());
        assertThrows(SheException.class, () -> svc.validateForCreate(bad));
    }

    // ── lifecycle guards ───────────────────────────────────────────────────────

    @Test
    @DisplayName("activate refuses a campaign that is not DRAFT")
    void activateGuard() {
        jdbc.campaignStatus = "ACTIVE";
        SheException ex = assertThrows(SheException.class,
                () -> svc.activate(TENANT, CAMPAIGN));
        assertEquals("CONFLICT_CAMPAIGN_STATE", ex.getCode());
    }

    @Test
    @DisplayName("end refuses a campaign that is not ACTIVE")
    void endGuard() {
        jdbc.campaignStatus = "DRAFT";
        SheException ex = assertThrows(SheException.class,
                () -> svc.end(TENANT, CAMPAIGN));
        assertEquals("CONFLICT_CAMPAIGN_STATE", ex.getCode());
    }

    @Test
    @DisplayName("cancel also revokes the campaign's active gifts")
    void cancelRevokesEnrollments() {
        jdbc.campaignStatus = "ACTIVE";
        svc.cancel(TENANT, CAMPAIGN);
        verify(jdbc.mock).update(contains("UPDATE campaign_enrollments SET status = 'CANCELED'"),
                eq(CAMPAIGN), eq(TENANT));
    }

    // ── read-back shape (live defect 2026-12-05, req-aa2bf6f8) ─────────────────

    @Test
    @DisplayName("segment_plans as java.sql.Array (PgArray) maps instead of throwing ClassCastException")
    void pgArraySegmentPlans() {
        jdbc.segmentPlans = pgArrayLike("B2C_FREE", "B2C_PREMIUM");
        assertEquals(List.of("B2C_FREE", "B2C_PREMIUM"), svc.get(TENANT, CAMPAIGN).segmentPlans());
    }

    @Test
    @DisplayName("segment_plans in Postgres literal text form {A,B} still maps")
    void literalSegmentPlans() {
        jdbc.segmentPlans = "{B2C_FREE,B2C_PREMIUM}";
        assertEquals(List.of("B2C_FREE", "B2C_PREMIUM"), svc.get(TENANT, CAMPAIGN).segmentPlans());
    }

    /** Stand-in for {@code org.postgresql.jdbc.PgArray}: {@code getArray()} yields String[]. */
    private static java.sql.Array pgArrayLike(String... values) {
        return new java.sql.Array() {
            @Override public String getBaseTypeName() { return "text"; }
            @Override public int getBaseType() { return java.sql.Types.VARCHAR; }
            @Override public Object getArray() { return values; }
            @Override public Object getArray(Map<String, Class<?>> map) { return values; }
            @Override public Object getArray(long index, int count) { return values; }
            @Override public Object getArray(long index, int count, Map<String, Class<?>> map) { return values; }
            @Override public java.sql.ResultSet getResultSet() { throw new UnsupportedOperationException(); }
            @Override public java.sql.ResultSet getResultSet(Map<String, Class<?>> map) { throw new UnsupportedOperationException(); }
            @Override public java.sql.ResultSet getResultSet(long index, int count) { throw new UnsupportedOperationException(); }
            @Override public java.sql.ResultSet getResultSet(long index, int count, Map<String, Class<?>> map) { throw new UnsupportedOperationException(); }
            @Override public void free() { }
        };
    }

    // ── enrollment ─────────────────────────────────────────────────────────────

    @Test
    @DisplayName("an ACTIVE enrollment is returned untouched — idempotent (D-12)")
    void enrollIsIdempotent() {
        jdbc.campaignStatus = "ACTIVE";
        jdbc.existingEnrollmentStatus = "ACTIVE";
        svc.enroll(TENANT, CAMPAIGN, CUSTOMER);
        verify(jdbc.mock, never()).update(contains("INSERT INTO campaign_enrollments"),
                any(Object[].class));
    }

    @Test
    @DisplayName("a canceled enrollment is re-granted with a fresh window")
    void reEnrollAfterCancel() {
        jdbc.campaignStatus = "ACTIVE";
        jdbc.existingEnrollmentStatus = "CANCELED";
        svc.enroll(TENANT, CAMPAIGN, CUSTOMER);
        verify(jdbc.mock).update(contains("source = 'MANUAL', status = 'ACTIVE'"),
                any(Object[].class));
    }

    @Test
    @DisplayName("enrolling in an exclusive campaign cancels the customer's other gifts")
    void exclusiveCampaignReplacesOthers() {
        jdbc.campaignStatus = "ACTIVE";
        jdbc.campaignExclusive = true;
        jdbc.existingEnrollmentStatus = null;          // no prior enrollment in this one
        svc.enroll(TENANT, CAMPAIGN, CUSTOMER);
        verify(jdbc.mock).update(contains("campaign_id <> ?"), eq(TENANT), eq(CUSTOMER), eq(CAMPAIGN));
    }

    @Test
    @DisplayName("enrollment requires an ACTIVE campaign inside its window")
    void enrollGuards() {
        jdbc.campaignStatus = "DRAFT";
        SheException ex = assertThrows(SheException.class,
                () -> svc.enroll(TENANT, CAMPAIGN, CUSTOMER));
        assertEquals("CONFLICT_CAMPAIGN_STATE", ex.getCode());

        jdbc.campaignStatus = "ACTIVE";
        jdbc.campaignEndsAt = Instant.now().minusSeconds(3600);
        SheException ended = assertThrows(SheException.class,
                () -> svc.enroll(TENANT, CAMPAIGN, CUSTOMER));
        assertEquals("CONFLICT_CAMPAIGN_STATE", ended.getCode());
    }

    @Test
    @DisplayName("a giveaway is never a plan: enrollment writes campaign_enrollments only")
    void enrollNeverTouchesPlanTables() {
        // Product rule (2026-12-06): gifts are per-benefit grants layered on the
        // plan. If an enrollment ever mutated subscriptions or plan_versions it
        // would be a plan change in disguise — this pins that it cannot.
        jdbc.campaignStatus = "ACTIVE";
        jdbc.existingEnrollmentStatus = null;
        svc.enroll(TENANT, CAMPAIGN, CUSTOMER);
        verify(jdbc.mock).update(contains("INSERT INTO campaign_enrollments"), any(Object[].class));
        verify(jdbc.mock, never()).update(contains("subscriptions"), any(Object[].class));
        verify(jdbc.mock, never()).update(contains("plan_versions"), any(Object[].class));
        verify(jdbc.mock, never()).update(contains("plan_publish"), any(Object[].class));
    }

    /**
     * Minimal JdbcTemplate stand-in: the service's reads are answered by
     * inspecting the SQL, so tests state intent ("campaign is ACTIVE") instead
     * of stubbing every overload.
     */
    private static final class JdbcTemplateStub {
        final org.springframework.jdbc.core.JdbcTemplate mock =
                mock(org.springframework.jdbc.core.JdbcTemplate.class);

        String campaignStatus = "DRAFT";
        boolean campaignExclusive = false;
        Instant campaignEndsAt = Instant.now().plusSeconds(30L * 24 * 3600);
        String existingEnrollmentStatus;                 // null = no row at all
        Object segmentPlans = new String[]{"B2C_FREE"};  // shape the driver returns

        JdbcTemplateStub() {
            when(this.mock.queryForList(anyString(), any(Object[].class)))
                    .thenAnswer(inv -> answer(inv.getArgument(0)));
            when(this.mock.queryForList(anyString(), ArgumentMatchers.<Object>any(),
                    ArgumentMatchers.<Object>any(), ArgumentMatchers.<Object>any()))
                    .thenAnswer(inv -> answer(inv.getArgument(0)));
            // V3.4 review H7 — enroll() resolves the subject's tenant with
            // queryForList(sql, UUID.class, customerId).
            when(this.mock.queryForList(anyString(), ArgumentMatchers.<Class<Object>>any(),
                    any(Object[].class)))
                    .thenAnswer(inv -> {
                        String sql = inv.getArgument(0);
                        if (sql.contains("SELECT tenant_id FROM users")) {
                            return List.of(TENANT);
                        }
                        return answer(sql);
                    });
        }

        private List<Map<String, Object>> answer(String sql) {
            if (sql.contains("FROM promotion_campaigns")) {
                return List.of(campaignRow());
            }
            if (sql.contains("SELECT id, status FROM campaign_enrollments")) {
                return existingEnrollmentStatus == null
                        ? List.of()
                        : List.of(Map.of("id", UUID.randomUUID(), "status", existingEnrollmentStatus));
            }
            if (sql.contains("FROM campaign_enrollments")) {
                return List.of(enrollmentRow());
            }
            return List.of();
        }

        private Map<String, Object> campaignRow() {
            Map<String, Object> r = new LinkedHashMap<>();
            r.put("id", CAMPAIGN);
            r.put("name", "Holiday giveaway");
            r.put("type", "HOLIDAY");
            r.put("segment_plans", segmentPlans);
            r.put("package", "{\"devices.total\":10}");
            r.put("duration_days", 30);
            r.put("starts_at", OffsetDateTime.now(ZoneOffset.UTC).minusDays(1));
            r.put("ends_at", OffsetDateTime.ofInstant(campaignEndsAt, ZoneOffset.UTC));
            r.put("exclusive", campaignExclusive);
            r.put("status", campaignStatus);
            r.put("created_at", OffsetDateTime.now(ZoneOffset.UTC));
            return r;
        }

        private Map<String, Object> enrollmentRow() {
            Map<String, Object> r = new LinkedHashMap<>();
            r.put("id", UUID.randomUUID());
            r.put("campaign_id", CAMPAIGN);
            r.put("customer_user_id", CUSTOMER);
            r.put("granted_at", OffsetDateTime.now(ZoneOffset.UTC));
            r.put("expires_at", OffsetDateTime.now(ZoneOffset.UTC).plusDays(30));
            r.put("package_snapshot", "{\"devices.total\":10}");
            r.put("source", "MANUAL");
            r.put("status", "ACTIVE");
            return r;
        }
    }
}
