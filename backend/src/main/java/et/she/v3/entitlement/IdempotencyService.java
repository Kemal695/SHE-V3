package et.she.v3.entitlement;

import com.fasterxml.jackson.core.type.TypeReference;
import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.errors.SheException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.TransactionDefinition;
import org.springframework.transaction.support.TransactionTemplate;

import java.time.OffsetDateTime;
import java.util.Map;
import java.util.UUID;
import java.util.function.Supplier;

/**
 * Replay protection for admin mutations (defect D-12).
 *
 * <p>An admin client that retries a timed-out POST would otherwise act twice. For
 * overrides that is not catastrophic — the second create supersedes the first —
 * but it produces two audit entries and a confusing history, and for any future
 * non-idempotent admin action it would be a genuine duplicate.
 *
 * <p>The claim is written in its own transaction and committed before the work
 * runs, so a concurrent retry sees it. That ordering is the whole point: if the
 * claim were part of the caller's transaction, a second request would not see it
 * until the first committed, and both would proceed.
 *
 * <p>Window is 24 hours (06 §8). Beyond that the key is reused rather than
 * rejected — an admin retrying tomorrow is making a new request, not a replay.
 */
@Service
public class IdempotencyService {

    private static final String EMPTY = "{}";
    private static final int MAX_KEY_LENGTH = 120;

    private final JdbcTemplate jdbc;
    private final ObjectMapper json;
    private final TransactionTemplate requiresNew;

    public IdempotencyService(JdbcTemplate jdbc, ObjectMapper json,
                              PlatformTransactionManager txManager) {
        this.jdbc = jdbc;
        this.json = json;
        this.requiresNew = new TransactionTemplate(txManager);
        this.requiresNew.setPropagationBehavior(TransactionDefinition.PROPAGATION_REQUIRES_NEW);
    }

    /**
     * Run {@code work} at most once per {@code (tenantId, key)}.
     *
     * @param key the caller's {@code Idempotency-Key} header; {@code null} or blank
     *            means "no replay protection requested" and the work simply runs
     * @return the first successful response, replayed verbatim on a retry
     */
    public Map<String, Object> run(UUID tenantId, String key, Supplier<Map<String, Object>> work) {
        if (key == null || key.isBlank()) {
            return work.get();
        }
        if (key.length() > MAX_KEY_LENGTH) {
            throw new SheException("VALIDATION_FAILED",
                    "Idempotency-Key must be at most " + MAX_KEY_LENGTH + " characters", 400);
        }

        // Scope by tenant: two tenants may legitimately pick the same key string.
        String scoped = tenantId + ":" + key.trim();

        Map<String, Object> replay = claim(scoped);
        if (replay != null) {
            return replay;
        }

        Map<String, Object> result;
        try {
            result = work.get();
        } catch (RuntimeException e) {
            // Release the claim so the client's retry is not answered with 409
            // forever because of a request that never completed.
            requiresNew.execute(s -> {
                jdbc.update("DELETE FROM idempotency_keys WHERE key = ?", scoped);
                return null;
            });
            throw e;
        }

        requiresNew.execute(s -> {
            jdbc.update("UPDATE idempotency_keys SET response = ?::jsonb WHERE key = ?",
                    toJson(result), scoped);
            return null;
        });
        return result;
    }

    /**
     * @return the stored response when this key was already completed, or
     *         {@code null} when this caller now owns the claim
     */
    private Map<String, Object> claim(String scopedKey) {
        return requiresNew.execute(s -> {
            // Expired claim: outside the 24 h window it is not a replay.
            jdbc.update("""
                    DELETE FROM idempotency_keys
                     WHERE key = ? AND created_at < now() - interval '24 hours'
                    """, scopedKey);

            int inserted = jdbc.update("""
                    INSERT INTO idempotency_keys (key, response) VALUES (?, ?::jsonb)
                    ON CONFLICT (key) DO NOTHING
                    """, scopedKey, EMPTY);

            if (inserted == 1) {
                return null;                     // we own it
            }

            String stored = jdbc.queryForObject(
                    "SELECT response::text FROM idempotency_keys WHERE key = ?",
                    String.class, scopedKey);

            if (stored == null || EMPTY.equals(stored.trim())) {
                // Another request holds the claim and has not finished. Refusing is
                // safer than running the work twice.
                throw new SheException("CONFLICT_IN_PROGRESS",
                        "An identical request is still being processed; retry shortly", 409);
            }
            return parse(stored);
        });
    }

    private String toJson(Map<String, Object> body) {
        try {
            return json.writeValueAsString(body);
        } catch (Exception e) {
            throw new IllegalStateException("Cannot serialise idempotent response", e);
        }
    }

    private Map<String, Object> parse(String stored) {
        try {
            return json.readValue(stored, new TypeReference<Map<String, Object>>() {});
        } catch (Exception e) {
            throw new IllegalStateException("Corrupt idempotency record", e);
        }
    }
}
