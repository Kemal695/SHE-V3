package et.she.v3.entitlement;

import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.UUID;

/**
 * Counts current usage from the existing domain tables — there is no separate
 * metering store in Phase 1 (design review defect D-02).
 *
 * <p><b>Who is the customer?</b> A user — specifically the home owner. Nodes and
 * devices hang off homes, and {@code homes.owner_user_id} is the only durable
 * link from a device to a paying person. So every count below resolves through:
 *
 * <pre>users.id  ←  homes.owner_user_id  ←  devices.home_id / automations / scenes</pre>
 *
 * <p>Home members (ADMIN/MEMBER/GUEST) consume the <em>owner's</em> quota; they do
 * not have a quota of their own. That is why {@code members.max_members} counts
 * invited members and excludes the OWNER row.
 *
 * <p>Soft-deleted homes are excluded everywhere ({@code deleted_at IS NULL}).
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
            case "devices.total" -> countDevices(customerUserId, null);
            case "devices.per_home" -> countDevices(customerUserId, null); // caller uses home-scoped variant
            case "homes.max_homes" -> countHomes(customerUserId);
            case "automations.max_rules" -> countAutomations(customerUserId);
            case "scenes.max_scenes" -> countScenes(customerUserId);
            case "members.max_members" -> countMembers(customerUserId);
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
        Integer n = jdbc.queryForObject(
                "SELECT count(*) FROM devices WHERE home_id = ?", Integer.class, homeId);
        return n == null ? 0 : n;
    }

    // ── queries ───────────────────────────────────────────────────────────────

    private int countDevices(UUID customerUserId, UUID homeId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM devices d
                  JOIN homes h ON h.id = d.home_id
                 WHERE h.owner_user_id = ?
                   AND h.deleted_at IS NULL
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }

    private int countHomes(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*) FROM homes
                 WHERE owner_user_id = ? AND deleted_at IS NULL
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }

    private int countAutomations(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM automations a
                  JOIN homes h ON h.id = a.home_id
                 WHERE h.owner_user_id = ? AND h.deleted_at IS NULL
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }

    private int countScenes(UUID customerUserId) {
        Integer n = jdbc.queryForObject("""
                SELECT count(*)
                  FROM scenes s
                  JOIN homes h ON h.id = s.home_id
                 WHERE h.owner_user_id = ? AND h.deleted_at IS NULL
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
                """, Integer.class, customerUserId);
        return n == null ? 0 : n;
    }
}
