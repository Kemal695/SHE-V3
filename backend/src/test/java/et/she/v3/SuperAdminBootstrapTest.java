package et.she.v3;

import com.jayway.jsonpath.DocumentContext;
import com.jayway.jsonpath.JsonPath;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.boot.test.web.client.TestRestTemplate;
import org.springframework.http.HttpEntity;
import org.springframework.http.HttpHeaders;
import org.springframework.http.HttpMethod;
import org.springframework.http.HttpStatus;
import org.springframework.http.ResponseEntity;
import org.springframework.test.context.DynamicPropertyRegistry;
import org.springframework.test.context.DynamicPropertySource;

import java.util.Map;

import static org.assertj.core.api.Assertions.assertThat;

/**
 * Wave 4b: the SUPER_ADMIN bootstrapper, proven end-to-end on a REAL boot —
 * fresh database, full context, real RLS GUCs and transactions — not just in
 * unit tests with mocks. This is the exact sequence V3-DEVELOPER-SETUP §2.3
 * now prescribes instead of
 * {@code UPDATE users SET platform_role='SUPER_ADMIN'} via psql.
 *
 * <p>Containers and boot requirements come from {@link FullBootIntegrationTestBase}
 * (QUA-14 — this class used to carry a drifting copy); the two properties below
 * are the only additions this test needs.</p>
 *
 * <p>What one test method proves, in order:</p>
 * <ol>
 *   <li>the runner created the configured account through the REAL
 *       registration path on an empty database and promoted it — visible as
 *       an {@code auth.register} row (actor USER) followed by an
 *       {@code admin.user.platform_role_changed} row with actor SYSTEM;</li>
 *   <li>the configured password actually logs in (the hash the runner left
 *       behind is the one it promised);</li>
 *   <li>the login token carries platform_role=SUPER_ADMIN (checked twice:
 *       /auth/me says so, and the memo endpoint — SUPER_ADMIN-only since
 *       Wave 3b — accepts it);</li>
 *   <li>the out-of-band memo endpoint records into the same chain, as
 *       SUPER_ADMIN, and everything is readable back through the admin API.</li>
 * </ol>
 */
class SuperAdminBootstrapTest extends FullBootIntegrationTestBase {

    private static final String BOOTSTRAP_EMAIL = "admin@local.test";
    private static final String BOOTSTRAP_PASSWORD = "ChangeMe!123";
    private static final String MEMO_TEXT =
            "SUPER_ADMIN granted to admin@local.test via the bootstrapper, replacing direct SQL";

    @Autowired
    TestRestTemplate rest;

    /** The two properties this test exists for: the runner must fire at
     *  startup, on a database where the account does NOT exist yet. Everything
     *  else (JWT pair, KEK, step-ca file, Flyway user, Redis, access-log dir)
     *  comes from the shared base class. */
    @DynamicPropertySource
    static void bootstrapTarget(DynamicPropertyRegistry registry) {
        registry.add("she.bootstrap.super-admin.email", () -> BOOTSTRAP_EMAIL);
        registry.add("she.bootstrap.super-admin.password", () -> BOOTSTRAP_PASSWORD);
    }

    @Test
    void bootstrapsLoginableSuperAdmin_whoseMemoEntersTheHashChain() {
        // 1. Login with the CONFIGURED password against a database that was
        //    empty at boot: if the runner had not created the account and set
        //    this exact password, this is 401.
        ResponseEntity<String> login = rest.postForEntity("/api/v3/auth/login",
                Map.of("email", BOOTSTRAP_EMAIL, "password", BOOTSTRAP_PASSWORD), String.class);
        assertThat(login.getStatusCode()).isEqualTo(HttpStatus.OK);
        String jwt = JsonPath.parse(login.getBody()).read("$.data.access_token");

        // 2. The token really is SUPER_ADMIN — checked by the app itself.
        ResponseEntity<String> me = exchange("/api/v3/auth/me", jwt, HttpMethod.GET, null);
        assertThat(me.getStatusCode()).isEqualTo(HttpStatus.OK);
        String role = JsonPath.parse(me.getBody()).read("$.data.user.platform_role", String.class);
        String meEmail = JsonPath.parse(me.getBody()).read("$.data.user.email", String.class);
        assertThat(role).isEqualTo("SUPER_ADMIN");
        assertThat(meEmail).isEqualTo(BOOTSTRAP_EMAIL);

        // 3. The SUPER_ADMIN-only memo endpoint accepts the token (Wave 3b
        //    returns 403 for anything less) and records into the chain.
        ResponseEntity<String> memo = exchange("/api/admin/audit-log/memo", jwt, HttpMethod.POST,
                Map.of("text", MEMO_TEXT, "occurred_at", "2026-11-30T09:15:00Z"));
        assertThat(memo.getStatusCode()).isEqualTo(HttpStatus.OK);
        assertThat(memo.getBody()).contains("\"action\":\"admin.audit.memo\"");

        // 4. The chain reads back through the admin API, newest evidence first:
        //    the runner's promotion (actor SYSTEM), the registration it used
        //    (actor USER), and the memo (actor SUPER_ADMIN).
        DocumentContext promotion = auditRow(jwt, "admin.user.platform_role_changed");
        assertThat(promotion.read("$.data[0].actor_type", String.class)).isEqualTo("SYSTEM");
        assertThat(promotion.read("$.data[0].details.target_email", String.class))
                .isEqualTo(BOOTSTRAP_EMAIL);
        assertThat(promotion.read("$.data[0].details.platform_role_from", String.class))
                .isEqualTo("USER");
        assertThat(promotion.read("$.data[0].details.platform_role_to", String.class))
                .isEqualTo("SUPER_ADMIN");

        DocumentContext registration = auditRow(jwt, "auth.register");
        assertThat(registration.read("$.data[0].actor_type", String.class)).isEqualTo("USER");
        assertThat(registration.read("$.data[0].details.email", String.class))
                .isEqualTo(BOOTSTRAP_EMAIL);

        DocumentContext memoRow = auditRow(jwt, "admin.audit.memo");
        assertThat(memoRow.read("$.data[0].actor_type", String.class)).isEqualTo("SUPER_ADMIN");
        assertThat(memoRow.read("$.data[0].details.recorded_by", String.class))
                .isEqualTo(BOOTSTRAP_EMAIL);
        assertThat(memoRow.read("$.data[0].details.text", String.class)).isEqualTo(MEMO_TEXT);
    }

    private DocumentContext auditRow(String jwt, String action) {
        ResponseEntity<String> resp = exchange(
                "/api/admin/audit-log?action=" + action, jwt, HttpMethod.GET, null);
        assertThat(resp.getStatusCode()).isEqualTo(HttpStatus.OK);
        DocumentContext json = JsonPath.parse(resp.getBody());
        // meta.total guards against asserting on an empty list that "passes"
        // only because [0] would throw.
        int total = json.read("$.meta.total", Integer.class);
        assertThat(total).as("audit_log must contain at least one %s row", action)
                .isGreaterThanOrEqualTo(1);
        return json;
    }

    private ResponseEntity<String> exchange(String path, String jwt, HttpMethod method, Object body) {
        HttpHeaders headers = new HttpHeaders();
        headers.setBearerAuth(jwt);
        if (body != null) {
            headers.set("Content-Type", "application/json");
        }
        return rest.exchange(path, method, new HttpEntity<>(body, headers), String.class);
    }
}
