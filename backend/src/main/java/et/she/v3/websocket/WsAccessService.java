package et.she.v3.websocket;

import et.she.v3.security.AuthenticatedUser;
import et.she.v3.security.TenantContextInterceptor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.UUID;

/**
 * Home-access resolution for WebSocket sessions (V3.4 review H2).
 *
 * <p>The WebSocket handler threads carry no request {@code SecurityContext}, so
 * {@code TenantContextAspect} never opens the tenant GUC window for them. These
 * helpers open it explicitly for the duration of one read, using the identity
 * that the handshake interceptor already authenticated and stored on the
 * session.</p>
 *
 * <p>Every session is scoped to the homes its user may actually see. That is
 * the customer boundary in the shared B2C tenant — tenant-level fan-out would
 * deliver one customer's device activity to every other customer.</p>
 */
@Service
public class WsAccessService {

    private final JdbcTemplate jdbc;
    private final TenantContextInterceptor tenantContext;

    public WsAccessService(JdbcTemplate jdbc, TenantContextInterceptor tenantContext) {
        this.jdbc = jdbc;
        this.tenantContext = tenantContext;
    }

    /**
     * The homes this user may receive events for: every home they are an active
     * member of, or — for tenant and platform admins — every home in the tenant.
     */
    @Transactional(readOnly = true)
    public Set<UUID> accessibleHomeIds(AuthenticatedUser user) {
        if (user == null || user.tenantId() == null) return Set.of();
        tenantContext.setRlsGucs(user.tenantId(), false);

        boolean tenantAdmin = "TENANT_ADMIN".equals(user.tenantRole()) || user.isSuperAdmin();
        List<UUID> ids = tenantAdmin
                ? jdbc.queryForList(
                        "SELECT id FROM homes WHERE tenant_id = ? AND deleted_at IS NULL",
                        UUID.class, user.tenantId())
                : jdbc.queryForList(
                        "SELECT home_id FROM home_members WHERE user_id = ? AND revoked_at IS NULL",
                        UUID.class, user.userId());
        return new HashSet<>(ids);
    }

    /** The home a node belongs to, or null when unknown / unclaimed. */
    @Transactional(readOnly = true)
    public UUID homeIdOfNode(AuthenticatedUser user, UUID nodeId) {
        if (user == null || user.tenantId() == null || nodeId == null) return null;
        tenantContext.setRlsGucs(user.tenantId(), false);
        List<UUID> ids = jdbc.queryForList(
                "SELECT home_id FROM nodes WHERE id = ?", UUID.class, nodeId);
        return ids.isEmpty() || ids.get(0) == null ? null : ids.get(0);
    }
}
