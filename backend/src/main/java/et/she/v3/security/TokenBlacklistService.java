package et.she.v3.security;

import et.she.v3.config.SheProperties;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.stereotype.Service;

import java.time.Duration;
import java.util.concurrent.TimeUnit;

/**
 * jti blacklist (Redis) — the single source of truth for revoked tokens.
 *
 * SEC-02 fix: the blacklist used to be consulted only inside
 * {@code AuthServiceImpl.refresh()}, so a revoked refresh token kept
 * authenticating requests as an access token until natural expiry, and
 * logout never shortened a session that already held a live access token.
 * Both {@link JwtAuthenticationFilter} (on every request) and the refresh
 * endpoint now go through this service.
 *
 * Key shape: {@code she:jti:<jti> = "revoked"}, TTL = remaining lifetime of
 * the revoked token, so the entry self-cleans once the token could no longer
 * be valid anyway. {@code AUTH_*} jti prefixes used by impersonation
 * ({@code imp:}) live in the same namespace.
 */
@Service
public class TokenBlacklistService {

    public static final String REDIS_JTI_BLACKLIST_PREFIX = "she:jti:blacklist:";
    public static final String REDIS_TOKEN_VERSION_PREFIX = "she:tokver:";

    private final StringRedisTemplate redis;

    public TokenBlacklistService(StringRedisTemplate redis) {
        this.redis = redis;
    }

    /** True when the jti has been revoked and is still inside its TTL. */
    public boolean isRevoked(String jti) {
        return jti != null && Boolean.TRUE.equals(redis.hasKey(REDIS_JTI_BLACKLIST_PREFIX + jti));
    }

    /** Revoke a token's jti for the given remaining lifetime (seconds). */
    public void revoke(String jti, long ttlSeconds) {
        if (jti == null || ttlSeconds <= 0) {
            return;
        }
        redis.opsForValue().set(REDIS_JTI_BLACKLIST_PREFIX + jti, "revoked", ttlSeconds, TimeUnit.SECONDS);
    }

    /** Revoke a token's jti from its exp epoch-second. */
    public void revokeUntilExpiry(String jti, long expEpochSecond) {
        if (jti == null) {
            return;
        }
        revoke(jti, expEpochSecond - System.currentTimeMillis() / 1000);
    }

    // ── SEC-03: per-user token_version (session revocation) ────────────────

    /**
     * Publish a user's current token_version so JwtAuthenticationFilter can
     * compare the claim without a database round-trip on every request.
     * TTL = refresh-token TTL ceiling (30 days) — the longest a stale version
     * could matter. Refreshed on every successful login and every version bump.
     */
    public void publishTokenVersion(String userId, long version) {
        redis.opsForValue().set(REDIS_TOKEN_VERSION_PREFIX + userId,
                Long.toString(version), 30, TimeUnit.DAYS);
    }

    /**
     * The user's current token_version as known to Redis, or null when no
     * version has been published (user never logged in since deployment, or
     * Redis flushed) — callers treat null as "no bump has happened, accept".
     */
    public Long currentTokenVersion(String userId) {
        String v = redis.opsForValue().get(REDIS_TOKEN_VERSION_PREFIX + userId);
        if (v == null) {
            return null;
        }
        try {
            return Long.parseLong(v);
        } catch (NumberFormatException e) {
            return null;
        }
    }

    /** Prefix constant accessor for tests. */
    public static String prefix() {
        return REDIS_JTI_BLACKLIST_PREFIX;
    }
}
