package et.she.v3;

import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;

import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * The boot test that exercises the FULL application context (its twin,
 * {@link SuperAdminBootstrapTest}, shares the same fixture via
 * {@link FullBootIntegrationTestBase} — QUA-14 consolidated the duplicated
 * container + boot-requirements wiring there; what the fixture boots and
 * deliberately does not provide is documented on the base class).
 *
 * Why it exists: when Wave 2 (P0-4) merged, two @RestController classes had the
 * same simple name — et.she.v3.controller.AdminEntitlementController (new) and
 * et.she.v3.entitlement.AdminEntitlementController (pre-existing). Spring derives
 * default bean names from simple class names, so both claimed
 * 'adminEntitlementController' and startup died with
 * ConflictingBeanDefinitionException: master could not boot at all. The suite
 * stayed 88/88 green on that unbootable commit and 88/88 green after the fix,
 * because every other test is a @WebMvcTest slice or a unit test and never
 * assembles the whole component graph. "mvn clean verify green" did not mean
 * "the application runs". This test closes that gap: a boot failure of any kind
 * — duplicate bean names, unsatisfied dependencies, missing required config,
 * broken Flyway chain — fails the build.
 *
 * QUA-02 (2026-12): the boot is now also used to exercise the RLS tenant-
 * isolation policies against the REAL migrated schema — the register's
 * "RLS policies" test debt. Every tenant-carrying table (V1..V52) uses the
 * same canonical policy shape keyed on the app.tenant_id / app.is_platform_admin
 * GUCs that TenantContextInterceptor sets per transaction; this class pins
 * the mechanism on the root table: default-deny, tenant-scoped reads,
 * platform-admin visibility, and WITH CHECK blocking cross-tenant writes.
 */
class ApplicationBootSmokeTest extends FullBootIntegrationTestBase {

    @Autowired
    TestRestTemplate rest;

    @Autowired
    org.springframework.jdbc.core.JdbcTemplate jdbc;

    /** Tenant ids. A is the seeded default B2C tenant (V1); B exists only inside
     *  the RLS test's transaction and is rolled back. */
    private static final UUID TENANT_A = UUID.fromString("00000000-0000-0000-0000-000000000001");
    private static final UUID TENANT_B = UUID.fromString("0000000b-0000-0000-0000-00000000000b");
    private static final String RLS_PROBE_ROLE = "she_rls_probe";
    private static final String RLS_PROBE_PASSWORD = "rls_probe_pw";

    @Test
    void contextBoots_freshDatabaseMigrated_healthIsUp() {
        ResponseEntity<String> health = rest.getForEntity("/actuator/health", String.class);
        // UP requires the migrated DB (Hibernate validate passed) AND Redis to be
        // reachable — the aggregate is what the deploy health-wait checks on staging.
        assertThat(health.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(health.getBody()).contains("\"status\":\"UP\"");
    }

    @Test
    void adminEndpointsRejectUnauthenticatedRequests() {
        // 401 (not 404) proves the Wave 2 security chain is assembled in the real
        // app: the routes exist and demand an admin token.
        ResponseEntity<String> report =
                rest.getForEntity("/api/admin/entitlements/shadow-report", String.class);
        assertThat(report.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);

        ResponseEntity<String> users =
                rest.getForEntity("/api/admin/users", String.class);
        assertThat(users.getStatusCode()).isEqualTo(HttpStatus.UNAUTHORIZED);
    }

    /**
     * QUA-02 — RLS tenant isolation on the migrated schema.
     *
     * <p>The app's own container user is the Testcontainers bootstrap user and
     * therefore a SUPERUSER — and superusers bypass RLS entirely, FORCE or not.
     * That is exactly what production's {@code she_app} must NOT be (P0-5: no
     * BYPASSRLS, owns nothing — {@code she_migrate} owns the schema). So the
     * policies are exercised through a probe role that mirrors prod's
     * {@code she_app}: plain DML grants on the table, not the owner, not a
     * superuser.</p>
     *
     * <p>All work happens in transactions that are rolled back, so the probe
     * leaves no rows behind for the other tests in this class.</p>
     */
    @Test
    void rlsTenantIsolation_defaultDeny_perTenantScopes_andPlatformAdminSeesAll() throws Exception {
        // --- create the probe role (idempotent across reruns on a warm volume) ---
        // Revoke first so DROP ROLE cannot fail on left-over grants from a run
        // that crashed between GRANT and its finally block. Both grants made
        // below must be revoked: privileges on tenants AND USAGE ON SCHEMA
        // public (either alone makes DROP ROLE fail with 2BP01).
        try {
            jdbc.execute("REVOKE ALL ON tenants FROM " + RLS_PROBE_ROLE);
            jdbc.execute("REVOKE ALL ON SCHEMA public FROM " + RLS_PROBE_ROLE);
        } catch (org.springframework.dao.DataAccessException roleAbsent) {
            // role does not exist yet — fresh database
        }
        jdbc.execute("DROP ROLE IF EXISTS " + RLS_PROBE_ROLE);
        jdbc.execute("CREATE ROLE " + RLS_PROBE_ROLE + " LOGIN PASSWORD '" + RLS_PROBE_PASSWORD + "'");
        jdbc.execute("GRANT USAGE ON SCHEMA public TO " + RLS_PROBE_ROLE);
        // Same DML set the migrations grant prod's she_app on tenants (V1).
        jdbc.execute("GRANT SELECT, INSERT, UPDATE, DELETE ON tenants TO " + RLS_PROBE_ROLE);

        String url = "jdbc:postgresql://" + POSTGRES.getHost() + ":" + POSTGRES.getMappedPort(5432) + "/she_v3";
        try (java.sql.Connection probe = java.sql.DriverManager.getConnection(
                url, RLS_PROBE_ROLE, RLS_PROBE_PASSWORD)) {
            probe.setAutoCommit(false);

            // 1. DEFAULT-DENY: no app.tenant_id set -> current_setting(..., true)
            //    returns NULL -> policy filters every row, even though the
            //    default tenant IS seeded (Flyway ran as the superuser).
            assertThat(countVisibleTenants(probe, null, false)).isZero();

            // 2. TENANT SCOPE: as tenant A, exactly one row — A itself.
            assertThat(countVisibleTenants(probe, TENANT_A, false)).isEqualTo(1);

            // 3. PLATFORM ADMIN WINDOW (registration/login bootstrap,
            //    setRlsGucsForTenantLookup): is_platform_admin='on' alone sees all.
            assertThat(countVisibleTenants(probe, null, true)).isEqualTo(1);

            // 4. WITH CHECK blocks cross-tenant writes: as tenant A, inserting a
            //    row whose id belongs to tenant B must fail the policy.
            try (java.sql.Statement st = probe.createStatement()) {
                st.execute("SET LOCAL app.tenant_id = '" + TENANT_A + "'");
                st.execute("SET LOCAL app.is_platform_admin = 'off'");
                org.assertj.core.api.Assertions
                        .assertThatThrownBy(() -> st.executeUpdate(
                                "INSERT INTO tenants (id, name, subdomain, plan, status) VALUES ('"
                                        + TENANT_B + "', 'RLS Probe B', 'rls-probe-b', 'B2C_FREE', 'ACTIVE')"))
                        .isInstanceOf(java.sql.SQLException.class)
                        .hasMessageContaining("row-level security");
            }
            probe.rollback();

            // 5. As platform admin the insert succeeds; re-scoping to tenant B
            //    mid-transaction (SET LOCAL is re-settable) shows only B's row.
            try (java.sql.Statement st = probe.createStatement()) {
                st.execute("SET LOCAL app.is_platform_admin = 'on'");
                st.executeUpdate("INSERT INTO tenants (id, name, subdomain, plan, status) VALUES ('"
                        + TENANT_B + "', 'RLS Probe B', 'rls-probe-b', 'B2C_FREE', 'ACTIVE')");
                // Re-scope: plain tenant B now (admin off).
                st.execute("SET LOCAL app.tenant_id = '" + TENANT_B + "'");
                st.execute("SET LOCAL app.is_platform_admin = 'off'");
                try (java.sql.ResultSet rs = st.executeQuery("SELECT count(*) FROM tenants")) {
                    assertThat(rs.next()).isTrue();
                    assertThat(rs.getInt(1)).isEqualTo(1);
                }
            }
            probe.rollback(); // leave nothing behind for the health checks
        } finally {
            jdbc.execute("REVOKE ALL ON tenants FROM " + RLS_PROBE_ROLE);
            jdbc.execute("REVOKE ALL ON SCHEMA public FROM " + RLS_PROBE_ROLE);
            jdbc.execute("DROP ROLE IF EXISTS " + RLS_PROBE_ROLE);
        }
    }

    /** One scoped read of tenants: sets the same GUCs TenantContextInterceptor
     *  sets, counts visible rows, rolls back. */
    private int countVisibleTenants(java.sql.Connection probe, UUID tenantId, boolean platformAdmin)
            throws java.sql.SQLException {
        try (java.sql.Statement st = probe.createStatement()) {
            if (tenantId != null) {
                st.execute("SET LOCAL app.tenant_id = '" + tenantId + "'");
            }
            st.execute("SET LOCAL app.is_platform_admin = " + (platformAdmin ? "'on'" : "'off'"));
            try (java.sql.ResultSet rs = st.executeQuery("SELECT count(*) FROM tenants")) {
                rs.next();
                return rs.getInt(1);
            }
        } finally {
            probe.rollback();
        }
    }
}
