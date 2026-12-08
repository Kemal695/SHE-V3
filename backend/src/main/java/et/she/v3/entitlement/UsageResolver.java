package et.she.v3.entitlement;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.UUID;

/**
 * Counts current usage from the existing domain tables — there is no separate
 * metering store in Phase 1 (design review defect D-02).
 *
 * <p><b>Who is the customer?</b> A user — specifically the home owner. Devices are
 * attached to a node, a node belongs to a home, and {@code homes.owner_user_id}
 * is the only durable link from a device to a paying person:
 *
 * <pre>users.id  ←  homes.owner_user_id  ←  nodes.home_id  ←  node_devices.node_id</pre>
 *
 * <p>Note that the live device table is {@code node_devices}, not {@code devices}
 * — the V7 table was renamed to {@code devices_legacy} when the node hierarchy
 * landed (V27). Counting {@code devices} fails with "relation does not exist".
 *
 * <p>Home members (ADMIN/MEMBER/GUEST) consume the <em>owner's</em> quota; they do
 * not have a quota of their own. That is why {@code members.max_members} counts
 * invited members and excludes the OWNER row.
 *
 * <p>Soft-deleted homes are excluded everywhere ({@code deleted_at IS NULL}).
 *
 * <p><b>Quota conformance (V53, 2026-12-06):</b> usage is the count of ACTIVE
 * resources. A resource paused by the conformance sweep ({@code quota_locks})
 * stops counting — that is the whole mechanism by which a lock releases
 * headroom: 28 devices with 23 locked count as 5, the customer is back within
 * their plan, and deleting or unlocking any of them frees a slot. A locked
 * HOME freezes everything in it: its devices, scenes, automations and members
 * stop counting for the owner too. When no RLS context is set the
 * {@code quota_locks} policy hides every row, {@code NOT EXISTS} is true, and
 * counts fall back to the pre-V53 numbers — failing open to grandfathering,
 * never to phantom locks.
 */
@Component
public class UsageResolver {

    private final JdbcTemplate jdbc;

    public UsageResolver(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    /**
     * Current usage for a customer-scoped counter key.
     *
     * @throws IllegalArgumentException for keys that are not counters, so a typo
     *                                  fails loudly instead of returning 0 and
     *                                  silently allowing everything.
     */
    public int currentUsage(UUID customerUserId, String key) {
        return switch (key) {
            case "devices.total" -> countDevices(customerUserId);
            case "homes.max_homes" -> countHomes(customerUserId);
            case "automations.max_rules" -> countAutomations(customerUserId);
            case "scenes.max_scenes" -> countScenes(customerUserId);
            case "members.max_members" -> countMembers(customerUserId);
            // devices.per_home is deliberately absent: it is a per-home cap and
            // cannot be answered without a home. Use currentUsageInHome().
            default -> throw new IllegalArgumentException(
                    "No usage resolver for entitlement key: " + key);
        };
    }

    /** Usage inside one home, for per-home caps such as {@code devices.per_home}. */
    public int currentUsageInHome(UUID homeId, String key) {
        if (!"devices.per_home".equals(key)) {
            throw new IllegalArgumentException(
                    "No home-scoped usage resolver for entitlement key: " + key);
        }
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM node_devices d
                  JOIN nodes n ON n.id = d.node_id
                 WHERE n.home_id = ?
                   AND n.deleted_at IS NULL
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'device' AND ql.resource_id = d.id)
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'home' AND ql.resource_id = n.home_id)
                """, Integer.class, homeId);
        return n == null ? 0 : n;
    }

    // ── queries ───────────────────────────────────────────────────────────────

    private int countDevices(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM node_devices d
                  JOIN nodes n ON n.id = d.node_id
                  JOIN homes h ON h.id = n.home_id
                 WHERE h.owner_user_id = ?
                   AND h.deleted_at IS NULL
                   AND n.deleted_at IS NULL
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'device' AND ql.resource_id = d.id)
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'home' AND ql.resource_id = h.id)
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }

    private int countHomes(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*) FROM homes h
                 WHERE h.owner_user_id = ? AND h.deleted_at IS NULL
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'home' AND ql.resource_id = h.id)
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }

    private int countAutomations(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM automations a
                  JOIN homes h ON h.id = a.home_id
                 WHERE h.owner_user_id = ?
                   AND h.deleted_at IS NULL
                   AND a.deleted_at IS NULL
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'automation' AND ql.resource_id = a.id)
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'home' AND ql.resource_id = h.id)
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }

    private int countScenes(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM scenes s
                  JOIN homes h ON h.id = s.home_id
                 WHERE h.owner_user_id = ?
                   AND h.deleted_at IS NULL
                   AND s.deleted_at IS NULL
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'scene' AND ql.resource_id = s.id)
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'home' AND ql.resource_id = h.id)
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }

    /** Invited members only — the owner is not a "member" against their own cap. */
    private int countMembers(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM home_members m
                  JOIN homes h ON h.id = m.home_id
                 WHERE h.owner_user_id = ?
                   AND h.deleted_at IS NULL
                   AND m.revoked_at IS NULL
                   AND m.role <> 'OWNER'
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'member' AND ql.resource_id = m.id)
                   AND NOT EXISTS (SELECT 1 FROM quota_locks ql
                                    WHERE ql.resource_type = 'home' AND ql.resource_id = h.id)
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }
}
