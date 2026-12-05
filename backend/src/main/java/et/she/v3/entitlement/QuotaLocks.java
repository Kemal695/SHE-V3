package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Component;

import java.util.LinkedHashMap;
import java.util.Map;
import java.util.UUID;

/**
 * The runtime face of quota conformance (V53). {@link QuotaSweepService} WRITES
 * the locks; every operate path READS them through this class.
 *
 * <p>SEC-06 gates creation; this gates <b>operation</b>. Without it a locked
 * device would still respond to commands, a locked scene would still run and a
 * locked home would keep executing its automations — locks that change nothing
 * are decoration.
 *
 * <p>Lookups are BY RESOURCE, not by customer: the call sites (device command,
 * scene activation, automation fire, home access) know the resource id, and the
 * actor may be any member of the home, not the owner whose quota was exceeded.
 * {@code quota_locks} is RLS-scoped to the tenant, so a member of the same
 * tenant sees the lock and is correctly blocked; an unrelated tenant never
 * touches these resources in the first place.
 *
 * <p>When no RLS context is set (a system path that forgot its GUC) the policy
 * hides every row and every check passes — failing open to the pre-V53
 * behaviour, never to phantom locks. The scheduled sweep and the MQTT paths
 * both run with a tenant/platform GUC, so the automations skip below is real.
 */
@Component
public class QuotaLocks {

    private final JdbcTemplate jdbc;

    public QuotaLocks(JdbcTemplate jdbc) {
        this.jdbc = jdbc;
    }

    // ── lookups ───────────────────────────────────────────────────────────────

    /** Is this exact resource paused by the sweep? */
    public boolean isResourceLocked(String resourceType, UUID resourceId) {
        if (resourceId == null) {
            return false;
        }
        return Boolean.TRUE.equals(jdbc.queryForObject("""
                SELECT EXISTS (SELECT 1 FROM quota_locks
                                WHERE resource_type = ? AND resource_id = ?)
                """, Boolean.class, resourceType, resourceId));
    }

    /** Is this home paused? Everything inside a paused home is frozen with it. */
    public boolean isHomeLocked(UUID homeId) {
        return isResourceLocked("home", homeId);
    }

    /**
     * All paused resource ids of one type — the batch lookup for the system
     * paths (scheduled + sensor automations), which iterate every enabled rule
     * once a minute and must not pay a query per rule.
     */
    public java.util.Set<UUID> pausedIds(String resourceType) {
        return new java.util.HashSet<>(jdbc.queryForList(
                "SELECT resource_id FROM quota_locks WHERE resource_type = ?",
                UUID.class, resourceType));
    }

    /**
     * May this device be commanded? False when the device itself is locked OR
     * its home is — a locked home freezes all devices in it (and stops them
     * counting against {@code devices.total}, see {@link UsageResolver}).
     */
    public boolean isDeviceOperable(UUID deviceId, UUID homeId) {
        if (deviceId == null) {
            return !isHomeLocked(homeId);
        }
        return !lockedAny("device", deviceId, "home", homeId);
    }

    private boolean lockedAny(String typeA, UUID idA, String typeB, UUID idB) {
        if (idB == null) {
            return isResourceLocked(typeA, idA);
        }
        return Boolean.TRUE.equals(jdbc.queryForObject("""
                SELECT EXISTS (SELECT 1 FROM quota_locks
                                WHERE (resource_type = ? AND resource_id = ?)
                                   OR (resource_type = ? AND resource_id = ?))
                """, Boolean.class, typeA, idA, typeB, idB));
    }

    /**
     * May node-level commands (reboot, group_set, schedule_add, …) run? A node
     * is inoperable when its home is locked or ANY of its devices is — node
     * commands act on all channels at once and must not be a side door around
     * a single locked device.
     */
    public boolean isNodeOperable(UUID nodeId, UUID homeId) {
        if (nodeId == null) {
            return !isHomeLocked(homeId);
        }
        Boolean any = jdbc.queryForObject("""
                SELECT EXISTS (
                    SELECT 1 FROM quota_locks ql
                     WHERE (ql.resource_type = 'home' AND ql.resource_id = ?)
                        OR (ql.resource_type = 'device' AND ql.resource_id IN
                            (SELECT d.id FROM node_devices d WHERE d.node_id = ?))
                )
                """, Boolean.class, homeId, nodeId);
        return !Boolean.TRUE.equals(any);
    }

    // ── assertion helpers (the gates the services call) ───────────────────────

    /** Device gate for the shared write path (user and system callers alike). */
    public void assertDeviceOperable(UUID deviceId, UUID homeId) {
        if (!isDeviceOperable(deviceId, homeId)) {
            throw locked("device", deviceId, "This device is paused — your plan limit was exceeded.");
        }
    }

    /** Node-command gate (reboot / factory_reset / group_set / schedule_add). */
    public void assertNodeOperable(UUID nodeId, UUID homeId) {
        if (!isNodeOperable(nodeId, homeId)) {
            throw locked("node", nodeId, "This controller is paused — your plan limit was exceeded.");
        }
    }

    /** Scene activation gate. */
    public void assertSceneOperable(UUID sceneId, UUID homeId) {
        if (isResourceLocked("scene", sceneId) || isHomeLocked(homeId)) {
            throw locked("scene", sceneId, "This scene is paused — your plan limit was exceeded.");
        }
    }

    /** Manual automation trigger gate. */
    public void assertAutomationOperable(UUID automationId, UUID homeId) {
        if (isResourceLocked("automation", automationId) || isHomeLocked(homeId)) {
            throw locked("automation", automationId,
                    "This automation is paused — your plan limit was exceeded.");
        }
    }

    /**
     * Home-content gate: block CREATEs inside a paused home (claim a device,
     * add a scene/automation/member/room). Without this a locked home would be
     * an unlimited free store — its contents stop counting against every quota.
     */
    public void assertHomeOperable(UUID homeId) {
        if (isHomeLocked(homeId)) {
            throw locked("home", homeId,
                    "This home is paused — your plan limit was exceeded.");
        }
    }

    /** Member gate: a paused member loses operational access to the home. */
    public void assertMemberOperable(UUID homeMemberRowId) {
        if (isResourceLocked("member", homeMemberRowId)) {
            throw locked("member", homeMemberRowId,
                    "Your access to this home is paused — the owner's plan limit was exceeded.");
        }
    }

    private SheException locked(String resourceType, UUID resourceId, String message) {
        Map<String, Object> details = new LinkedHashMap<>();
        details.put("resourceType", resourceType);
        details.put("resourceId", String.valueOf(resourceId));
        details.put("upsellHint", Map.of("plan", "PREMIUM"));
        return new SheException("RESOURCE_LOCKED", message, 403, details);
    }
}
