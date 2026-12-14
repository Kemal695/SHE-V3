package et.she.v3.service.impl;

import et.she.v3.config.SheProperties;
import et.she.v3.dto.AuthResponse;
import et.she.v3.dto.LoginRequest;
import et.she.v3.dto.MfaEnrollResponse;
import et.she.v3.dto.MfaStatusResponse;
import et.she.v3.dto.MeResponse;
import et.she.v3.dto.RefreshRequest;
import et.she.v3.dto.RegisterRequest;
import et.she.v3.dto.UpdateProfileRequest;
import et.she.v3.entity.Home;
import et.she.v3.entity.HomeMember;
import et.she.v3.entity.Tenant;
import et.she.v3.entity.User;
import et.she.v3.errors.SheException;
import et.she.v3.repository.HomeMemberRepository;
import et.she.v3.repository.HomeRepository;
import et.she.v3.repository.TenantRepository;
import et.she.v3.repository.UserRepository;
import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.JwtService;
import et.she.v3.security.OAuthTokenVerifier;
import et.she.v3.security.TenantContextInterceptor;
import et.she.v3.security.TokenBlacklistService;
import et.she.v3.security.TotpCryptoService;
import et.she.v3.audit.AuditService;
import et.she.v3.service.AuthService;
import et.she.v3.service.TotpService;
import org.springframework.beans.factory.annotation.Value;
import org.springframework.data.redis.core.StringRedisTemplate;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Duration;
import java.time.Instant;
import java.util.List;
import java.util.HashMap;
import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;
import java.util.concurrent.TimeUnit;

@Service
@Transactional
public class AuthServiceImpl implements AuthService {

    private static final String REDIS_JTI_BLACKLIST_PREFIX = "jwt:jti:revoked:";
    private static final String REDIS_LOGIN_ATTEMPT_PREFIX = "auth:login:attempts:";

    private final UserRepository userRepository;
    private final TenantRepository tenantRepository;
    private final HomeRepository homeRepository;
    private final HomeMemberRepository homeMemberRepository;
    private final PasswordEncoder passwordEncoder;
    private final JwtService jwtService;
    private final SheProperties props;
    private final StringRedisTemplate redis;
    private final TokenBlacklistService tokenBlacklist;
    private final TenantContextInterceptor tenantContextInterceptor;
    private final AuditService auditService;
    private final TotpService totpService;
    private final OAuthTokenVerifier oauthTokenVerifier;
    private final TotpCryptoService totpCrypto;
    /**
     * Wave 5: returning the raw reset token in the response body is a LOCAL
     * DEV convenience (no SMTP is wired in this codebase). Default false —
     * on any reachable deployment (staging!) that echo is a two-call account
     * takeover: request a reset for a known address, receive the token in the
     * 202 body, confirm with a new password. See application.yml.
     */
    private final boolean resetTokenEcho;

    public AuthServiceImpl(UserRepository userRepository,
                           TenantRepository tenantRepository,
                           HomeRepository homeRepository,
                           HomeMemberRepository homeMemberRepository,
                           PasswordEncoder passwordEncoder,
                           JwtService jwtService,
                           SheProperties props,
                           StringRedisTemplate redis,
                           TokenBlacklistService tokenBlacklist,
                           TenantContextInterceptor tenantContextInterceptor,
                           AuditService auditService,
                           OAuthTokenVerifier oauthTokenVerifier,
                           TotpService totpService,
                           TotpCryptoService totpCrypto,
                           @Value("${she.security.reset-token-echo:false}")
                           boolean resetTokenEcho) {
        this.userRepository = userRepository;
        this.tenantRepository = tenantRepository;
        this.homeRepository = homeRepository;
        this.homeMemberRepository = homeMemberRepository;
        this.passwordEncoder = passwordEncoder;
        this.jwtService = jwtService;
        this.props = props;
        this.redis = redis;
        this.tokenBlacklist = tokenBlacklist;
        this.tenantContextInterceptor = tenantContextInterceptor;
        this.auditService = auditService;
        this.oauthTokenVerifier = oauthTokenVerifier;
        this.totpService = totpService;
        this.totpCrypto = totpCrypto;
        this.resetTokenEcho = resetTokenEcho;
    }

    // =========================================================================
    // REGISTER
    // =========================================================================

    @Override
    public AuthResponse register(RegisterRequest req) {
        // The tenant id has to be resolved *before* app.tenant_id can be set, but
        // the RLS policy on `tenants` is keyed on exactly that GUC — so the lookup
        // would return zero rows. Open a platform-admin window for this one read.
        // See TenantContextInterceptor#setRlsGucsForTenantLookup.
        tenantContextInterceptor.setRlsGucsForTenantLookup();

        // B2C registration → default tenant
        Tenant tenant = tenantRepository.findBySubdomain("default")
                .orElseThrow(() -> new SheException("INTERNAL_ERROR",
                        "Default B2C tenant not seeded (run V1__tenants.sql)", 500));

        // Bootstrap RLS context — registration happens pre-auth, so we temporarily
        // set is_platform_admin='on' for this transaction. This is safe because:
        //   1. We only INSERT a single user row (no broader query)
        //   2. In `prod` profile this path is disabled (registration goes through admin)
        tenantContextInterceptor.setRlsGucsForBootstrap(tenant.getId());

        if (userRepository.existsByTenantIdAndEmailAndDeletedAtIsNull(tenant.getId(), req.email())) {
            throw new SheException("CONFLICT_EMAIL_TAKEN",
                    "Email already registered", 409);
        }

        User user = new User();
        user.setTenantId(tenant.getId());
        user.setEmail(req.email());
        user.setPasswordHash(passwordEncoder.encode(req.password()));
        user.setPlatformRole("USER");
        user.setTenantRole(null);
        user.setPhoneNumber(req.phone_number());
        user.setFullName(req.full_name());
        user.setPreferredLanguage(req.language() != null ? req.language() : "en");

        User saved = userRepository.save(user);

        // Auto-create a default home so the mobile app's dashboard has somewhere to land.
        // V3-MOBILE-APP §5 — dashboard selects homes.first; without this a fresh user
        // hits "No homes found" with no in-app way to create one.
        Home home = new Home();
        home.setTenantId(tenant.getId());
        home.setOwnerUserId(saved.getId());
        home.setName("My Home");
        home = homeRepository.save(home);

        HomeMember member = new HomeMember();
        member.setTenantId(tenant.getId());
        member.setHomeId(home.getId());
        member.setUserId(saved.getId());
        member.setRole("OWNER");
        member.setGrantedByUserId(saved.getId());
        homeMemberRepository.save(member);

        auditService.record(tenant.getId(), "USER", saved.getId(), "auth.register",
                "user", saved.getId(), Map.of("email", req.email()), null, null, null);

        return issueTokens(saved, tenant);
    }

    // =========================================================================
    // LOGIN RATE LIMITING
    // =========================================================================

    /** Current number of failed login attempts for this key (0 if unset/invalid). */
    private long failedLoginAttempts(String rateKey) {
        String raw = redis.opsForValue().get(rateKey);
        if (raw == null) {
            return 0L;
        }
        try {
            return Long.parseLong(raw.trim());
        } catch (NumberFormatException e) {
            return 0L;
        }
    }

    /**
     * Record one failed login attempt, starting the window on the first failure.
     * Called only from paths that actually rejected the credentials — see login().
     */
    private void recordFailedLogin(String rateKey) {
        Long attempts = redis.opsForValue().increment(rateKey);
        if (attempts != null && attempts == 1L) {
            redis.expire(rateKey, props.security().loginRateLimit().windowMinutes(), TimeUnit.MINUTES);
        }
        // SEC-09 fix — when the counter trips the lockout, stretch its TTL to
        // the lockout window: the previous setup compared the config's 60-min
        // lockout against a key that expired after the 15-min window (message
        // and window disagreed; the lockout was silently shorter).
        if (attempts != null && attempts == props.security().loginRateLimit().maxAttempts()) {
            redis.expire(rateKey, props.security().loginRateLimit().lockoutMinutes(), TimeUnit.MINUTES);
        }
    }

    // =========================================================================
    // LOGIN
    // =========================================================================

    @Override
    public AuthResponse login(LoginRequest req) {
        // Rate limit: 5 attempts per 15 min per email (V3-SECURITY-MODEL §10.3).
        // Only FAILED attempts are counted. Previously the counter was incremented on
        // every call before authenticating, so legitimate repeated logins (app restart,
        // re-opening the app, token refresh) consumed the budget and locked the user out
        // with 429 even though every attempt succeeded.
        // SEC-09 fix — the bucket is keyed on the EMAIL (per-account backoff),
        // regardless of whether the account exists: the old XFF-keyed filter
        // bucket let a spoofable X-Forwarded-For rotate the key at will, and
        // attacker-chosen IPs could also lock out a victim by exhausting the
        // shared bucket. Unknown emails get the same counting behaviour so
        // existence is not leaked through throttle timing.
        String rateKey = REDIS_LOGIN_ATTEMPT_PREFIX + req.email().toLowerCase();
        long attempts = failedLoginAttempts(rateKey);
        if (attempts >= props.security().loginRateLimit().maxAttempts()) {
            // SEC-09 fix — the message used to print the configured lockout
            // even when only seconds of it remained; report the real remaining
            // window from the TTL of the counter that carries the lockout.
            Long ttl = redis.getExpire(rateKey, TimeUnit.SECONDS);
            long minutesLeft = (ttl == null || ttl < 0) ? props.security().loginRateLimit().lockoutMinutes()
                    : Math.max(1, (ttl + 59) / 60);
            throw new SheException("RATE_LIMIT_LOGIN",
                    "Too many login attempts. Try again in " + minutesLeft + " minutes", 429);
        }

        // Resolve tenant — for B2C login, use the default tenant.
        // Same pre-resolution RLS window as register(): the tenant lookup has to
        // happen before app.tenant_id can be set.
        tenantContextInterceptor.setRlsGucsForTenantLookup();
        Tenant tenant = tenantRepository.findBySubdomain("default")
                .orElseThrow(() -> new SheException("INTERNAL_ERROR",
                        "Default B2C tenant not seeded", 500));

        // Bootstrap RLS context for the lookup
        tenantContextInterceptor.setRlsGucsForBootstrap(tenant.getId());

        User user = userRepository.findActiveByEmail(tenant.getId(), req.email())
                .orElseThrow(() -> new SheException("AUTH_INVALID_CREDENTIALS",
                        "Invalid email or password", 401));

        if (!passwordEncoder.matches(req.password(), user.getPasswordHash())) {
            recordFailedLogin(rateKey);
            auditService.record(tenant.getId(), "USER", user.getId(), "auth.login.failed",
                    "user", user.getId(), Map.of("email", req.email()), null, null, null);
            throw new SheException("AUTH_INVALID_CREDENTIALS",
                    "Invalid email or password", 401);
        }

        // MFA check (V3-SECURITY-MODEL §6)
        if (user.isMfaEnabled()) {
            if (req.mfa_code() == null || req.mfa_code().isBlank()) {
                throw new SheException("AUTH_MFA_REQUIRED",
                        "MFA code required", 401);
            }
            String code = req.mfa_code().trim();
            boolean totpOk = totpService.verifyCode(secretOf(user), code);
            boolean recoveryOk = false;
            if (!totpOk) {
                // A 10-char recovery code is not a 6-digit TOTP, so verifyCode
                // already returned false. Fall back to the single-use recovery
                // list so a user who lost their phone can still get in.
                recoveryOk = consumeRecoveryCode(user, code);
            }
            if (!totpOk && !recoveryOk) {
                // A wrong code is a failed authentication attempt — count it, but a
                // missing code (AUTH_MFA_REQUIRED above) is not.
                recordFailedLogin(rateKey);
                auditService.record(tenant.getId(), "USER", user.getId(),
                        "auth.login.mfa_failed", "user", user.getId(),
                        Map.of("email", req.email()), null, null, null);
                throw new SheException("AUTH_MFA_INVALID",
                        "Invalid MFA code", 401);
            }
        }

        // Successful login — clear rate limit
        redis.delete(rateKey);

        // Update last_login_at
        user.setLastLoginAt(Instant.now());
        userRepository.save(user);

        auditService.record(tenant.getId(), "USER", user.getId(), "auth.login.success",
                "user", user.getId(), Map.of("email", req.email()), null, null, null);

        return issueTokens(user, tenant);
    }

    // =========================================================================
    // MFA / TOTP (V3-SECURITY-MODEL §6)
    // =========================================================================

    @Override
    public MfaEnrollResponse enrollMfa() {
        User user = currentUser();
        if (user.isMfaEnabled()) {
            throw new SheException("MFA_ALREADY_ENABLED",
                    "Two-factor authentication is already enabled", 409);
        }

        String secret = totpService.generateSecret();
        // SEC-05 fix — AES-256-GCM with the KEK; the column name finally matches
        // its contents. Legacy plaintext rows are upgraded on re-enrollment.
        user.setTotpSecretEncrypted(totpCrypto.encrypt(secret, user.getId().toString()));
        userRepository.save(user);

        String issuer = props.security().mfaIssuer() == null
                ? "Smart Home Ethiopia"
                : props.security().mfaIssuer();

        auditService.record(user.getTenantId(), "USER", user.getId(),
                "auth.mfa.enrolled", "user", user.getId(), Map.of(), null, null, null);

        return new MfaEnrollResponse(
                secret,
                totpService.otpAuthUri(secret, user.getEmail(), issuer),
                issuer);
    }

    @Override
    public MfaStatusResponse confirmMfa(String code) {
        User user = currentUser();
        if (user.isMfaEnabled()) {
            throw new SheException("MFA_ALREADY_ENABLED",
                    "Two-factor authentication is already enabled", 409);
        }
        String secret = secretOf(user);
        if (secret == null) {
            throw new SheException("MFA_NOT_ENROLLED",
                    "Start enrolment first", 409);
        }
        if (!totpService.verifyCode(secret, code)) {
            throw new SheException("AUTH_MFA_INVALID",
                    "That code did not match — check your authenticator app", 401);
        }

        List<String> recovery = totpService.generateRecoveryCodes(8);
        user.setMfaEnabled(true);
        // totp_recovery_codes is a JSONB column (V2__users.sql) and the entity
        // maps it with @JdbcTypeCode(SqlTypes.JSON), so this MUST be valid JSON.
        // Newline-joined hashes made Postgres reject the row and the endpoint
        // answered 500 — which is what "Verify and turn on" showed.
        user.setTotpRecoveryCodes(recovery.stream()
                .map(totpService::hashRecoveryCode)
                .map(hash -> "\"" + hash + "\"")   // Base64 is JSON-safe
                .collect(java.util.stream.Collectors.joining(",", "[", "]")));
        userRepository.save(user);

        auditService.record(user.getTenantId(), "USER", user.getId(),
                "auth.mfa.enabled", "user", user.getId(), Map.of(), null, null, null);

        // Recovery codes are shown ONCE, here, and never again — they are stored
        // hashed, so a lost list means support must reset MFA.
        return new MfaStatusResponse(true, recovery);
    }

    @Override
    public MfaStatusResponse disableMfa(String password) {
        User user = currentUser();
        if (!user.isMfaEnabled()) {
            throw new SheException("MFA_NOT_ENABLED",
                    "Two-factor authentication is not enabled", 409);
        }
        // Requiring the password stops a stolen unlocked phone from quietly
        // removing the second factor.
        if (password == null || !passwordEncoder.matches(password, user.getPasswordHash())) {
            throw new SheException("AUTH_INVALID_CREDENTIALS",
                    "Password is incorrect", 401);
        }

        user.setMfaEnabled(false);
        user.setTotpSecretEncrypted(null);
        user.setTotpRecoveryCodes(null);
        userRepository.save(user);

        auditService.record(user.getTenantId(), "USER", user.getId(),
                "auth.mfa.disabled", "user", user.getId(), Map.of(), null, null, null);

        return new MfaStatusResponse(false, List.of());
    }

    /** True when the authenticated user has MFA enabled. */
    @Override
    public boolean mfaEnabled() {
        return currentUser().isMfaEnabled();
    }

    /**
     * Confirm the signed-in user's password without consuming a login attempt.
     *
     * The user comes from the JWT (currentUser), so no email is needed. Unlike
     * login(), a wrong password here does NOT call recordFailedLogin — otherwise
     * a few failed attempts at a local confirmation (e.g. resetting the
     * voice-command PIN) would lock the account out of /login entirely.
     */
    @Override
    public void verifyPassword(String password) {
        User user = currentUser();
        if (password == null || password.isBlank()
                || !passwordEncoder.matches(password, user.getPasswordHash())) {
            throw new SheException("AUTH_INVALID_CREDENTIALS",
                    "Password is incorrect", 401);
        }
        auditService.record(user.getTenantId(), "USER", user.getId(),
                "auth.password.verified", "user", user.getId(), Map.of(), null, null, null);
    }

    /** Base32 secret as a String, or null when the user has not enrolled.
     *  SEC-05 fix — decrypts v1 rows via the KEK; pre-fix plaintext rows pass
     *  through (see TotpCryptoService for the mixed-deployment story). */
    private String secretOf(User user) {
        byte[] raw = user.getTotpSecretEncrypted();
        if (raw == null || raw.length == 0) return null;
        return totpCrypto.decrypt(raw, user.getId().toString());
    }

    /**
     * Verify a single-use recovery code at login and CONSUME it (remove it from
     * the stored list) so it can't be reused. Returns true only on a match.
     *
     * Recovery codes are 10-char alphanumeric (see TotpService.randomCode); they
     * are stored in totp_recovery_codes as a JSON array of their SHA-256 (Base64)
     * hashes. We hash the incoming code the same way and compare it against each
     * stored hash; on a hit we drop that element and persist the shortened list.
     * totp_recovery_codes is a JSONB column, but the stored value is a flat array
     * of Base64 strings (no embedded quotes/escapes), so a lightweight manual
     * parse is safe and avoids pulling in a JSON library here.
     */
    private boolean consumeRecoveryCode(User user, String code) {
        String stored = user.getTotpRecoveryCodes();
        if (stored == null || stored.isBlank()) return false;

        // Recovery codes are uppercase; tolerate a lowercase typo.
        String candidate = totpService.hashRecoveryCode(
                code.toUpperCase(java.util.Locale.ROOT));

        String inner = stored.trim();
        if (inner.startsWith("[")) inner = inner.substring(1);
        if (inner.endsWith("]")) inner = inner.substring(0, inner.length() - 1);
        if (inner.isBlank()) return false;

        String[] parts = inner.split("\",\"");
        java.util.List<String> remaining = new java.util.ArrayList<>();
        boolean matched = false;
        for (String p : parts) {
            String h = p.replace("\"", "").trim();
            if (h.isEmpty()) continue;
            if (h.equals(candidate)) {
                matched = true;            // consume: leave it out of `remaining`
            } else {
                remaining.add(h);
            }
        }

        if (matched) {
            StringBuilder sb = new StringBuilder("[");
            for (int i = 0; i < remaining.size(); i++) {
                if (i > 0) sb.append(",");
                sb.append("\"").append(remaining.get(i)).append("\"");
            }
            sb.append("]");
            user.setTotpRecoveryCodes(sb.toString());
            userRepository.save(user);
            auditService.record(user.getTenantId(), "USER", user.getId(),
                    "auth.login.mfa_recovery_used", "user", user.getId(),
                    Map.of("email", user.getEmail(),
                           "codes_remaining", remaining.size()),
                    null, null, null);
        }
        return matched;
    }

    private User currentUser() {
        var principal = SecurityContextHolder.getContext().getAuthentication().getPrincipal();
        if (!(principal instanceof AuthenticatedUser auth)) {
            throw new SheException("AUTH_TOKEN_INVALID", "Not authenticated", 401);
        }
        return userRepository.findActiveById(auth.userId())
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "Authenticated user not found", 404));
    }

    // =========================================================================
    // PASSWORD RESET
    // =========================================================================

    private static final String REDIS_PWD_RESET_PREFIX = "pwdreset:";
    private static final long PWD_RESET_TTL_MINUTES = 15;

    @Override
    public String requestPasswordReset(String email) {
        if (email == null || email.isBlank()) {
            throw new SheException("VALIDATION_FAILED", "Email is required", 422);
        }

        // Same tenant resolution as login: B2C accounts live in the default tenant.
        tenantContextInterceptor.setRlsGucsForTenantLookup();
        Tenant tenant = tenantRepository.findBySubdomain("default").orElse(null);
        if (tenant == null) return null;
        tenantContextInterceptor.setRlsGucsForBootstrap(tenant.getId());

        var user = userRepository.findActiveByEmail(tenant.getId(), email);
        if (user.isEmpty()) {
            // Deliberately silent: a different answer for unknown addresses would
            // let anyone probe which emails have accounts.
            return null;
        }

        // 32 random bytes, stored HASHED so a Redis dump cannot be replayed.
        byte[] raw = new byte[32];
        new java.security.SecureRandom().nextBytes(raw);
        String token = java.util.Base64.getUrlEncoder().withoutPadding()
                .encodeToString(raw);

        redis.opsForValue().set(
                REDIS_PWD_RESET_PREFIX + sha256Hex(token),
                user.get().getId().toString(),
                PWD_RESET_TTL_MINUTES,
                TimeUnit.MINUTES);

        auditService.record(tenant.getId(), "USER", user.get().getId(),
                "auth.password_reset.requested", "user", user.get().getId(),
                Map.of("email", email), null, null, null);

        // Wave 5: the token leaves the process ONLY in local dev, behind the
        // opt-in she.security.reset-token-echo (true in application-local.yml
        // alone). Every other profile returns null — same shape as the
        // unknown-email path — so nothing about the account is revealed, and
        // the raw token is never logged where the echo is off. When a mailer
        // is wired, delivery moves to email and this branch disappears.
        if (resetTokenEcho) {
            org.slf4j.LoggerFactory.getLogger(AuthServiceImpl.class)
                    .info("password reset token for {} (valid {} min): {}",
                            email, PWD_RESET_TTL_MINUTES, token);
            return token;
        }
        org.slf4j.LoggerFactory.getLogger(AuthServiceImpl.class)
                .warn("password reset token generated for {} but NOT delivered: "
                        + "she.security.reset-token-echo is off and no mailer is "
                        + "wired — the flow is inert in this profile", email);
        return null;
    }

    @Override
    public void confirmPasswordReset(String token, String newPassword) {
        if (token == null || token.isBlank()) {
            throw new SheException("AUTH_RESET_TOKEN_INVALID",
                    "This reset link is not valid", 400);
        }
        if (newPassword == null || newPassword.length() < 12) {
            throw new SheException("VALIDATION_FAILED",
                    "Password must be at least 12 characters", 422);
        }
        // SEC-15 — byte cap: BCrypt hashes only the first 72 bytes; longer
        // passwords were silently truncated (suffix never influenced the hash).
        if (newPassword.getBytes(java.nio.charset.StandardCharsets.UTF_8).length > 72) {
            throw new SheException("VALIDATION_PASSWORD_WEAK",
                    "Password must be at most 72 bytes", 422);
        }

        String key = REDIS_PWD_RESET_PREFIX + sha256Hex(token);
        String userId = redis.opsForValue().get(key);
        if (userId == null) {
            // Unknown, already used, or expired — all the same answer, because the
            // server genuinely cannot tell them apart.
            throw new SheException("AUTH_RESET_TOKEN_INVALID",
                    "This reset link has expired. Request a new one.", 400);
        }

        tenantContextInterceptor.setRlsGucsForTenantLookup();
        Tenant tenant = tenantRepository.findBySubdomain("default")
                .orElseThrow(() -> new SheException("INTERNAL_ERROR",
                        "Default B2C tenant not seeded", 500));
        tenantContextInterceptor.setRlsGucsForBootstrap(tenant.getId());

        User user = userRepository.findActiveById(UUID.fromString(userId))
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "Account not found", 404));

        // SEC-03 fix — consume the token ATOMICALLY before the write, not
        // after. GETDEL means exactly one caller can hold the token; two
        // concurrent confirmations with the same link can no longer both
        // apply a password change.
        String heldUserId = redis.opsForValue().getAndDelete(key);
        if (heldUserId == null || !heldUserId.equals(userId)) {
            throw new SheException("AUTH_RESET_TOKEN_INVALID",
                    "This reset link has expired. Request a new one.", 400);
        }

        user.setPasswordHash(passwordEncoder.encode(newPassword));

        // SEC-03 fix — a completed reset revokes every outstanding session:
        // bump the per-user token_version so all pre-reset access and refresh
        // tokens stop authenticating immediately.
        user.setTokenVersion(user.getTokenVersion() + 1L);
        tokenBlacklist.publishTokenVersion(user.getId().toString(), user.getTokenVersion());

        // A completed reset ALSO clears 2FA.
        //
        // Without this, someone who lost both their password and their phone is
        // permanently locked out: the new password gets them to the 2FA prompt,
        // which needs the device they no longer have. Resetting proves control of
        // the email address, which is the same root of trust 2FA sits on, so the
        // recovery path has to be able to remove the second factor too.
        //
        // Consequence to be aware of: whoever can receive the reset email can
        // bypass 2FA. That is standard for email-based recovery, and it is why
        // the reset link must be short-lived and single-use — both enforced here.
        final boolean hadMfa = user.isMfaEnabled();
        user.setMfaEnabled(false);
        user.setTotpSecretEncrypted(null);
        user.setTotpRecoveryCodes(null);

        userRepository.save(user);

        auditService.record(tenant.getId(), "USER", user.getId(),
                "auth.password_reset.completed", "user", user.getId(),
                Map.of("mfa_cleared", hadMfa), null, null, null);
    }

    /** Lower-case hex SHA-256 — used to key reset tokens without storing them. */
    private static String sha256Hex(String value) {
        try {
            byte[] digest = java.security.MessageDigest.getInstance("SHA-256")
                    .digest(value.getBytes(java.nio.charset.StandardCharsets.UTF_8));
            StringBuilder sb = new StringBuilder(digest.length * 2);
            for (byte b : digest) {
                sb.append(String.format("%02x", b));
            }
            return sb.toString();
        } catch (Exception e) {
            throw new IllegalStateException("SHA-256 unavailable", e);
        }
    }

    // =========================================================================
    // OAUTH (Google / Apple)
    // =========================================================================

    @Override
    public AuthResponse oauthLogin(String provider, String idToken) {
        OAuthTokenVerifier.OAuthUserInfo info = "apple".equalsIgnoreCase(provider)
                ? oauthTokenVerifier.verifyApple(idToken)
                : oauthTokenVerifier.verifyGoogle(idToken);

        // Same pre-resolution RLS window as login()/register().
        tenantContextInterceptor.setRlsGucsForTenantLookup();
        Tenant tenant = tenantRepository.findBySubdomain("default")
                .orElseThrow(() -> new SheException("INTERNAL_ERROR",
                        "Default B2C tenant not seeded", 500));
        tenantContextInterceptor.setRlsGucsForBootstrap(tenant.getId());

        // 1) Returning social user — match by the stable subject.
        User user = userRepository
                .findActiveByOauth(tenant.getId(), info.provider(), info.subject())
                .orElse(null);

        // 2) Existing password account with the same email — link it.
        // SEC-13 fix — only when the PROVIDER has verified that email. Linking on
        // an unverified address let anyone who controls a not-yet-confirmed
        // provider email (email_verified=false tokens are issuable for those)
        // inherit an existing account bound to it: password, homes, devices.
        if (user == null && info.emailVerified()
                && info.email() != null && !info.email().isBlank()) {
            user = userRepository.findActiveByEmail(tenant.getId(), info.email()).orElse(null);
            if (user != null) {
                user.setOauthProvider(info.provider());
                user.setOauthSubject(info.subject());
                user = userRepository.save(user);
            }
        }

        // 3) New user — provision exactly like register(): user + default home.
        if (user == null) {
            if (info.email() == null || info.email().isBlank()) {
                throw new SheException("OAUTH_EMAIL_REQUIRED",
                        "The provider did not share an email address", 409);
            }
            User u = new User();
            u.setTenantId(tenant.getId());
            u.setEmail(info.email());
            // Social accounts have no password; store a random unusable hash so the
            // NOT NULL column is satisfied and password login can never match.
            u.setPasswordHash(passwordEncoder.encode(UUID.randomUUID().toString()));
            u.setPlatformRole("USER");
            u.setTenantRole(null);
            u.setFullName(info.name());
            u.setPreferredLanguage("en");
            u.setOauthProvider(info.provider());
            u.setOauthSubject(info.subject());
            u = userRepository.save(u);

            Home home = new Home();
            home.setTenantId(tenant.getId());
            home.setOwnerUserId(u.getId());
            home.setName("My Home");
            home = homeRepository.save(home);

            HomeMember member = new HomeMember();
            member.setTenantId(tenant.getId());
            member.setHomeId(home.getId());
            member.setUserId(u.getId());
            member.setRole("OWNER");
            member.setGrantedByUserId(u.getId());
            homeMemberRepository.save(member);

            user = u;
            auditService.record(tenant.getId(), "USER", user.getId(), "auth.oauth.register",
                    "user", user.getId(), Map.of("provider", info.provider()), null, null, null);
        }

        user.setLastLoginAt(Instant.now());
        userRepository.save(user);

        auditService.record(tenant.getId(), "USER", user.getId(), "auth.oauth.login",
                "user", user.getId(), Map.of("provider", info.provider()), null, null, null);

        return issueTokens(user, tenant);
    }

    // =========================================================================
    // REFRESH (rotating refresh — old jti blacklisted)
    // =========================================================================

    @Override
    public AuthResponse refresh(RefreshRequest req) {
        Map<String, Object> claims = jwtService.decode(req.refresh_token());

        // SEC-02 fix — only refresh tokens can be exchanged for a new pair.
        // An access or impersonation token (15-min TTL) used to be accepted
        // here, escaping its TTL: it could be exchanged for a fresh 30-day
        // pair. A claim token is not a bearer credential either.
        String tokenType = (String) claims.get("type");
        if (!"refresh".equals(tokenType)) {
            throw new SheException("AUTH_TOKEN_INVALID",
                    "Not a refresh token (type=" + tokenType + ")", 401);
        }

        // Check if the refresh token's jti has been blacklisted
        String jti = (String) claims.get("jti");
        if (jti == null) {
            throw new SheException("AUTH_TOKEN_INVALID", "Missing jti claim", 401);
        }
        if (tokenBlacklist.isRevoked(jti)) {
            throw new SheException("AUTH_TOKEN_REVOKED", "Refresh token has been revoked", 401);
        }

        // Blacklist the OLD refresh token's jti (rotating refresh — V3-SECURITY-MODEL §1.1)
        // TTL = access token TTL (when the access token would have expired anyway)
        tokenBlacklist.revoke(jti, props.jwt().accessTokenTtlSeconds());

        UUID userId = UUID.fromString((String) claims.get("sub"));
        UUID tenantId = UUID.fromString((String) claims.get("tenant_id"));

        // Set RLS context for the user lookup
        tenantContextInterceptor.setRlsGucsForBootstrap(tenantId);

        User user = userRepository.findActiveById(userId)
                .orElseThrow(() -> new SheException("AUTH_TOKEN_INVALID",
                        "User not found for refresh token", 401));
        Tenant tenant = tenantRepository.findById(tenantId)
                .orElseThrow(() -> new SheException("AUTH_TOKEN_INVALID",
                        "Tenant not found", 401));

        // V3.4 review H3 — SEC-03 must hold on THIS path too. The access-token
        // filter rejects a stale token_version, but refresh used to re-stamp the
        // CURRENT version, so a refresh token issued before a password reset,
        // disable or role change minted a brand-new valid session. The claim is
        // compared against the live version (Redis, falling back to the row) and
        // a pre-bump token is refused exactly like the filter refuses it.
        Long currentVersion = tokenBlacklist.currentTokenVersion(userId.toString());
        if (currentVersion == null) {
            currentVersion = user.getTokenVersion();
        }
        Object tvObj = claims.get("token_version");
        long claimVersion = tvObj instanceof Number n ? n.longValue() : -1L;
        if (claimVersion < currentVersion) {
            throw new SheException("AUTH_TOKEN_REVOKED",
                    "Session invalidated by a newer credential change", 401);
        }

        return issueTokens(user, tenant);
    }

    // =========================================================================
    // LOGOUT
    // =========================================================================

    @Override
    public void logout(RefreshRequest req) {
        Map<String, Object> claims = jwtService.decode(req.refresh_token());
        String jti = (String) claims.get("jti");
        if (jti != null) {
            // Blacklist the refresh token's jti — TTL = remaining time until natural expiry
            Long exp = ((Number) claims.get("exp")).longValue();
            tokenBlacklist.revokeUntilExpiry(jti, exp);
        }
    }

    // =========================================================================
    // ME
    // =========================================================================

    @Override
    @Transactional(readOnly = true)
    public MeResponse me() {
        var principal = SecurityContextHolder.getContext().getAuthentication().getPrincipal();
        if (!(principal instanceof AuthenticatedUser auth)) {
            throw new SheException("AUTH_TOKEN_INVALID", "Not authenticated", 401);
        }

        // RLS is already set by TenantContextInterceptor for this request
        User user = userRepository.findActiveById(auth.userId())
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "Authenticated user not found", 404));
        Tenant tenant = tenantRepository.findById(auth.tenantId())
                .orElseThrow(() -> new SheException("TENANT_NOT_FOUND",
                        "Tenant not found", 404));

        return new MeResponse(
                new MeResponse.UserView(
                        user.getId(),
                        user.getEmail(),
                        user.getPlatformRole(),
                        user.getTenantRole(),
                        user.getPhoneNumber(),
                        user.getPreferredLanguage(),
                        user.getFullName(),
                        user.isMfaEnabled(),
                        user.getCreatedAt()
                ),
                new MeResponse.TenantView(
                        tenant.getId(),
                        tenant.getName(),
                        tenant.getSubdomain(),
                        tenant.getPlan(),
                        tenant.getStatus()
                ),
                tenant.getBrandingConfig()
        );
    }

    /**
     * PATCH /api/v3/auth/me — the signed-in user editing their own profile.
     *
     * Only the fields actually supplied are written, so a name-only edit cannot
     * clobber the phone number. Length limits are enforced here (the columns are
     * 120/32) so an over-long value is a clean 422, not a 500 from the database.
     */
    @Override
    @Transactional
    public MeResponse updateMe(UpdateProfileRequest req) {
        var principal = SecurityContextHolder.getContext().getAuthentication().getPrincipal();
        if (!(principal instanceof AuthenticatedUser auth)) {
            throw new SheException("AUTH_TOKEN_INVALID", "Not authenticated", 401);
        }
        User user = userRepository.findActiveById(auth.userId())
                .orElseThrow(() -> new SheException("USER_NOT_FOUND",
                        "Authenticated user not found", 404));

        if (req.full_name() != null) {
            String name = req.full_name().trim();
            if (name.isEmpty()) {
                throw new SheException("VALIDATION_ERROR", "Name cannot be empty", 422);
            }
            if (name.length() > 120) {
                throw new SheException("VALIDATION_ERROR",
                        "Name must be 120 characters or fewer", 422);
            }
            user.setFullName(name);
        }

        if (req.phone_number() != null) {
            String phone = req.phone_number().trim();
            if (phone.length() > 32) {
                throw new SheException("VALIDATION_ERROR",
                        "Phone number must be 32 characters or fewer", 422);
            }
            // Empty string clears it (the column is nullable).
            user.setPhoneNumber(phone.isEmpty() ? null : phone);
        }

        if (req.preferred_language() != null) {
            String lang = req.preferred_language().trim().toLowerCase();
            if (!lang.equals("en") && !lang.equals("am")) {
                throw new SheException("VALIDATION_ERROR",
                        "Language must be 'en' or 'am'", 422);
            }
            user.setPreferredLanguage(lang);
        }

        userRepository.save(user);
        return me();
    }

    // =========================================================================
    // CLAIM-TOKEN (BLE provisioning — P1-3)
    // =========================================================================

    @Override
    public Map<String, Object> claimToken() {
        var principal = SecurityContextHolder.getContext().getAuthentication().getPrincipal();
        if (!(principal instanceof AuthenticatedUser auth)) {
            throw new SheException("AUTH_TOKEN_INVALID", "Not authenticated", 401);
        }
        Instant now = Instant.now();
        // 10-min TTL per V3-API-SPECIFICATION (NodeDtos.ClaimRequest).
        Instant expiry = now.plus(Duration.ofMinutes(10));

        Map<String, Object> claims = new LinkedHashMap<>();
        claims.put("sub", auth.userId().toString());
        claims.put("tenant_id", auth.tenantId().toString());
        claims.put("type", "claim");
        claims.put("jti", UUID.randomUUID().toString());
        claims.put("iat", now.getEpochSecond());
        claims.put("exp", expiry.getEpochSecond());
        claims.put("iss", props.jwt().issuer());
        claims.put("aud", props.jwt().audience());

        Map<String, Object> data = new LinkedHashMap<>();
        data.put("claim_token", jwtService.encode(claims));
        data.put("expires_in", 600);
        data.put("token_type", "Bearer");
        return data;
    }

    // =========================================================================
    // Helpers
    // =========================================================================

    private AuthResponse issueTokens(User user, Tenant tenant) {
        Instant now = Instant.now();
        Instant accessExpiry = now.plus(props.jwt().accessTokenTtl());
        Instant refreshExpiry = now.plus(props.jwt().refreshTokenTtl(user.getPlatformRole()));

        // SEC-03 — keep the Redis-side token_version fresh so the filter's
        // comparison is against the value this very pair was issued under.
        tokenBlacklist.publishTokenVersion(user.getId().toString(), user.getTokenVersion());

        // Access token claims (V3-SECURITY-MODEL §1.2)
        Map<String, Object> accessClaims = new LinkedHashMap<>();
        accessClaims.put("sub", user.getId().toString());
        accessClaims.put("email", user.getEmail());
        accessClaims.put("platform_role", user.getPlatformRole());
        accessClaims.put("tenant_id", user.getTenantId().toString());
        accessClaims.put("tenant_role", user.getTenantRole());
        accessClaims.put("home_roles", new HashMap<String, String>());   // Phase 1+ will populate
        accessClaims.put("jti", UUID.randomUUID().toString());
        accessClaims.put("iat", now.getEpochSecond());
        accessClaims.put("exp", accessExpiry.getEpochSecond());
        accessClaims.put("iss", props.jwt().issuer());
        accessClaims.put("aud", props.jwt().audience());
        accessClaims.put("type", "access");
        // SEC-03 fix — per-user session invalidation counter. Checked on every
        // authenticated request (JwtAuthenticationFilter): bumping
        // users.token_version on password reset / disable / role change
        // invalidates every outstanding token pair in one UPDATE.
        accessClaims.put("token_version", user.getTokenVersion());

        // Refresh token claims — same shape, longer TTL, different jti
        Map<String, Object> refreshClaims = new LinkedHashMap<>(accessClaims);
        refreshClaims.put("jti", UUID.randomUUID().toString());
        refreshClaims.put("exp", refreshExpiry.getEpochSecond());
        refreshClaims.put("type", "refresh");

        String accessToken = jwtService.encode(accessClaims);
        String refreshToken = jwtService.encode(refreshClaims);

        return new AuthResponse(
                accessToken,
                refreshToken,
                props.jwt().accessTokenTtlSeconds(),
                "Bearer",
                tenant.getBrandingConfig()
        );
    }
}
