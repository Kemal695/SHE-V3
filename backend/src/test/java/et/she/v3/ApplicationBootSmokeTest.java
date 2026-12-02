package et.she.v3;

import com.redis.testcontainers.RedisContainer;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;
import org.testcontainers.containers.PostgreSQLContainer;
import org.testcontainers.junit.jupiter.Container;
import org.testcontainers.junit.jupiter.Testcontainers;
import org.testcontainers.utility.DockerImageName;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.Objects;
import java.util.UUID;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * The only test in the suite that boots the FULL application context.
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
 * What it boots:
 *   - Postgres from the same image the stack actually uses
 *     (infra/docker-compose.yml: timescale/timescaledb:2.17.2-pg16) — the
 *     migrations need TimescaleDB TSL functions (add_retention_policy,
 *     add_continuous_aggregate_policy in V18/V23-V26/V29), so a vanilla
 *     postgres container fails on purpose; a fresh database is migrated from
 *     zero by Flyway, then Hibernate validates every @Entity against it
 *     (spring.jpa.hibernate.ddl-auto=validate) — this is the exact sequence a
 *     first deploy to an empty environment performs.
 *   - Redis (redis:7.4-alpine, same image as compose) for the Redis health
 *     indicator and the rate-limit filter path.
 *
 * What it deliberately does NOT provide (and why the boot still succeeds):
 *   - MQTT/EMQX: MqttSubscriberService.start() catches the initial connect
 *     failure and retries on a watchdog — by design, the backend must come up
 *     without a broker. The MQTT beans are still created, so wiring bugs in
 *     them fail here; only the live broker session is uncovered.
 *   - step-ca / MinIO: StepCaClient builds its WebClient eagerly but makes no
 *     calls at startup; MinIO is lazy. The CA health indicator degrades to
 *     "assumed-up" rather than DOWN.
 *
 * Docker is required to run this class. On machines without Docker it is
 * skipped (not failed) via disabledWithoutDocker — CI runners have Docker, so
 * the guarantee is enforced exactly where merges are decided.
 *
 * QUA-02 (2026-12): the boot is now also used to exercise the RLS tenant-
 * isolation policies against the REAL migrated schema — the register's
 * "RLS policies" test debt. Every tenant-carrying table (V1..V52) uses the
 * same canonical policy shape keyed on the app.tenant_id / app.is_platform_admin
 * GUCs that TenantContextInterceptor sets per transaction; this class pins
 * the mechanism on the root table: default-deny, tenant-scoped reads,
 * platform-admin visibility, and WITH CHECK blocking cross-tenant writes.
 */
@Testcontainers(disabledWithoutDocker = true)
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
class ApplicationBootSmokeTest {

    /** Same image as infra/docker-compose.yml — TimescaleDB is required by the migrations. */
    @Container
    @ServiceConnection
    static final PostgreSQLContainer<?> POSTGRES =
            new PostgreSQLContainer<>(
                    // PostgreSQLContainer refuses an image it does not recognise, and
                    // Timescale's image is not one of its known postgres tags. Without
                    // this the class fails at initialisation:
                    //   IllegalStateException: Failed to verify that image
                    //   'timescale/timescaledb:2.17.2-pg16' is a compatible substitute
                    //   for 'postgres'
                    // The declaration belongs on the DockerImageName (there is no such
                    // method on the container). It is a real PostgreSQL 16 — TimescaleDB
                    // is an extension plus preloaded libraries — so this is honest.
                    DockerImageName.parse("timescale/timescaledb:2.17.2-pg16")
                            .asCompatibleSubstituteFor("postgres"))
                    .withDatabaseName("she_v3")
                    .withUsername("she_app")
                    .withPassword("ChangeMeLocal");

    /** Same image as infra/docker-compose.yml. */
    @Container
    @ServiceConnection
    static final RedisContainer REDIS = new RedisContainer("redis:7.4-alpine");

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

    /**
     * The properties a real deployment supplies via /etc/she/env/spring-backend.env.
     * Everything here is throwaway test material — no production secret is implied.
     */
    @DynamicPropertySource
    static void bootRequirements(DynamicPropertyRegistry registry) throws Exception {
        // --- JWT (Ed25519): JwtService loads the private key eagerly from a FILE
        // (Files.readAllBytes — no classpath: support), so the committed test keypair
        // (regenerated on every CI run by the workflow's openssl step) is copied to a
        // temp file, and the JWKS is built from the matching .pub so the pair always
        // matches regardless of what the generator produced this run.
        byte[] pem = Objects.requireNonNull(
                ApplicationBootSmokeTest.class.getResourceAsStream("/keys/jwt_ed25519.pem")).readAllBytes();
        Path pemFile = Files.createTempFile("boot-smoke-jwt", ".pem");
        Files.write(pemFile, pem);
        // Normalise line endings BEFORE escaping. On Windows the PEM carries CRLF;
        // escaping only "\n" leaves a raw CR inside the JSON string and Jackson
        // rejects the whole property:
        //   JsonParseException: Illegal unquoted character ((CTRL-CHAR, code 13))
        //   -> JwtService "Failed to initialize JWT keys"
        // CI is Linux, so this only ever failed for a developer on Windows — which
        // is exactly where the guard most needs to work.
        String pub = new String(Objects.requireNonNull(
                ApplicationBootSmokeTest.class.getResourceAsStream("/keys/jwt_ed25519.pub"))
                .readAllBytes(), StandardCharsets.UTF_8)
                .replace("\r\n", "\n")
                .replace("\r", "\n")
                .trim();
        String jwks = "[{\"kid\":\"boot-smoke\",\"public_key_pem\":\""
                + pub.replace("\n", "\\n") + "\\n\"}]";
        registry.add("she.jwt.signing-private-key-path", () -> pemFile.toString());
        registry.add("she.jwt.signing-key-id", () -> "boot-smoke");
        registry.add("she.jwt.signing-public-keys-json", () -> jwks);

        // --- KEK (base64 AES key material). TotpCryptoService now validates at
        // startup that this decodes to exactly 32 bytes and fails the context if
        // it does not, so the old 34-byte literal broke this test on any machine
        // where the container classes actually run.
        registry.add("she.security.kek", () -> "Ym9vdC1zbW9rZS1rZXktMzItYnl0ZXMtbG9uZy1wYWQ=");

        // --- step-ca: StepCaClient's @PostConstruct reads the provisioner password
        // file or the context dies. Any file content works — no CA call happens at boot.
        Path provisionerPassword = Files.createTempFile("boot-smoke-ca", ".txt");
        Files.write(provisionerPassword, "boot-smoke\n".getBytes(StandardCharsets.UTF_8));
        registry.add("she.ca.provisioner-password-file", () -> provisionerPassword.toString());

        // --- Flyway migrates with its own user in application.yml
        // (SPRING_DATASOURCE_MIGRATION_USERNAME, default she_migrate) which does not
        // exist in the container; point it at the container's superuser so the full
        // chain — including CREATE EXTENSION timescaledb — can run.
        registry.add("spring.flyway.user", () -> "she_app");
        registry.add("spring.flyway.password", () -> "ChangeMeLocal");

        // --- The container's Redis has no password; application.yml defaults the
        // password to ChangeMeLocal, and AUTH against a passwordless server errors.
        registry.add("spring.data.redis.password", () -> "");

        // --- Tomcat access log directory defaults to /var/log/she, which a CI
        // runner (or any unprivileged host) cannot create.
        registry.add("server.tomcat.accesslog.directory",
                () -> System.getProperty("java.io.tmpdir") + "/she-boot-smoke-access-log");
    }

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
                                        + TENANT_B + "', 'RLS Probe B', 'rls-probe-b', 'B2C-FREE', 'ACTIVE')"))
                        .isInstanceOf(java.sql.SQLException.class)
                        .hasMessageContaining("row-level security");
            }
            probe.rollback();

            // 5. As platform admin the insert succeeds; re-scoping to tenant B
            //    mid-transaction (SET LOCAL is re-settable) shows only B's row.
            try (java.sql.Statement st = probe.createStatement()) {
                st.execute("SET LOCAL app.is_platform_admin = 'on'");
                st.executeUpdate("INSERT INTO tenants (id, name, subdomain, plan, status) VALUES ('"
                        + TENANT_B + "', 'RLS Probe B', 'rls-probe-b', 'B2C-FREE', 'ACTIVE')");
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
