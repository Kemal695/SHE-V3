package et.she.v3;

import com.redis.testcontainers.RedisContainer;
import org.springframework.boot.test.context.SpringBootTest;
import org.springframework.boot.testcontainers.service.connection.ServiceConnection;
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

/**
 * Shared boot fixture for the full-application-context tests (QUA-14: the two
 * boot classes each carried a near-identical copy of this wiring, drifting in
 * kid names, temp-file prefixes and comments).
 *
 * What a subclass gets:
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
 *   - The properties a real deployment supplies via /etc/she/env/spring-backend.env
 *     (JWT keypair, KEK, step-ca provisioner password file, Flyway user,
 *     passwordless Redis, writable access-log dir). Everything here is
 *     throwaway test material — no production secret is implied.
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
 * Docker is required. Without it the class is skipped (not failed) via
 * disabledWithoutDocker — CI runners have Docker, so the guarantee is enforced
 * exactly where merges are decided. A subclass adds only its OWN properties
 * via another @DynamicPropertySource method; both are merged.
 */
@Testcontainers(disabledWithoutDocker = true)
@SpringBootTest(webEnvironment = SpringBootTest.WebEnvironment.RANDOM_PORT)
abstract class FullBootIntegrationTestBase {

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
                    // method on the container). It's a real PostgreSQL 16 — TimescaleDB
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

    @DynamicPropertySource
    static void bootRequirements(DynamicPropertyRegistry registry) throws Exception {
        // --- JWT (Ed25519): JwtService loads the private key eagerly from a FILE
        // (Files.readAllBytes — no classpath: support), so the committed test keypair
        // (regenerated on every CI run by the workflow's openssl step) is copied to a
        // temp file, and the JWKS is built from the matching .pub so the pair always
        // matches regardless of what the generator produced this run.
        byte[] pem = Objects.requireNonNull(
                FullBootIntegrationTestBase.class.getResourceAsStream("/keys/jwt_ed25519.pem")).readAllBytes();
        Path pemFile = Files.createTempFile("boot-it-jwt", ".pem");
        Files.write(pemFile, pem);
        // Normalise line endings BEFORE escaping. On Windows the PEM carries CRLF;
        // escaping only "\n" leaves a raw CR inside the JSON string and Jackson
        // rejects the whole property:
        //   JsonParseException: Illegal unquoted character ((CTRL-CHAR, code 13))
        //   -> JwtService "Failed to initialize JWT keys"
        // CI is Linux, so this only ever failed for a developer on Windows — which
        // is exactly where the guard most needs to work.
        String pub = new String(Objects.requireNonNull(
                FullBootIntegrationTestBase.class.getResourceAsStream("/keys/jwt_ed25519.pub"))
                .readAllBytes(), StandardCharsets.UTF_8)
                .replace("\r\n", "\n")
                .replace("\r", "\n")
                .trim();
        String jwks = "[{\"kid\":\"boot-it\",\"public_key_pem\":\""
                + pub.replace("\n", "\\n") + "\\n\"}]";
        registry.add("she.jwt.signing-private-key-path", () -> pemFile.toString());
        registry.add("she.jwt.signing-key-id", () -> "boot-it");
        registry.add("she.jwt.signing-public-keys-json", () -> jwks);

        // --- KEK (base64 AES key material). TotpCryptoService validates at
        // startup that this decodes to exactly 32 bytes and fails the context if
        // it does not, so the old 34-byte literal broke this test on any machine
        // where the container classes actually run.
        registry.add("she.security.kek", () -> "Ym9vdC1zbW9rZS1rZXktMzItYnl0ZXMtbG9uZy1wYWQ=");

        // --- step-ca: StepCaClient's @PostConstruct reads the provisioner password
        // file or the context dies. Any file content works — no CA call happens at boot.
        Path provisionerPassword = Files.createTempFile("boot-it-ca", ".txt");
        Files.write(provisionerPassword, "boot-it\n".getBytes(StandardCharsets.UTF_8));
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
                () -> System.getProperty("java.io.tmpdir") + "/she-boot-it-access-log");
    }
}
