package et.she.v3.security.filters;

import et.she.v3.config.SheProperties;
import jakarta.servlet.FilterChain;
import jakarta.servlet.ServletException;
import jakarta.servlet.http.HttpServletRequest;
import jakarta.servlet.http.HttpServletResponse;
import org.springframework.stereotype.Component;
import org.springframework.web.filter.OncePerRequestFilter;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;

/**
 * SEC-01 fix — handler-level authentication for every /internal/** request.
 *
 * Before: SecurityConfig had {@code .requestMatchers("/internal/**").permitAll()}
 * with the comment "protected by network ACL in prod". No nginx /internal
 * location existed, the backend set no server.address (bound every interface)
 * and no document stated the firewall rule — so anything that could reach
 * port 8080 could mint CA-signed device certificates for an arbitrary CN,
 * revoke any certificate by serial, insert device_certs rows and evaluate
 * entitlements. MqttAuthController.verifyInternalToken already implemented
 * the right pattern (X-Internal-Token header, fail-closed when unset); this
 * filter makes it mandatory for the whole prefix and keeps the request
 * matcher permitAll only so THIS filter (not Spring Security's 401 entry
 * point) produces the response.
 *
 * The compare is constant-time (SEC-10): MessageDigest.isEqual over the
 * UTF-8 bytes of presented vs configured token.
 */
@Component
public class InternalTokenFilter extends OncePerRequestFilter {

    private final SheProperties props;

    public InternalTokenFilter(SheProperties props) {
        this.props = props;
    }

    @Override
    protected void doFilterInternal(HttpServletRequest request,
                                    HttpServletResponse response,
                                    FilterChain chain) throws ServletException, IOException {
        String expected = props.mqtt().internalToken();
        if (expected == null || expected.isBlank()) {
            // Fail-closed — an unset token must never mean "open".
            response.setStatus(500);
            response.setContentType("application/json");
            response.getWriter().write("""
                {"error":{"code":"INTERNAL_ERROR","message":"Internal token not configured","http_status":500}}
                """);
            return;
        }
        String presented = request.getHeader("X-Internal-Token");
        if (presented == null || !MessageDigest.isEqual(
                presented.getBytes(StandardCharsets.UTF_8),
                expected.getBytes(StandardCharsets.UTF_8))) {
            response.setStatus(401);
            response.setContentType("application/json");
            response.getWriter().write("""
                {"error":{"code":"AUTH_TOKEN_INVALID","message":"Invalid internal token","http_status":401}}
                """);
            return;
        }
        chain.doFilter(request, response);
    }

    @Override
    protected boolean shouldNotFilter(HttpServletRequest request) {
        // Only the internal prefix; everything else is handled by the
        // JwtAuthenticationFilter / the security chain as before.
        return !request.getRequestURI().startsWith("/internal");
    }
}
