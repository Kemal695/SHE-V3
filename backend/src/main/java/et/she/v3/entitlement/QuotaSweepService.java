package et.she.v3.entitlement;

import et.she.v3.errors.SheException;
import et.she.v3.security.TenantContextInterceptor;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.core.env.Environment;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.OffsetDateTime;
import java.time.ZoneOffset;
import java.util.ArrayList;
import java.util.Comparator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Quota conformance (V53, 2026-12-06): bring a customer's EXISTING resources
 * back in line with what their plan — plus any live giveaways — allows.
 *
 * <p>SEC-06 enforcement answers "may I create another one?"; until now nothing
 * answered "what about the 28 devices I already have on a 5-device plan?".
 * Creation gating is deliberately non-retroactive, so over-quota resources
 * survive forever: past downgrades, expired gifts and pre-enforcement growth
 * all grandfather silently. This service closes that loop without destroying
 * customer data:
 *
 * <ol>
 *   <li><b>Grace.</b> The first time a key is seen over its limit, a
 *       {@code quota_states} row stamps {@code over_since}/{@code grace_until}
 *       (default 14 days, {@code ent.quota.grace-days}). Nothing is locked
 *       during the grace window; the customer is told to choose keepers or
 *       conform (upgrade / delete).</li>
 *   <li><b>Soft lock.</b> When the grace elapses — and only in
 *       {@code enforce} mode — the excess resources are PAUSED via
 *       {@code quota_locks}. Nothing is ever deleted; the rows stay, the UI
 *       shows them greyed out, and every lock auto-releases the moment the
 *       customer is back within their entitlements (upgrade, a new gift, or
 *       deleting other resources).</li>
 *   <li><b>Keeper choice.</b> {@code quota_keepers} records which resources
 *       the customer wants to survive. The sweep locks non-keepers first
 *       (newest first), so an explicit choice always wins. Without a choice
 *       the oldest resources are kept — the ones with history attached.</li>
 * </ol>
 *
 * <p>Rollout lever, same idiom as SEC-06 (D-07): {@code ent.check.sweep.mode}
 * = {@code off} | {@code shadow} | {@code enforce}. {@code shadow} records the
 * grace state and logs what would lock; only {@code enforce} writes locks.
 *
 * <p><b>Giveaways are never plans.</b> The sweep never looks at campaigns
 * directly — it consumes the same {@link EntitlementService#evaluate} merge as
 * every enforcement point, and the engine's {@code lift} rule means a gift can
 * only raise a value: an active giveaway widens the effective limit and its
 * expiry naturally re-tightens it. No enrollment ever changes
 * {@code subscriptions} or {@code plan_versions}.
 */
@Service
public class QuotaSweepService {

    private static final Logger log = LoggerFactory.getLogger(QuotaSweepService.class);

    /** Countable keys and the resource each one counts. */
    private static final Map<String, String> RESOURCE_TYPES = new LinkedHashMap<>();
    static {
        RESOURCE_TYPES.put("devices.total", "device");
        RESOURCE_TYPES.put("scenes.max_scenes", "scene");
        RESOURCE_TYPES.put("automations.max_rules", "automation");
        RESOURCE_TYPES.put("members.max_members", "member");
        RESOURCE_TYPES.put("homes.max_homes", "home");
    }

    /**
     * Homes BEFORE the resources that live inside homes: locking an excess home
     * freezes everything in it and stops it counting, which can release
     * headroom for the keys swept after it.
     */
    private static final List<String> SWEEP_ORDER = List.of(
            "homes.max_homes", "devices.total", "scenes.max_scenes",
            "automations.max_rules", "members.max_members");

    private final JdbcTemplate jdbc;
    private final EntitlementService entitlements;
    private final TenantContextInterceptor tenantContext;
    private final Environment env;

    public QuotaSweepService(JdbcTemplate jdbc, EntitlementService entitlements,
                             TenantContextInterceptor tenantContext, Environment env) {
        this.jdbc = jdbc;
        this.entitlements = entitlements;
        this.tenantContext = tenantContext;
        this.env = env;
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Public records
    // ───────────────────────────────────────────────────────────────────────────

    /** One concrete resource as the quota panel / keeper picker sees it. */
    public record QuotaResource(UUID id, String name, boolean locked, boolean keeper) {}

    /** Per-key conformance status. */
    public record KeyStatus(String key, String resourceType, Integer limit, int total,
                            int active, int locked, String state, Instant overSince,
                            Instant graceUntil, int overBy, List<QuotaResource> resources) {}

    /** The snapshot returned by {@code GET /api/v3/me/quota} and its admin twin. */
    public record QuotaSnapshot(String mode, int graceDays, boolean overLimit,
                                List<KeyStatus> keys) {}

    /** What one sweep pass did to one key. */
    public record SweepOutcome(String key, String state, int lockedNow, int released) {}

    // ───────────────────────────────────────────────────────────────────────────
    // Status (pure read — the panel, the banner, the keeper picker)
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Live conformance status. Computed from the current effective entitlements
     * and the current resource lists, so it is correct the instant a gift
     * expires or a device is deleted — even between sweeps. The persisted
     * {@code quota_states} row only contributes the authoritative
     * {@code over_since}/{@code grace_until} clock.
     */
    @Transactional(readOnly = true)
    public QuotaSnapshot status(UUID customerUserId) {
        tenantGucs(customerUserId);
        Instant now = Instant.now();
        EvaluationResult result = entitlements.evaluate(customerUserId);

        boolean anyOver = false;
        List<KeyStatus> keys = new ArrayList<>();
        for (String key : SWEEP_ORDER) {
            KeyStatus ks = keyStatus(customerUserId, key, result, now);
            anyOver |= ks.overBy() > 0;
            keys.add(ks);
        }
        return new QuotaSnapshot(mode(), graceDays(), anyOver, keys);
    }

    private KeyStatus keyStatus(UUID customerUserId, String key,
                                EvaluationResult result, Instant now) {
        String type = RESOURCE_TYPES.get(key);
        List<ResourceRow> rows = listRows(customerUserId, key);
        int total = rows.size();
        int locked = (int) rows.stream().filter(ResourceRow::locked).count();
        int active = total - locked;

        Integer limit = null;
        int overBy = 0;
        EntitlementValue v = result.effective().get(key);
        if (v instanceof EntitlementValue.Num num && !num.isUnlimited()) {
            limit = num.value();
            // Measured against the FULL count, not the unlocked one: a customer
            // whose excess is already paused is still over their plan, and the
            // panel has to say so or the banner disappears the moment the sweep
            // does its job.
            overBy = Math.max(0, total - limit);
        }

        StateRow state = loadState(customerUserId, key);
        String stateName;
        Instant overSince = null;
        Instant graceUntil = null;
        if (limit == null || total <= limit) {
            stateName = "WITHIN";
        } else if (state != null) {
            stateName = state.state();           // GRACE or ENFORCED
            overSince = state.overSince();
            graceUntil = state.graceUntil();
        } else {
            // Over-quota but the sweep has not stamped the clock yet. Report the
            // window the next sweep will stamp, so the banner has a date to show.
            stateName = "GRACE";
            overSince = now;
            graceUntil = now.plusSeconds(graceDays() * 24L * 3600L);
        }
        List<QuotaResource> resources = rows.stream()
                .map(r -> new QuotaResource(r.id(), r.name(), r.locked(), r.keeper()))
                .toList();
        return new KeyStatus(key, type, limit, total, active, locked,
                stateName, overSince, graceUntil, overBy, resources);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // The sweep
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Reconcile one customer. Runs per-customer inside its own transaction
     * (nightly job, admin trigger). Homes first, then their contents. Takes the
     * same per-customer advisory lock as the creation guards, so a claim racing
     * the sweep cannot make the counts drift.
     */
    @Transactional
    public List<SweepOutcome> sweepCustomer(UUID customerUserId, String lockReason) {
        String mode = mode();
        if ("off".equals(mode)) {
            return List.of();
        }
        tenantGucs(customerUserId);
        takeSweepLock(customerUserId);
        Instant now = Instant.now();
        EvaluationResult result = entitlements.evaluate(customerUserId);

        List<SweepOutcome> outcomes = new ArrayList<>();
        for (String key : SWEEP_ORDER) {
            outcomes.add(sweepKey(customerUserId, key, result, now, mode, lockReason));
        }
        return outcomes;
    }

    private SweepOutcome sweepKey(UUID customerUserId, String key, EvaluationResult result,
                                  Instant now, String mode, String lockReason) {
        List<ResourceRow> rows = listRows(customerUserId, key);
        int total = rows.size();
        int locked = (int) rows.stream().filter(ResourceRow::locked).count();

        EntitlementValue v = result.effective().get(key);
        Integer limit = v instanceof EntitlementValue.Num num && !num.isUnlimited()
                ? num.value() : null;

        // No cap on this key (unlimited or absent): conformance is not a concept
        // here. Release anything an earlier, stricter configuration locked.
        if (limit == null) {
            int released = releaseKey(customerUserId, key, rows);
            if (released > 0) {
                log.info("QUOTA-SWEEP customer={} key={} unlimited — released {} lock(s)",
                        customerUserId, key, released);
            }
            return new SweepOutcome(key, "WITHIN", 0, released);
        }

        // An explicit "keep these" choice is an EXACT whitelist while the
        // customer is OVER the plan limit: everything they did not select stays
        // paused, even inside the allowance. Selecting 7 of 28 devices on a
        // 15-device plan therefore leaves 7 active and 21 paused, not 15 active
        // with 9 sweep-chosen extras.
        //
        // Once the plan allows every resource (total <= limit) the keeper
        // whitelist no longer applies. A keeper set chosen earlier on a smaller
        // plan (e.g. 11 of 28 devices on Free) must not keep the other 17
        // paused after an upgrade to Premium — that was the "I am on Premium
        // but my devices are still paused" report. Within the allowance the
        // plan decides: zero locks.
        long explicitKeepers = rows.stream().filter(ResourceRow::keeper).count();
        int planTarget = Math.max(0, total - limit);
        int targetLocked = explicitKeepers > 0 && planTarget > 0
                ? Math.max(planTarget, total - (int) explicitKeepers)
                : planTarget;

        // A plan upgrade can leave us OVER quota but with TOO MANY locks: e.g.
        // 28 devices on a 5-device plan has 23 locks, and moving to a 15-device
        // plan should leave 13 — releasing 10. Releasing only when
        // `total <= limit` left those customers paying for headroom they could
        // not use. `locked` includes indirect locks from a paused parent home,
        // so release only rows that carry a direct lock for this key.
        if (locked > targetLocked) {
            if (targetLocked == 0) {
                int released = releaseKey(customerUserId, key, rows);
                if (released > 0) {
                    log.info("QUOTA-SWEEP customer={} key={} back within {} — released {} lock(s)",
                            customerUserId, key, limit, released);
                }
                return new SweepOutcome(key, "WITHIN", 0, released);
            }
            int surplus = locked - targetLocked;
            int released = releaseSomeLocks(customerUserId, key, rows, surplus);
            markEnforced(customerUserId, key);
            if (released > 0) {
                log.info("QUOTA-SWEEP customer={} key={} plan raised: released {} lock(s), "
                                + "{} of {} total still paused (limit {})",
                        customerUserId, key, released, targetLocked, total, limit);
            }
            return new SweepOutcome(key, "ENFORCED", 0, released);
        }
        // Over quota. Start (or keep) the grace clock.
        StateRow state = loadState(customerUserId, key);
        if (state == null) {
            insertState(customerUserId, key, now, now.plusSeconds(graceDays() * 24L * 3600L));
            state = loadState(customerUserId, key);
            if (state == null) {
                throw new IllegalStateException(
                        "quota_states row vanished mid-sweep for " + customerUserId);
            }
            log.info("QUOTA-SWEEP customer={} key={} over quota ({}/{}), grace until {}",
                    customerUserId, key, total, limit, state.graceUntil());
        }
        if (now.isBefore(state.graceUntil())) {
            return new SweepOutcome(key, "GRACE", 0, 0);
        }

        // Grace elapsed. Conformance means EXACTLY (total - limit) resources are
        // paused, so the target is computed from the FULL count — never from the
        // active one. Using `active` here was the lock/release flap: locking a
        // resource drops it out of `active`, which made `active <= limit` true on
        // the very next pass, and the sweep released every lock it had just
        // written. The customer saw the excess re-enabled within a minute.
        int need = targetLocked - locked;    // how many MORE to pause
        if ("shadow".equals(mode)) {
            log.warn("QUOTA-SWEEP-SHADOW customer={} key={} would lock {} resource(s) "
                            + "({}/{} total/limit, {} already locked) — allowing",
                    customerUserId, key, Math.max(need, 0), total, limit, locked);
            return new SweepOutcome(key, "GRACE", 0, 0);
        }
        if (need <= 0) {
            // Already conformant (locks may come from a paused parent home).
            markEnforced(customerUserId, key);
            return new SweepOutcome(key, "ENFORCED", 0, 0);
        }

        // Lock order: non-keepers first, newest first — the customer's explicit
        // choice survives, and among indistinguishable resources the oldest
        // (the ones with history attached) are kept.
        List<UUID> victims = rows.stream()
                .filter(r -> !r.locked())
                .sorted(Comparator.comparing(ResourceRow::keeper)
                        .thenComparing(ResourceRow::created, Comparator.reverseOrder()))
                .limit(need)
                .map(ResourceRow::id)
                .toList();
        insertLocks(customerUserId, key, RESOURCE_TYPES.get(key), victims, lockReason);
        markEnforced(customerUserId, key);
        log.info("QUOTA-SWEEP customer={} key={} ENFORCED: locked {} more, {} of {} total paused (limit {})",
                customerUserId, key, victims.size(), locked + victims.size(), total, limit);
        return new SweepOutcome(key, "ENFORCED", victims.size(), 0);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Keepers (the customer's "keep these" choice)
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Replace the keeper set for one key. Validated against the live resource
     * list (no keepers for things that no longer exist, no more keepers than
     * the limit). When the key is already ENFORCED the locks are realigned
     * immediately — the customer sees the new choice take effect at once
     * instead of waiting for the nightly sweep.
     */
    @Transactional
    public KeyStatus setKeepers(UUID customerUserId, String key, List<UUID> keepIds) {
        if (!RESOURCE_TYPES.containsKey(key)) {
            throw bad("UNKNOWN_QUOTA_KEY",
                    "'" + key + "' is not a countable entitlement key", 422);
        }
        tenantGucs(customerUserId);
        takeSweepLock(customerUserId);
        Instant now = Instant.now();
        EvaluationResult result = entitlements.evaluate(customerUserId);
        KeyStatus ks = keyStatus(customerUserId, key, result, now);

        if (ks.limit() == null) {
            throw bad("KEY_NOT_CAPPED",
                    "Your plan has no cap on '" + key + "' — nothing to choose", 422);
        }
        if (keepIds == null) {
            keepIds = List.of();
        }
        Map<UUID, QuotaResource> byId = new LinkedHashMap<>();
        ks.resources().forEach(r -> byId.put(r.id(), r));
        for (UUID id : keepIds) {
            if (id == null || !byId.containsKey(id)) {
                throw bad("UNKNOWN_RESOURCE",
                        "Resource " + id + " is not one of yours", 422);
            }
        }
        if (keepIds.size() > ks.limit()) {
            throw bad("TOO_MANY_KEEPERS",
                    "Your plan allows " + ks.limit() + " — choose at most " + ks.limit(), 422);
        }
        // Deduplicate while preserving the caller's order.
        List<UUID> keepers = keepIds.stream().distinct().toList();

        jdbc.update("DELETE FROM quota_keepers WHERE customer_user_id = ? AND entitlement_key = ?",
                customerUserId, key);
        int position = 0;
        for (UUID id : keepers) {
            jdbc.update("""
                    INSERT INTO quota_keepers
                        (tenant_id, customer_user_id, entitlement_key, resource_id, position)
                    VALUES ((SELECT tenant_id FROM users WHERE id = ?), ?, ?, ?, ?)
                    """, customerUserId, customerUserId, key, id, position++);
        }

        // Realign now when this key is already enforced: drop the locks and let
        // the same lock algorithm re-choose with the new keeper preference.
        StateRow state = loadState(customerUserId, key);
        if (state != null && "ENFORCED".equals(state.state())) {
            jdbc.update("DELETE FROM quota_locks WHERE customer_user_id = ? AND entitlement_key = ?",
                    customerUserId, key);
            sweepKey(customerUserId, key, result, now, "enforce", "KEEPER_CHANGE");
        }
        return keyStatus(customerUserId, key, result, now);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Admin levers
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * Support lever: release every lock for one key. If the customer is still
     * over quota, the next sweep stamps a FRESH grace window — so this is
     * "give them another window", never "disable conformance".
     */
    @Transactional
    public KeyStatus adminRelease(UUID customerUserId, String key) {
        if (!RESOURCE_TYPES.containsKey(key)) {
            throw bad("UNKNOWN_QUOTA_KEY", "'" + key + "' is not a countable key", 422);
        }
        tenantGucs(customerUserId);
        takeSweepLock(customerUserId);
        jdbc.update("DELETE FROM quota_locks WHERE customer_user_id = ? AND entitlement_key = ?",
                customerUserId, key);
        jdbc.update("DELETE FROM quota_states WHERE customer_user_id = ? AND entitlement_key = ?",
                customerUserId, key);
        return keyStatus(customerUserId, key, entitlements.evaluate(customerUserId), Instant.now());
    }

    /**
     * Release (or re-apply) the pause the moment a plan changes.
     *
     * <p>Without this an upgrade only takes effect at the 03:30 UTC sweep: the
     * customer pays, the entitlement engine immediately allows more devices, but
     * every lock stays in place until the next night — so the app keeps showing
     * "Paused" for hours after a successful payment. That reads as "I paid and
     * nothing happened".
     *
     * <p>Best-effort by design: a conformance failure must never roll back a
     * payment or an activation. The nightly sweep is still the backstop.
     */
    public void reconcileAfterPlanChange(UUID customerUserId) {
        if (customerUserId == null) {
            return;
        }
        try {
            List<SweepOutcome> outcomes = sweepCustomer(customerUserId, "PLAN_CHANGE");
            long released = outcomes.stream().mapToLong(SweepOutcome::released).sum();
            long locked = outcomes.stream().mapToLong(SweepOutcome::lockedNow).sum();
            if (released > 0 || locked > 0) {
                log.info("QUOTA-SWEEP after plan change: customer={} released {} lock(s), locked {}",
                        customerUserId, released, locked);
            }
        } catch (Exception e) {
            log.warn("QUOTA-SWEEP after plan change failed for {} (payment unaffected): {}",
                    customerUserId, e.getMessage());
        }
    }

    /** Every home owner — the customer set the nightly sweep walks. */
    @Transactional(readOnly = true)
    public List<UUID> homeOwnerIds() {
        jdbc.execute("SELECT set_config('app.is_platform_admin', 'on', true)");
        return jdbc.queryForList("""
                SELECT DISTINCT h.owner_user_id FROM homes h
                 WHERE h.deleted_at IS NULL AND h.owner_user_id IS NOT NULL
                 """, UUID.class);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Resource lists (one query per type; live rows only, lock+keeper flags)
    // ───────────────────────────────────────────────────────────────────────────

    /** Package-private for the sweep tests: rows are stubbed directly. */
    record ResourceRow(UUID id, String name, boolean lockedDirect, boolean homeLocked,
                       boolean keeper, Instant created) {
        boolean locked() {
            return lockedDirect || homeLocked;
        }
    }

    private List<ResourceRow> listRows(UUID customerUserId, String key) {
        String type = RESOURCE_TYPES.get(key);
        String idCol = ID_COLUMNS.get(key);
        String createdCol = CREATED_COLUMNS.get(key);

        String lockedDirect = """
                EXISTS (SELECT 1 FROM quota_locks ql
                         WHERE ql.resource_type = '%s' AND ql.resource_id = %s)"""
                .formatted(type, idCol);
        String homeLocked = """
                EXISTS (SELECT 1 FROM quota_locks ql
                         WHERE ql.resource_type = 'home' AND ql.resource_id = h.id)""";
        String keeper = """
                EXISTS (SELECT 1 FROM quota_keepers k
                         WHERE k.customer_user_id = ? AND k.entitlement_key = ?
                           AND k.resource_id = %s)""".formatted(idCol);

        String sql = switch (key) {
            case "devices.total" -> """
                    SELECT d.id, COALESCE(d.display_name, d.device_name) AS name,
                           %s AS locked_direct, %s AS home_locked, %s AS keeper, d.created_at AS created
                      FROM node_devices d
                      JOIN nodes n ON n.id = d.node_id
                      JOIN homes h ON h.id = n.home_id
                     WHERE h.owner_user_id = ? AND h.deleted_at IS NULL AND n.deleted_at IS NULL
                     ORDER BY d.created_at ASC
                    """.formatted(lockedDirect, homeLocked, keeper);
            case "scenes.max_scenes" -> """
                    SELECT s.id, s.name,
                           %s AS locked_direct, %s AS home_locked, %s AS keeper, s.created_at AS created
                      FROM scenes s
                      JOIN homes h ON h.id = s.home_id
                     WHERE h.owner_user_id = ? AND h.deleted_at IS NULL AND s.deleted_at IS NULL
                     ORDER BY s.created_at ASC
                    """.formatted(lockedDirect, homeLocked, keeper);
            case "automations.max_rules" -> """
                    SELECT a.id, a.name,
                           %s AS locked_direct, %s AS home_locked, %s AS keeper, a.created_at AS created
                      FROM automations a
                      JOIN homes h ON h.id = a.home_id
                     WHERE h.owner_user_id = ? AND h.deleted_at IS NULL AND a.deleted_at IS NULL
                     ORDER BY a.created_at ASC
                    """.formatted(lockedDirect, homeLocked, keeper);
            case "members.max_members" -> """
                    SELECT m.id, COALESCE(u.full_name, u.email) AS name,
                           %s AS locked_direct, %s AS home_locked, %s AS keeper, m.granted_at AS created
                      FROM home_members m
                      JOIN homes h ON h.id = m.home_id
                      JOIN users u ON u.id = m.user_id
                     WHERE h.owner_user_id = ? AND h.deleted_at IS NULL
                       AND m.revoked_at IS NULL AND m.role <> 'OWNER'
                     ORDER BY m.granted_at ASC
                    """.formatted(lockedDirect, homeLocked, keeper);
            case "homes.max_homes" -> """
                    SELECT h.id, h.name,
                           %s AS locked_direct, false AS home_locked, %s AS keeper, h.created_at AS created
                      FROM homes h
                     WHERE h.owner_user_id = ? AND h.deleted_at IS NULL
                     ORDER BY h.created_at ASC
                    """.formatted(lockedDirect, keeper);
            default -> throw new IllegalArgumentException("Not a countable key: " + key);
        };

        // Parameter order: keeper subquery (customer, key) then the trailing
        // owner parameter. The lock subqueries need no parameter — quota_locks
        // is RLS-scoped to the tenant, and these queries run inside that scope.
        return jdbc.query(sql, (rs, i) -> new ResourceRow(
                rs.getObject("id", UUID.class),
                rs.getString("name"),
                rs.getBoolean("locked_direct"),
                rs.getBoolean("home_locked"),
                rs.getBoolean("keeper"),
                rs.getObject("created", OffsetDateTime.class).toInstant()),
                customerUserId, key, customerUserId);
    }

    private static final Map<String, String> ID_COLUMNS = Map.of(
            "devices.total", "d.id",
            "scenes.max_scenes", "s.id",
            "automations.max_rules", "a.id",
            "members.max_members", "m.id",
            "homes.max_homes", "h.id");

    private static final Map<String, String> CREATED_COLUMNS = Map.of(
            "devices.total", "d.created_at",
            "scenes.max_scenes", "s.created_at",
            "automations.max_rules", "a.created_at",
            "members.max_members", "m.granted_at",
            "homes.max_homes", "h.created_at");

    // ───────────────────────────────────────────────────────────────────────────
    // quota_states plumbing
    // ───────────────────────────────────────────────────────────────────────────

    /** Package-private for the sweep tests. */
    record StateRow(Instant overSince, Instant graceUntil, String state) {}

    private StateRow loadState(UUID customerUserId, String key) {
        List<StateRow> rows = jdbc.query("""
                SELECT over_since, grace_until, state FROM quota_states
                 WHERE customer_user_id = ? AND entitlement_key = ?
                """, (rs, i) -> new StateRow(
                rs.getObject("over_since", OffsetDateTime.class).toInstant(),
                rs.getObject("grace_until", OffsetDateTime.class).toInstant(),
                rs.getString("state")),
                customerUserId, key);
        return rows.isEmpty() ? null : rows.get(0);
    }

    private void insertState(UUID customerUserId, String key,
                             Instant overSince, Instant graceUntil) {
        jdbc.update("""
                INSERT INTO quota_states
                    (tenant_id, customer_user_id, entitlement_key, over_since, grace_until, state)
                VALUES ((SELECT tenant_id FROM users WHERE id = ?), ?, ?, ?, ?, 'GRACE')
                ON CONFLICT (customer_user_id, entitlement_key) DO NOTHING
                """, customerUserId, customerUserId, key,
                OffsetDateTime.ofInstant(overSince, ZoneOffset.UTC),
                OffsetDateTime.ofInstant(graceUntil, ZoneOffset.UTC));
    }

    private void markEnforced(UUID customerUserId, String key) {
        jdbc.update("""
                UPDATE quota_states SET state = 'ENFORCED', updated_at = now()
                 WHERE customer_user_id = ? AND entitlement_key = ?
                """, customerUserId, key);
    }

    /**
     * Auto-release: delete the locks and the state row for a key that is back
     * within its limit, plus keeper rows for resources that no longer exist.
     * Returns the number of locks released.
     */
    private int releaseKey(UUID customerUserId, String key, List<ResourceRow> liveRows) {
        int released = jdbc.update(
                "DELETE FROM quota_locks WHERE customer_user_id = ? AND entitlement_key = ?",
                customerUserId, key);
        jdbc.update("DELETE FROM quota_states WHERE customer_user_id = ? AND entitlement_key = ?",
                customerUserId, key);
        if (!liveRows.isEmpty()) {
            String placeholders = String.join(",", liveRows.stream().map(r -> "?").toList());
            Object[] params = new Object[2 + liveRows.size()];
            params[0] = customerUserId;
            params[1] = key;
            for (int i = 0; i < liveRows.size(); i++) {
                params[2 + i] = liveRows.get(i).id();
            }
            jdbc.update("DELETE FROM quota_keepers WHERE customer_user_id = ? AND entitlement_key = ? "
                    + "AND resource_id NOT IN (" + placeholders + ")", params);
        }
        return released;
    }

    /**
     * Release up to {@code count} DIRECT locks for this key; never touches locks
     * inherited from a paused parent home. Releases the oldest locked rows first
     * so they stay at the tail of the original newest-first lock order.
     */
    private int releaseSomeLocks(UUID customerUserId, String key,
                                 List<ResourceRow> rows, int count) {
        List<UUID> ids = rows.stream()
                .filter(ResourceRow::lockedDirect)
                // Prefer a keeper that is still locked: under the exact-choice
                // rule a selected resource must not stay paused just because it
                // happens to be older than a non-keeper.
                .sorted(Comparator.comparing(ResourceRow::keeper).reversed()
                        .thenComparing(ResourceRow::created))
                .limit(Math.max(count, 0))
                .map(ResourceRow::id)
                .toList();
        if (ids.isEmpty()) {
            return 0;
        }
        String placeholders = String.join(",", ids.stream().map(r -> "?").toList());
        Object[] params = new Object[2 + ids.size()];
        params[0] = customerUserId;
        params[1] = key;
        for (int i = 0; i < ids.size(); i++) {
            params[2 + i] = ids.get(i);
        }
        return jdbc.update("DELETE FROM quota_locks WHERE customer_user_id = ? "
                + "AND entitlement_key = ? AND resource_id IN (" + placeholders + ")", params);
    }

    private void insertLocks(UUID customerUserId, String key, String resourceType,
                             List<UUID> resourceIds, String reason) {
        for (UUID id : resourceIds) {
            jdbc.update("""
                    INSERT INTO quota_locks
                        (tenant_id, customer_user_id, entitlement_key, resource_type,
                         resource_id, locked_reason)
                    VALUES ((SELECT tenant_id FROM users WHERE id = ?), ?, ?, ?, ?, ?)
                    ON CONFLICT (customer_user_id, resource_type, resource_id) DO NOTHING
                    """, customerUserId, customerUserId, key, resourceType, id, reason);
        }
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Config + helpers
    // ───────────────────────────────────────────────────────────────────────────

    /** off | shadow | enforce — the D-07 rollout lever, applied to the sweep. */
    String mode() {
        String raw = env.getProperty("ent.check.sweep.mode", "off");
        String normalized = raw == null ? "off" : raw.trim().toLowerCase();
        return switch (normalized) {
            case "off", "shadow", "enforce" -> normalized;
            default -> throw new IllegalStateException(
                    "ent.check.sweep.mode has unknown value '" + raw
                            + "' (expected off | shadow | enforce) — refusing to fail open");
        };
    }

    int graceDays() {
        String raw = env.getProperty("ent.quota.grace-days", "14");
        try {
            int days = Integer.parseInt(raw.trim());
            if (days < 0) {
                throw new NumberFormatException("negative");
            }
            return days;
        } catch (NumberFormatException e) {
            throw new IllegalStateException(
                    "ent.quota.grace-days must be a non-negative integer, got '" + raw + "'");
        }
    }

    /**
     * Serialise writers on the same customer (nightly sweep vs admin trigger vs
     * a keeper change): the same transaction-scoped advisory-lock pattern the
     * creation guards use (D-03).
     */
    private void takeSweepLock(UUID customerUserId) {
        jdbc.query("SELECT pg_advisory_xact_lock(hashtext(?))",
                rs -> { }, "quota-sweep:" + customerUserId);
    }

    /**
     * Resolve the customer's tenant and set the RLS GUCs. quota_locks / states /
     * keepers are row-secured like every other customer table; without this the
     * sweep would read zero rows and believe everything is within limits.
     */
    private void tenantGucs(UUID customerUserId) {
        UUID tenantId = jdbc.queryForObject(
                "SELECT tenant_id FROM users WHERE id = ?", UUID.class, customerUserId);
        if (tenantId == null) {
            throw new IllegalArgumentException("No tenant for user " + customerUserId);
        }
        tenantContext.setRlsGucs(tenantId, false);
    }

    private SheException bad(String code, String message, int status) {
        return new SheException(code, message, status);
    }
}
