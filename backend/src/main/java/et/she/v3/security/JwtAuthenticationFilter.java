package et.she.v3.security;

import et.she.v3.errors.SheException;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.security.authentication.UsernamePasswordAuthenticationToken;
import org.springframework.security.core.authority.SimpleGrantedAuthority;
import org.springframework.security.core.context.SecurityContextHolder;
import org.springframework.security.web.authentication.WebAuthenticationDetailsSource;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.util.HashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Parses `Authorization: Bearer <jwt>` header, verifies the JWT via {@link JwtService},
 * and populates the Spring Security context with an {@link AuthenticatedUser} principal.
 *
 * V3-SECURITY-MODEL §1.2 — JWT claims:
 *   sub            = user_id (UUID)
 *   email          = user email
 *   platform_role  = USER | PLATFORM_ADMIN | SUPER_ADMIN
 *   tenant_id      = UUID
 *   tenant_role    = TENANT_ADMIN | TENANT_INSTALLER | TENANT_VIEWER | null
 *   home_roles     = Map<home_id, role>  (cached snapshot, 5-min TTL)
 *   jti            = unique token ID for blacklist
 */
public class JwtAuthenticationFilter extends OncePerRequestFilter {

    private final JwtService jwtService;
    private final TokenBlacklistService blacklistService;

    public JwtAuthenticationFilter(JwtService jwtService, TokenBlacklistService blacklistService) {
        this.jwtService = jwtService;
        this.blacklistService = blacklistService;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain chain) throws ServletException, IOException {
        String header = request.getHeader("Authorization");
        if (header == null || !header.startsWith("Bearer ")) {
            chain.doFilter(request, response);
            return;
        }
        String token = header.substring(7).trim();
        try {
            Map<String, Object> claims = jwtService.decode(token);

            // SEC-02 fix — enforce the token class at authentication time.
            // Only type=access tokens authenticate a request. type=refresh
            // must never be usable as a bearer credential (a stolen 30-day
            // refresh token used to work directly as an access token), and
            // type=claim is only accepted where the claim flow explicitly
            // decodes it (NodeServiceImpl checks the type itself).
            // Impersonation tokens carry type=access *plus* impersonated_by:
            // they authenticate normally; the 'imp:' jti prefix is already
            // recorded in the audit chain by ImpersonationService.
            String tokenType = (String) claims.get("type");
            if (!"access".equals(tokenType)) {
                throw new SheException("AUTH_TOKEN_INVALID",
                        "Only access tokens authenticate requests (got type=" + tokenType + ")", 401);
            }

            // SEC-02 fix — consult the jti blacklist on EVERY authenticated
            // request, not only at the refresh endpoint. Without this, a
            // revoked (blacklisted) refresh token kept working as an access
            // token until natural expiry, and logout did not shorten any
            // session that was already holding a live access token.
            String jti = (String) claims.get("jti");
            if (jti == null) {
                throw new SheException("AUTH_TOKEN_INVALID", "Missing jti claim", 401);
            }
            if (blacklistService.isRevoked(jti)) {
                throw new SheException("AUTH_TOKEN_REVOKED", "Token has been revoked", 401);
            }

            Object subObj = claims.get("sub");
            if (subObj == null) {
                throw new SheException("AUTH_TOKEN_INVALID", "Missing sub claim", 401);
            }
            UUID userId = UUID.fromString(subObj.toString());

            // SEC-03 fix — per-user session invalidation. When the user's
            // token_version has been bumped (password reset, account disable,
            // role change), every token issued BEFORE the bump stops
            // authenticating immediately, instead of living out its TTL.
            // Tokens without the claim are pre-V51 tokens; they are only
            // accepted when no version has ever been published for the user.
            Object tvObj = claims.get("token_version");
            Long currentVersion = blacklistService.currentTokenVersion(userId.toString());
            if (tvObj != null && currentVersion != null) {
                long claimVersion = ((Number) tvObj).longValue();
                if (claimVersion < currentVersion) {
                    throw new SheException("AUTH_TOKEN_REVOKED",
                            "Session invalidated by a newer credential change", 401);
                }
            } else if (tvObj == null && currentVersion != null && currentVersion > 0) {
                throw new SheException("AUTH_TOKEN_REVOKED",
                        "Session invalidated by a newer credential change", 401);
            }

            Object tenantObj = claims.get("tenant_id");
            UUID tenantId = tenantObj != null ? UUID.fromString(tenantObj.toString()) : null;

            @SuppressWarnings("unchecked")
            Map<String, String> homeRoles = (Map<String, String>) claims.getOrDefault("home_roles", new HashMap<>());

            AuthenticatedUser user = new AuthenticatedUser(
                    userId,
                    (String) claims.get("email"),
                    (String) claims.get("platform_role"),
                    tenantId,
                    (String) claims.get("tenant_role"),
                    homeRoles,
                    (String) claims.get("jti")
            );

            // Build Spring Security authorities from platform_role + tenant_role
            List<SimpleGrantedAuthority> authorities = new java.util.ArrayList<>();
            authorities.add(new SimpleGrantedAuthority("ROLE_" + user.platformRole()));
            if (user.tenantRole() != null) {
                authorities.add(new SimpleGrantedAuthority("ROLE_" + user.tenantRole()));
            }

            UsernamePasswordAuthenticationToken auth =
                    new UsernamePasswordAuthenticationToken(user, null, authorities);
            auth.setDetails(new WebAuthenticationDetailsSource().buildDetails(request));
            SecurityContextHolder.getContext().setAuthentication(auth);

        } catch (SheException e) {
            response.setStatus(e.getHttpStatus());
            response.setContentType("application/json");
            // SEC-14 fix — the body used to be built with String.formatted(): a
            // message containing a double quote (attacker-influenced token
            // content can reach some messages) produced malformed JSON, and
            // control characters could smuggle into the response. Escape it.
            response.getWriter().write("""
                {"error":{"code":"%s","message":"%s","http_status":%d}}
                """.formatted(escapeJson(e.getCode()), escapeJson(e.getMessage()), e.getHttpStatus()));
            return;
        } catch (Exception e) {
            response.setStatus(401);
            response.setContentType("application/json");
            response.getWriter().write("""
                {"error":{"code":"AUTH_TOKEN_INVALID","message":"Invalid authentication token","http_status":401}}
                """);
            return;
        }

        chain.doFilter(request, response);
    }

    /**
     * SEC-14 — minimal JSON string escaping for the filter's hand-built error
     * envelope (the filter runs before the Spring MVC exception machinery, so
     * it cannot use the configured ObjectMapper). Handles quote, backslash and
     * the control-character range.
     */
    private static String escapeJson(String s) {
        if (s == null) return "";
        StringBuilder sb = new StringBuilder(s.length() + 8);
        for (int i = 0; i < s.length(); i++) {
            char c = s.charAt(i);
            switch (c) {
                case '"' -> sb.append("\\\"");
                case '\\' -> sb.append("\\\\");
                case '\n' -> sb.append("\\n");
                case '\r' -> sb.append("\\r");
                case '\t' -> sb.append("\\t");
                default -> {
                    if (c < 0x20) sb.append(' '); else sb.append(c);
                }
            }
        }
        return sb.toString();
    }
}
