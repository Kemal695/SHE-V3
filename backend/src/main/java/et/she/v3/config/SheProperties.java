package et.she.v3.config;

import org.springframework.boot.context.properties.ConfigurationProperties;

import java.time.Duration;
import java.util.Map;

/**
 * SHE-specific configuration properties bound to {@code she.*} in application.yml.
 *
 * Canonical references:
 *   - V3-CONFIGURATION.md §2.1 (env var catalog)
 *   - V3-SECURITY-MODEL.md §1.1 (JWT spec), §6 (MFA)
 *   - V3-ARCHITECTURE.md §5.4 (Redis cache TTLs)
 *   - P1-6: EdDSA / Ed25519 with kid multi-key rotation
 *   - P0-5: RLS bypass via app.is_platform_admin GUC
 */
@ConfigurationProperties(prefix = "she")
public record SheProperties(
        Jwt jwt,
        Security security,
        Mqtt mqtt,
        Ca ca,
        Ota ota
) {

    /**
     * How long an OTA approval may sit without a single ota/status from its device before the
     * sweep gives up on it. Deliberately generous — see OtaRollupService#failStaleApprovals.
     */
    public int staleRolloutMinutes() {
        return ota == null ? Ota.DEFAULT_STALE_ROLLOUT_MINUTES : ota.staleRolloutMinutes();
    }

    /**
     * JWT configuration (EdDSA / Ed25519 per P1-6).
     *
     * @param signingPrivateKeyPath     path to Ed25519 private key (PEM, PKCS#8)
     * @param signingKeyId              kid JWT header value (e.g. "2025q1")
     * @param signingPublicKeysJson     JSON array of {kid, public_key_pem} entries — all accepted during rotation
     * @param accessTokenTtlSeconds     15 min (900s) for ALL roles per V3-SECURITY-MODEL §1.1
     * @param refreshTokenTtlSeconds    per-role refresh TTLs (USER=30d, TENANT/PLATFORM_ADMIN=8h, SUPER_ADMIN=4h)
     * @param issuer                    JWT iss claim
     * @param audience                  JWT aud claim
     */
    public record Jwt(
            String signingPrivateKeyPath,
            String signingKeyId,
            String signingPublicKeysJson,
            long accessTokenTtlSeconds,
            Map<String, Long> refreshTokenTtlSeconds,
            String issuer,
            String audience
    ) {
        public Duration accessTokenTtl() { return Duration.ofSeconds(accessTokenTtlSeconds); }
        public Duration refreshTokenTtl(String platformRole) {
            return Duration.ofSeconds(refreshTokenTtlSeconds.getOrDefault(platformRole, 3600L));
        }
    }

    /**
     * Security configuration.
     *
     * <p>(SEC-16: the old {@code devModeRlsBypass} component was removed — it
     * was bound from yml but never read by any code, while four profile files
     * set it and commented as if it changed RLS behaviour. RLS strictness is a
     * property of the DB policies (P0-5), not a runtime knob.)</p>
     */
    public record Security(
            int bcryptCost,                 // 12 per V3-DATABASE-DESIGN §4.2 (read by SecurityConfig)
            String kek,                     // AES-256-GCM master key (base64)
            String mfaIssuer,
            LoginRateLimit loginRateLimit
    ) {
        public record LoginRateLimit(int maxAttempts, int windowMinutes, int lockoutMinutes) {}
    }

    /**
     * MQTT client configuration (Paho + mTLS per V3-SECURITY-MODEL §4.4).
     * P1-10: backend uses client cert + explicit ACL — NO superuser, NO blanket bypass.
     */
    public record Mqtt(
            String brokerUrl,
            String backendCertPath,
            String backendKeyPath,
            String caBundlePath,
            String sharedSubscriptionGroup,
            String clientIdPrefix,
            String internalToken,
            /**
             * Comma-separated certificate CNs that identify SHE's own services
             * rather than devices (V3-SECURITY-MODEL §4.2).
             *
             * Devices are authenticated against `device_certs` and must present
             * clientid == CN == normalized MAC. Services cannot satisfy that:
             * MQTT requires unique client ids per instance, so the backend
             * connects as `she-backend-pub-<uuid>`, never as the bare CN. Without
             * this list the backend is denied by its own authenticator, which is
             * why authentication had to be switched off entirely.
             *
             * A service is accepted when its TLS-verified CN is listed here AND
             * its clientid starts with that CN, so an unrelated client cannot
             * borrow the name. TLS still enforces the CA chain and expiry.
             */
            String serviceIdentities
    ) {}

    /**
     * step-ca client configuration (V3-CONFIGURATION §3, V3-SECURITY-MODEL §3.1).
     * Spring Boot NEVER holds the CA private key — it calls step-ca REST API to sign CSRs.
     *
     * <p>(SEC-16: the old {@code certCacheTtlSeconds} component was removed —
     * nothing read it. The 300 s authn cache (P1-11) lives in EMQX, not here.)</p>
     */
    public record Ca(
            String url,
            String provisionerName,
            String provisionerPasswordFile,
            String provisionerKeyPath,
            String intermediateCertPath,
            String caBundlePath,
            String crlPublishBaseUrl
    ) {}

    /**
     * (SEC-16: the old Api record — basePath, pagination, rate-limit — was
     * removed. None of it was read through SheProperties: controllers hardcode
     * /api/v3, AdminAuditLogController hardcodes its 20/100 page bounds, and
     * RateLimitFilter reads she.api.rate-limit.per-user-per-minute directly
     * via @Value.)
     */

    /**
     * OTA rollout configuration.
     */
    public record Ota(int staleRolloutMinutes) {
        public static final int DEFAULT_STALE_ROLLOUT_MINUTES = 360;   // 6 hours

        public Ota {
            // A missing or nonsensical value must not mean "fail everything immediately".
            if (staleRolloutMinutes <= 0) {
                staleRolloutMinutes = DEFAULT_STALE_ROLLOUT_MINUTES;
            }
        }
    }
}
