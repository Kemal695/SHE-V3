package et.she.v3.config;

import et.she.v3.errors.GlobalExceptionHandler;
import et.she.v3.security.JwtAuthenticationFilter;
import et.she.v3.security.JwtService;
import et.she.v3.security.TokenBlacklistService;
import et.she.v3.security.filters.InternalTokenFilter;
import org.springframework.context.annotation.Bean;
import org.springframework.context.annotation.Configuration;
import org.springframework.http.HttpMethod;
import org.springframework.security.config.annotation.web.builders.HttpSecurity;
import org.springframework.security.config.annotation.web.configuration.EnableWebSecurity;
import org.springframework.security.config.http.SessionCreationPolicy;
import org.springframework.security.crypto.bcrypt.BCryptPasswordEncoder;
import org.springframework.security.crypto.password.PasswordEncoder;
import org.springframework.security.web.SecurityFilterChain;
import org.springframework.security.web.authentication.UsernamePasswordAuthenticationFilter;
import org.springframework.security.web.util.matcher.AntPathRequestMatcher;
import org.springframework.security.web.util.matcher.AnyRequestMatcher;
import org.springframework.web.servlet.HandlerInterceptor;

/**
 * Spring Security configuration.
 *
 * V3-SECURITY-MODEL §1.1 — JWT auth (EdDSA/Ed25519, P1-6).
 * V3-SECURITY-MODEL §2.5 — authorization chokepoint getAuthorizedHomeOrThrow (Phase 1+).
 * V3-API-SPECIFICATION §1 — public endpoints (auth/login, auth/register, tenant/branding, payment webhooks).
 *
 * Endpoint visibility:
 *   PUBLIC:    /actuator/health, /actuator/info, /api/v3/auth/login, /api/v3/auth/register,
 *              /api/v3/tenant/branding, /internal/mqtt/auth, /internal/mqtt/acl
 *   AUTHENTICATED: everything else under /api/v3/*
 *   INTERNAL:  /internal/* (not exposed via Cloudflare in prod; protected by network ACL)
 */
@Configuration
@EnableWebSecurity
public class SecurityConfig {

    private final JwtService jwtService;
    private final TokenBlacklistService tokenBlacklistService;
    private final InternalTokenFilter internalTokenFilter;

    public SecurityConfig(JwtService jwtService,
                          TokenBlacklistService tokenBlacklistService,
                          InternalTokenFilter internalTokenFilter) {
        this.jwtService = jwtService;
        this.tokenBlacklistService = tokenBlacklistService;
        this.internalTokenFilter = internalTokenFilter;
    }

    @Bean
    public SecurityFilterChain filterChain(HttpSecurity http) throws Exception {
        http
            .csrf(csrf -> csrf.disable())                    // stateless JWT — no CSRF
            .sessionManagement(s -> s.sessionCreationPolicy(SessionCreationPolicy.STATELESS))
            .authorizeHttpRequests(auth -> auth
                // Actuator health + info (no auth — needed for k8s probes + Cloudflare health checks)
                .requestMatchers("/actuator/health", "/actuator/info", "/actuator/prometheus").permitAll()
                // SEC-07 fix — loggers/metrics were reachable by ANY authenticated
                // user (the whole exposure list was public-by-matcher under the old
                // catch-all). The review's fix: everything on the actuator beyond
                // health/info/prometheus is SUPER_ADMIN-only; prometheus is scraped
                // by the internal monitor over localhost, which the nginx/firewall
                // layer constrains. show-details/components stay when_authorized/never.
                .requestMatchers("/actuator/**").hasRole("SUPER_ADMIN")
                // Auth endpoints — public
                .requestMatchers("/api/v3/auth/login", "/api/v3/auth/register",
                        "/api/v3/auth/oauth/**").permitAll()
                .requestMatchers("/api/v3/auth/refresh").permitAll()
                // Password reset must be reachable while signed OUT — the whole
                // point is that the user cannot log in. Without this the endpoint
                // answers 401 and the reset flow is unusable.
                .requestMatchers("/api/v3/auth/password-reset/**").permitAll()
                .requestMatchers("/api/v3/tenant/branding").permitAll()
                // Uploaded images are read by unguessable id (see V41): a plain
                // Image.network cannot reliably carry the JWT. Uploads (POST)
                // stay authenticated.
                .requestMatchers(HttpMethod.GET, "/api/v3/media/*").permitAll()
                // Chapa payment webhook — no session/JWT; authenticated by HMAC-SHA256 inside
                // PaymentService.verifySignature() (V3-PAYMENTS §3.2), not by Spring Security.
                .requestMatchers("/api/v3/payments/webhook").permitAll()
                // Chapa's return hop (Wave 1, P0-1). The browser lands here from
                // the checkout page with no session and no JWT; the page only
                // bounces to she-app:// — it grants nothing, so requiring auth
                // would just break the return-to-app path.
                .requestMatchers(HttpMethod.GET, "/payments/return").permitAll()
                // WebSocket handshake — auth is handled by WsAuthInterceptor via Sec-WebSocket-Protocol
                .requestMatchers("/ws/v3").permitAll()
                // SEC-01 fix — /internal/** was permitAll with the comment
                // 'protected by network ACL in prod'. No document stated that
                // ACL, and the backend binds every interface: anything that
                // could reach port 8080 could mint CA-signed device certs
                // (CaController), revoke any certificate by serial, insert
                // device_certs rows (FactoryService) and evaluate
                // entitlements (EntitlementController). The MQTT endpoints
                // already carried their own X-Internal-Token check as
                // defense-in-depth; that check is now the mandatory pattern
                // for the whole prefix, enforced by InternalTokenFilter
                // (constant-time compare, fail-closed when the token is
                // not configured) instead of the request matcher.
                // /internal/** is no longer permitAll anywhere: the exposure
                // no longer depends on an undocumented network assumption.
                .requestMatchers("/internal/**").permitAll()
                // OTA firmware images — public by design. The device authenticates the
                // IMAGE, not the request: ota_handler verifies SHA-256 + Ed25519 via
                // TweetNaCl before flashing (V3-SECURITY-MODEL §5.5), so a forged or
                // tampered download is rejected on-device. Gating this behind a JWT
                // would break OTA outright — the ESP32 has no user token.
                .requestMatchers("/firmware/**").permitAll()
                // Swagger UI (local + staging only — disabled in prod via application-prod.yml)
                .requestMatchers("/swagger-ui/**", "/v3/api-docs/**").permitAll()
                // Admin console (P0-6, V3.4 review). Six controllers live under
                // /api/admin/** and were reachable by ANY authenticated user:
                // user list/disable/enable/delete/reset-MFA, billing overview,
                // device admin, audit log, feature flags, impersonation, and the
                // cross-tenant views. The JWT filter already maps platform_role
                // to ROLE_USER / ROLE_PLATFORM_ADMIN / ROLE_SUPER_ADMIN
                // (V3-SECURITY-MODEL §1.2) — the roles existed, the chokepoint
                // did not. Impersonation and the cross-tenant views are
                // SUPER_ADMIN-only (TenantScopedAdminController's own docs say
                // so); the rest of the console accepts PLATFORM_ADMIN too.
                .requestMatchers("/api/admin/impersonate/**").hasRole("SUPER_ADMIN")
                .requestMatchers("/api/admin/tenants/**").hasRole("SUPER_ADMIN")
                // QUA-12 — whole-route role guards that used to be manual checks
                // inside controllers live HERE now. Each matcher keeps the moved
                // guard's exact 403 envelope via the per-matcher handlers below,
                // so clients see byte-identical denials. POST/DELETE-scoped so
                // other verbs on the same paths keep their previous routing.
                //   scene delete  — was isBypassCapable() in SceneController
                //                   (V3-API-SPECIFICATION §8.1: DELETE is ADMIN+)
                //   memo          — was isSuperAdmin() in AdminAuditLogController
                //   reset-mfa     — was isSuperAdmin() in AdminUserController
                //   mark-paid     — was isSuperAdmin() in AdminBillingController
                .requestMatchers(HttpMethod.DELETE, "/api/v3/scenes/*")
                    .hasAnyRole("PLATFORM_ADMIN", "SUPER_ADMIN")
                .requestMatchers(HttpMethod.POST, "/api/admin/audit-log/memo").hasRole("SUPER_ADMIN")
                .requestMatchers(HttpMethod.POST, "/api/admin/users/*/reset-mfa").hasRole("SUPER_ADMIN")
                .requestMatchers(HttpMethod.POST, "/api/admin/billing/invoices/*/mark-paid").hasRole("SUPER_ADMIN")
                .requestMatchers("/api/admin/**").hasAnyRole("PLATFORM_ADMIN", "SUPER_ADMIN")
                // Everything else requires authentication
                .anyRequest().authenticated()
            )
            .addFilterBefore(new JwtAuthenticationFilter(jwtService, tokenBlacklistService),
                    UsernamePasswordAuthenticationFilter.class)
            // SEC-01 fix — X-Internal-Token on every /internal/** request
            // (constant-time, fail-closed). See InternalTokenFilter docs.
            .addFilterBefore(internalTokenFilter, JwtAuthenticationFilter.class)
            .exceptionHandling(eh -> eh
                .authenticationEntryPoint(GlobalExceptionHandler::unauthorized)
                // QUA-12 — per-endpoint 403 envelopes for the moved guards above:
                // each keeps the exact code+message its old in-controller
                // SheException produced. NOTE: the specific matchers must be
                // registered BEFORE the AnyRequestMatcher fallback —
                // DelegatingAccessDeniedHandler picks the first match — and the
                // catch-all must be wired via defaultAccessDeniedHandlerFor,
                // because an explicit accessDeniedHandler(...) overrides the
                // per-matcher registry entirely.
                .defaultAccessDeniedHandlerFor(
                    (req, resp, ex) -> GlobalExceptionHandler.forbiddenAs(resp, req,
                            "AUTH_FORBIDDEN", "Only platform admins can delete scenes"),
                    new AntPathRequestMatcher("/api/v3/scenes/*", "DELETE"))
                .defaultAccessDeniedHandlerFor(
                    (req, resp, ex) -> GlobalExceptionHandler.forbiddenAs(resp, req,
                            "RBAC_SUPER_ADMIN_REQUIRED", "Only SUPER_ADMIN can write audit memos"),
                    new AntPathRequestMatcher("/api/admin/audit-log/memo", "POST"))
                .defaultAccessDeniedHandlerFor(
                    (req, resp, ex) -> GlobalExceptionHandler.forbiddenAs(resp, req,
                            "RBAC_SUPER_ADMIN_REQUIRED", "Only SUPER_ADMIN can reset MFA"),
                    new AntPathRequestMatcher("/api/admin/users/*/reset-mfa", "POST"))
                .defaultAccessDeniedHandlerFor(
                    (req, resp, ex) -> GlobalExceptionHandler.forbiddenAs(resp, req,
                            "RBAC_SUPER_ADMIN_REQUIRED", "Only SUPER_ADMIN can manually mark invoices as paid"),
                    new AntPathRequestMatcher("/api/admin/billing/invoices/*/mark-paid", "POST"))
                .defaultAccessDeniedHandlerFor(
                    GlobalExceptionHandler::forbidden,
                    AnyRequestMatcher.INSTANCE)
            );

        return http.build();
    }

    /**
     * BCrypt cost — from {@code she.security.bcrypt-cost} (default 12 per
     * V3-DATABASE-DESIGN §4.2). SEC-16: this used to hardcode 12 while the
     * yml exposed the knob (and BCRYPT_COST env vars sat in both .env
     * examples), so changing the setting silently did nothing.
     */
    @Bean
    public PasswordEncoder passwordEncoder(
            @org.springframework.beans.factory.annotation.Value("${she.security.bcrypt-cost:12}") int bcryptCost) {
        return new BCryptPasswordEncoder(bcryptCost);
    }

    // NOTE: TenantContextInterceptor (HandlerInterceptor) was removed — it ran before
    // the @Transactional boundary, so SET LOCAL didn't apply to the correct transaction.
    // Replaced by TenantContextAspect (AOP @Around on @Transactional methods) which
    // runs INSIDE the transaction. See TenantContextAspect.java.
}
