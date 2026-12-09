package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import com.fasterxml.jackson.databind.ObjectMapper;
import org.junit.jupiter.api.DisplayName;
import org.junit.jupiter.api.Test;
import org.mockito.ArgumentCaptor;
import org.mockito.ArgumentMatchers;

import java.math.BigDecimal;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.mockito.ArgumentMatchers.any;
import static org.mockito.ArgumentMatchers.anyString;
import static org.mockito.ArgumentMatchers.contains;
import static org.mockito.ArgumentMatchers.eq;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.never;
import static org.mockito.Mockito.verify;
import static org.mockito.Mockito.when;

/**
 * Plan offering management (2026-12-10): the draft → edit → publish → apply
 * flow that replaces hand-written version migrations.
 *
 * <p>The invariants under test are the ones a bad edit would break silently:
 * published history is immutable (D-06), entitlement keys come from the
 * catalog (D-17), values are typed and absolute (D-14), and a BREAKING version
 * never reaches existing subscribers without an explicit confirmation.
 */
class PlanAdminServiceTest {

    private final JdbcTemplateStub jdbc = new JdbcTemplateStub();
    private final PlanPublishService svc =
            new PlanPublishService(jdbc.mock, new ObjectMapper());

    private static final String PLAN = "plan_premium";
    private static final String NEWEST_ENTS =
            "{\"devices.total\":40,\"energy.exports\":true}";

    private static PlanPublishService.CreateVersionRequest create(
            String changeType, Map<String, Object> ents) {
        return new PlanPublishService.CreateVersionRequest(
                changeType, null, ents, null, null);
    }

    // ── createDraftVersion ─────────────────────────────────────────────────────

    @Test
    @DisplayName("create clones the newest version's entitlements when none are supplied")
    void createClonesNewest() {
        jdbc.maxVersion = 2;
        jdbc.newestEntitlements = NEWEST_ENTS;

        svc.createDraftVersion(PLAN, create("ADDITIVE", null));

        var captor = ArgumentCaptor.forClass(Object[].class);
        verify(jdbc.mock).update(contains("INSERT INTO plan_versions"), captor.capture());
        Object[] args = captor.getValue();
        assertEquals(PLAN, args[0]);
        assertEquals(3, args[1]);                       // next version number
        assertEquals("ADDITIVE", args[2]);
        assertEquals("Draft prepared from v2", args[3]); // changelog default
        assertEquals(NEWEST_ENTS, args[4]);             // cloned entitlements
    }

    @Test
    @DisplayName("create stores explicit entitlements normalised, at max+1")
    void createStoresExplicit() {
        jdbc.maxVersion = 2;
        Map<String, Object> ents = new LinkedHashMap<>();
        ents.put("devices.total", 50);
        ents.put("voice.custom_commands", true);

        svc.createDraftVersion(PLAN,
                new PlanPublishService.CreateVersionRequest(
                        "BREAKING", "Reduce devices", ents,
                        new BigDecimal("900.00"), null));

        var captor = ArgumentCaptor.forClass(Object[].class);
        verify(jdbc.mock).update(contains("INSERT INTO plan_versions"), captor.capture());
        Object[] args = captor.getValue();
        assertEquals(3, args[1]);
        assertEquals("BREAKING", args[2]);
        assertEquals("Reduce devices", args[3]);
        assertEquals("{\"devices.total\":50,\"voice.custom_commands\":true}", args[4]);
        assertEquals(new BigDecimal("900.00"), args[5]);
    }

    @Test
    @DisplayName("create rejects an unknown entitlement key with 422 (D-17)")
    void createRejectsUnknownKey() {
        jdbc.maxVersion = 2;
        SheException e = assertThrows(SheException.class, () ->
                svc.createDraftVersion(PLAN,
                        create("ADDITIVE", Map.of("not.a.key", 1))));
        assertEquals(422, e.getHttpStatus());
        assertTrue(e.getMessage().contains("not.a.key"));
    }

    @Test
    @DisplayName("create rejects a boolean value on a NUMBER key (D-14)")
    void createRejectsTypeMismatch() {
        jdbc.maxVersion = 2;
        SheException e = assertThrows(SheException.class, () ->
                svc.createDraftVersion(PLAN,
                        create("ADDITIVE", Map.of("devices.total", true))));
        assertEquals(422, e.getHttpStatus());
    }

    @Test
    @DisplayName("create rejects numbers below -1: -1 is the only legal negative")
    void createRejectsBelowMinusOne() {
        jdbc.maxVersion = 2;
        assertThrows(SheException.class, () ->
                svc.createDraftVersion(PLAN,
                        create("ADDITIVE", Map.of("devices.total", -2))));
    }

    @Test
    @DisplayName("create refuses a second open draft — one work-in-progress per plan")
    void createRefusesSecondDraft() {
        jdbc.maxVersion = 2;
        jdbc.openDrafts = 1;
        SheException e = assertThrows(SheException.class, () ->
                svc.createDraftVersion(PLAN, create("ADDITIVE", null)));
        assertEquals(409, e.getHttpStatus());
        verify(jdbc.mock, never()).update(contains("INSERT INTO plan_versions"),
                any(Object[].class));
    }

    @Test
    @DisplayName("create 404s for an unknown plan")
    void createUnknownPlan() {
        jdbc.planExists = false;
        SheException e = assertThrows(SheException.class, () ->
                svc.createDraftVersion(PLAN, create("ADDITIVE", null)));
        assertEquals(404, e.getHttpStatus());
    }

    @Test
    @DisplayName("create rejects a changeType that is neither ADDITIVE nor BREAKING")
    void createRejectsChangeType() {
        jdbc.maxVersion = 2;
        SheException e = assertThrows(SheException.class, () ->
                svc.createDraftVersion(PLAN, create("MYSTERY", null)));
        assertEquals(422, e.getHttpStatus());
    }

    @Test
    @DisplayName("create on a plan with no versions demands an explicit entitlements map")
    void createWithoutVersionsNeedsEntitlements() {
        jdbc.maxVersion = null;
        SheException e = assertThrows(SheException.class, () ->
                svc.createDraftVersion(PLAN, create("ADDITIVE", null)));
        assertEquals(422, e.getHttpStatus());
    }

    // ── updateDraftVersion ─────────────────────────────────────────────────────

    @Test
    @DisplayName("update refuses a published version — history is immutable (D-06)")
    void updateRefusesPublished() {
        jdbc.versionPublishedAt = OffsetDateTime.now(ZoneOffset.UTC);
        SheException e = assertThrows(SheException.class, () ->
                svc.updateDraftVersion(PLAN, 2, new PlanPublishService.UpdateVersionRequest(
                        null, null, Map.of("devices.total", 60), null, null)));
        assertEquals(409, e.getHttpStatus());
        verify(jdbc.mock, never()).update(anyString(), any(Object[].class));
    }

    @Test
    @DisplayName("update touches only the fields the request carries")
    void updateIsPartial() {
        svc.updateDraftVersion(PLAN, 3, new PlanPublishService.UpdateVersionRequest(
                null, null, Map.of("devices.total", 60), null, null));
        verify(jdbc.mock).update(contains("SET entitlements"), any(Object[].class));
        verify(jdbc.mock, never()).update(contains("SET changelog"), any(Object[].class));
        verify(jdbc.mock, never()).update(contains("SET change_type"), any(Object[].class));
        verify(jdbc.mock, never()).update(contains("SET price_etb"), any(Object[].class));
    }

    // ── deleteDraftVersion ─────────────────────────────────────────────────────

    @Test
    @DisplayName("delete refuses a published version; drafts can be removed")
    void deleteRules() {
        jdbc.versionPublishedAt = OffsetDateTime.now(ZoneOffset.UTC);
        SheException published = assertThrows(SheException.class, () ->
                svc.deleteDraftVersion(PLAN, 2));
        assertEquals(409, published.getHttpStatus());

        jdbc.versionPublishedAt = null;
        svc.deleteDraftVersion(PLAN, 3);
        verify(jdbc.mock).update(contains("DELETE FROM plan_versions"), any(Object[].class));
    }

    // ── applyToSubscribers ─────────────────────────────────────────────────────

    @Test
    @DisplayName("apply refuses a draft — publish first")
    void applyRefusesDraft() {
        jdbc.versionPublishedAt = null;
        SheException e = assertThrows(SheException.class, () ->
                svc.applyToSubscribers(PLAN, 3,
                        new PlanPublishService.ApplyRequest(null)));
        assertEquals(409, e.getHttpStatus());
    }

    @Test
    @DisplayName("apply on a BREAKING version demands confirmBreaking (grandfather default)")
    void applyNeedsBreakingConfirmation() {
        jdbc.versionPublishedAt = OffsetDateTime.now(ZoneOffset.UTC);
        jdbc.versionChangeType = "BREAKING";
        SheException e = assertThrows(SheException.class, () ->
                svc.applyToSubscribers(PLAN, 3,
                        new PlanPublishService.ApplyRequest(null)));
        assertEquals(422, e.getHttpStatus());
        verify(jdbc.mock, never()).update(contains("UPDATE subscriptions"),
                any(Object[].class));
    }

    @Test
    @DisplayName("apply migrates subscribers older than the version and reports the count")
    void applyMigrates() {
        jdbc.versionPublishedAt = OffsetDateTime.now(ZoneOffset.UTC);
        jdbc.versionChangeType = "ADDITIVE";
        jdbc.applyMigrated = 7;

        Map<String, Object> out = svc.applyToSubscribers(PLAN, 3,
                new PlanPublishService.ApplyRequest(null));

        verify(jdbc.mock).update(contains("plan_version < ?"), any(Object[].class));
        assertEquals(7, out.get("migrated"));
    }

    @Test
    @DisplayName("apply on a BREAKING version works once confirmed")
    void applyBreakingWhenConfirmed() {
        jdbc.versionPublishedAt = OffsetDateTime.now(ZoneOffset.UTC);
        jdbc.versionChangeType = "BREAKING";
        jdbc.applyMigrated = 4;

        Map<String, Object> out = svc.applyToSubscribers(PLAN, 3,
                new PlanPublishService.ApplyRequest(true));
        assertEquals(4, out.get("migrated"));
    }

    // ── deprecate / restore ────────────────────────────────────────────────────

    @Test
    @DisplayName("the Free tier cannot be deprecated — it is everyone's fallback")
    void deprecateRefusesFree() {
        jdbc.planTier = "FREE";
        SheException e = assertThrows(SheException.class, () ->
                svc.deprecate(PLAN));
        assertEquals(422, e.getHttpStatus());
    }

    @Test
    @DisplayName("deprecate flips status; restore flips it back")
    void deprecateAndRestore() {
        svc.deprecate(PLAN);
        verify(jdbc.mock).update(contains("UPDATE plans SET status"),
                eq("DEPRECATED"), eq(PLAN));

        svc.restore(PLAN);
        verify(jdbc.mock).update(contains("UPDATE plans SET status"),
                eq("ACTIVE"), eq(PLAN));
    }

    // ── publish (regression) ───────────────────────────────────────────────────

    @Test
    @DisplayName("publish still refuses a versionless price on non-custom plans")
    void publishRequiresPrice() {
        jdbc.versionPublishedAt = null;
        jdbc.versionPriceEtb = null;
        jdbc.customPricing = false;
        SheException e = assertThrows(SheException.class, () ->
                svc.publish(PLAN, 3, null, null, java.util.UUID.randomUUID()));
        assertEquals(422, e.getHttpStatus());
    }

    @Test
    @DisplayName("publish still refuses an already-published version")
    void publishRefusesRepublish() {
        jdbc.versionPublishedAt = OffsetDateTime.now(ZoneOffset.UTC);
        jdbc.versionPriceEtb = new BigDecimal("900.00");
        SheException e = assertThrows(SheException.class, () ->
                svc.publish(PLAN, 2, null, null, java.util.UUID.randomUUID()));
        assertEquals(409, e.getHttpStatus());
    }

    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Minimal JdbcTemplate stand-in in the CampaignServiceTest tradition: reads
     * are answered by inspecting the SQL, so tests state intent ("version 2 is
     * published, BREAKING") instead of stubbing overloads.
     */
    private static final class JdbcTemplateStub {
        final org.springframework.jdbc.core.JdbcTemplate mock =
                mock(org.springframework.jdbc.core.JdbcTemplate.class);

        boolean planExists = true;
        String planTier = "PREMIUM";
        boolean customPricing = false;
        String legacyPlan = "b2c_premium";

        Integer maxVersion = 2;
        int openDrafts = 0;
        String newestEntitlements = NEWEST_ENTS;

        // the one version requireVersion()/publish() see
        String versionChangeType = "ADDITIVE";
        OffsetDateTime versionPublishedAt = null;      // null = draft
        BigDecimal versionPriceEtb = new BigDecimal("900.00");

        int applyMigrated = 0;

        JdbcTemplateStub() {
            when(this.mock.queryForMap(anyString(), any(Object[].class)))
                    .thenAnswer(inv -> {
                        if (!planExists) {
                            throw new org.springframework.dao.EmptyResultDataAccessException(1);
                        }
                        String sql = inv.getArgument(0);
                        Map<String, Object> row = new LinkedHashMap<>();
                        if (sql.contains("legacy_plan")) {          // requirePlan
                            row.put("id", PLAN);
                            row.put("tier", planTier);
                            row.put("name", "Premium");
                            row.put("status", "ACTIVE");
                            row.put("custom_pricing", customPricing);
                            row.put("legacy_plan", legacyPlan);
                        } else {                                     // publish's plan row
                            row.put("custom_pricing", customPricing);
                            row.put("status", "ACTIVE");
                        }
                        return row;
                    });

            when(this.mock.queryForList(anyString(), any(Object[].class)))
                    .thenAnswer(inv -> answerList(inv.getArgument(0)));

            when(this.mock.queryForList(anyString(), eq(String.class),
                    ArgumentMatchers.<Object>any()))
                    .thenAnswer(inv -> List.of(newestEntitlements)); // clone source

            when(this.mock.queryForObject(contains("max(version)"),
                    eq(Integer.class), ArgumentMatchers.<Object>any()))
                    .thenAnswer(inv -> maxVersion);

            when(this.mock.queryForObject(contains("published_at IS NULL"),
                    eq(Integer.class), ArgumentMatchers.<Object>any()))
                    .thenAnswer(inv -> openDrafts);

            when(this.mock.update(contains("UPDATE subscriptions"),
                    any(Object[].class)))
                    .thenAnswer(inv -> applyMigrated);
        }

        private List<Map<String, Object>> answerList(String sql) {
            if (sql.contains("SELECT version, change_type")) {       // requireVersion
                Map<String, Object> row = new LinkedHashMap<>();
                row.put("version", 2);
                row.put("change_type", versionChangeType);
                row.put("changelog", "Existing");
                row.put("price_etb", versionPriceEtb);
                row.put("published_at", versionPublishedAt);
                return List.of(row);
            }
            if (sql.contains("price_etb, published_at")) {           // publish's version row
                Map<String, Object> row = new LinkedHashMap<>();
                row.put("price_etb", versionPriceEtb);
                row.put("published_at", versionPublishedAt);
                return List.of(row);
            }
            if (sql.contains("SELECT p.name")) {                     // versionDetail
                Map<String, Object> row = new LinkedHashMap<>();
                row.put("name", "Premium");
                row.put("status", "ACTIVE");
                row.put("custom_pricing", customPricing);
                row.put("legacy_plan", legacyPlan);
                row.put("change_type", "ADDITIVE");
                row.put("changelog", "Detail");
                row.put("ents", newestEntitlements);
                row.put("price_etb", versionPriceEtb);
                row.put("price_etb_annual", null);
                row.put("published_at", versionPublishedAt);
                row.put("subs", 12L);
                return List.of(row);
            }
            if (sql.contains("GROUP BY plan_version")) {             // subscribers
                return List.of(
                        Map.of("version", 2, "status", "ACTIVE", "count", 12L),
                        Map.of("version", 1, "status", "ACTIVE", "count", 3L));
            }
            return List.of();
        }
    }
}
