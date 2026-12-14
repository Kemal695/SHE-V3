package et.she.v3.entitlement;

import com.fasterxml.jackson.databind.ObjectMapper;
import et.she.v3.errors.SheException;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.time.Instant;
import java.time.OffsetDateTime;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

/**
 * Admin side of manual overrides (PR 2.1 in the implementation guide).
 *
 * <p>The rules encoded here are the ones the design review says an implementer is
 * most likely to get wrong:
 *
 * <ul>
 *   <li><b>D-01 — no stacking.</b> Creating an override for a key that already has
 *       an ACTIVE one supersedes the old row (status → SUPERSEDED, linked by
 *       {@code superseded_by}) in the same transaction. The database's partial
 *       unique index is the backstop, not the primary mechanism.</li>
 *   <li><b>D-17 — catalog only.</b> An unknown key is rejected, never stored.</li>
 *   <li><b>D-16 — type safety.</b> INCREASE/DECREASE/SET_UNLIMITED are numeric
 *       only; ENABLE/DISABLE are boolean only; REPLACE must match the key type.</li>
 *   <li><b>D-22 — approvals.</b> SET_UNLIMITED, priority ≥ 500 and every
 *       TENANT-scope override need a second approver.</li>
 * </ul>
 */
@Service
public class EntitlementOverrideService {

    /** Ops that cannot be performed by a single person (D-22 thresholds [CONFIRM]). */
    private static final int HIGH_PRIORITY = 500;

    private final JdbcTemplate jdbc;
    private final ObjectMapper json;
    private final et.she.v3.audit.AuditService audit;
    private final EntitlementService entitlements;

    public EntitlementOverrideService(JdbcTemplate jdbc, ObjectMapper json,
                                      et.she.v3.audit.AuditService audit,
                                      EntitlementService entitlements) {
        this.jdbc = jdbc;
        this.json = json;
        this.audit = audit;
        this.entitlements = entitlements;
    }

    // ───────────────────────────────────────────────────────────────────────────

    public record CreateRequest(String scopeType,
                                UUID scopeId,
                                String entitlementKey,
                                String operation,
                                Object value,
                                Integer priority,
                                Instant startsAt,
                                Instant expiresAt,
                                String reason,
                                Boolean supersede,
                                UUID approvedBy) {}

    public record OverrideView(UUID id, String scopeType, UUID scopeId, String entitlementKey,
                               String operation, Object value, int priority,
                               Instant startsAt, Instant expiresAt, String status,
                               String reason, UUID createdBy, UUID approvedBy,
                               UUID supersededBy, Instant createdAt) {}

    // ───────────────────────────────────────────────────────────────────────────
    // Create
    // ───────────────────────────────────────────────────────────────────────────

    @Transactional
    public OverrideView create(UUID tenantId, UUID actorUserId, CreateRequest req) {
        // ── validation ────────────────────────────────────────────────────────
        EntitlementOverride.ScopeType scopeType = parseScope(req.scopeType());
        UUID scopeId = req.scopeId();
        if (scopeId == null) {
            throw new SheException("VALIDATION_FAILED", "scopeId is required", 422);
        }
        String reason = req.reason() == null ? "" : req.reason().trim();
        if (reason.isEmpty()) {
            throw new SheException("VALIDATION_FAILED", "reason is required", 422);
        }

        EntitlementCatalog.Key catalogKey = requireKey(req.entitlementKey());   // D-17
        OverrideOperation op = parseOperation(req.operation());
        EntitlementValue value = validateValue(catalogKey, op, req.value());    // D-16

        Instant startsAt = req.startsAt() == null ? Instant.now() : req.startsAt();
        Instant expiresAt = req.expiresAt();
        if (op == OverrideOperation.TEMPORARY_GRANT && expiresAt == null) {
            throw new SheException("VALIDATION_FAILED",
                    "TEMPORARY_GRANT requires expiresAt", 422);
        }
        if (expiresAt != null && !expiresAt.isAfter(startsAt)) {
            throw new SheException("VALIDATION_FAILED", "expiresAt must be after startsAt", 422);
        }

        int priority = req.priority() == null ? 100 : req.priority();

        // V3.4 review H7 — the override row belongs to the SUBJECT's tenant, not
        // the actor's. Platform admins live in the default tenant; stamping their
        // tenant on a row that scopes a customer in another tenant violates the
        // RLS WITH CHECK the moment evaluate() has re-scoped the connection to
        // the subject (the platform-admin window is still open here, so the
        // lookup itself is allowed).
        UUID rowTenantId = subjectTenantId(scopeType, scopeId);

        // D-22: a second pair of eyes for the operations that can grant the most.
        boolean needsApproval = op == OverrideOperation.SET_UNLIMITED
                || priority >= HIGH_PRIORITY
                || scopeType == EntitlementOverride.ScopeType.TENANT;
        if (needsApproval && req.approvedBy() == null) {
            throw new SheException("APPROVAL_REQUIRED",
                    "This override needs a second approver (approvedBy)", 403);
        }
        if (req.approvedBy() != null && req.approvedBy().equals(actorUserId)) {
            throw new SheException("APPROVAL_REQUIRED",
                    "The approver must be a different person from the creator", 403);
        }
        // V3.4 review M3 — dual control is only real if the approver exists and
        // is privileged. The value used to be a free-text UUID: any string passed
        // the check above, so the control could be satisfied with a fabricated id.
        if (req.approvedBy() != null) {
            requirePrivilegedApprover(req.approvedBy());
        }

        // Pre-change value, for the audit trail. Relative operations (INCREASE /
        // DECREASE) are only defensible if the computation is recorded: "before 5,
        // +10, after 15" can be re-checked later; "+10" alone cannot (PR 2.2).
        EntitlementValue effectiveRaw = effectiveRaw(scopeType, scopeId, catalogKey.name());
        Object effectiveBefore = scalar(effectiveRaw);

        // ── materialise relative operations (D-01 + D-16 interaction) ─────────
        // A relative override must NOT be stored as a delta. Superseding removes
        // the previous ACTIVE row, so a stored "+5" would silently re-apply to the
        // plan baseline instead of to the value the old override had established:
        // observed live as 20 -> +5 -> 10. The delta is therefore resolved against
        // the current effective value at creation time and stored as an absolute
        // REPLACE. The audit keeps the original operation and the computation.
        OverrideOperation storedOp = op;
        EntitlementValue storedValue = value;

        if (op == OverrideOperation.INCREASE || op == OverrideOperation.DECREASE) {
            if (scopeType != EntitlementOverride.ScopeType.CUSTOMER || effectiveRaw == null) {
                throw new SheException("VALIDATION_FAILED",
                        op + " needs a CUSTOMER scope with a computable current value; "
                                + "use REPLACE for an absolute value", 422);
            }
            int before = ((EntitlementValue.Num) effectiveRaw).value();
            int delta = ((EntitlementValue.Num) value).value();

            if (before == EntitlementEngine.UNLIMITED) {
                if (op == OverrideOperation.DECREASE) {
                    // D-16: never silently subtract from unlimited.
                    throw new SheException("VALIDATION_FAILED",
                            "Cannot DECREASE an unlimited key", 422);
                }
                storedOp = OverrideOperation.SET_UNLIMITED;
                storedValue = null;
            } else {
                int after = op == OverrideOperation.INCREASE
                        ? before + delta
                        : Math.max(0, before - delta);
                storedOp = OverrideOperation.REPLACE;
                storedValue = EntitlementValue.num(after);
            }
        }

        // ── supersede (D-01) ──────────────────────────────────────────────────
        List<UUID> active = jdbc.queryForList("""
                SELECT id FROM entitlement_overrides
                 WHERE scope_type = ? AND scope_id = ? AND entitlement_key = ?
                   AND status = 'ACTIVE'
                """, UUID.class, scopeType.name(), scopeId, catalogKey.name());

        boolean supersede = req.supersede() == null || req.supersede();
        if (!active.isEmpty() && !supersede) {
            throw new SheException("CONFLICT_OVERRIDE_EXISTS",
                    "An active override already exists for this key; pass supersede=true", 409);
        }

        if (!active.isEmpty()) {
            // Clear ACTIVE first — the partial unique index would reject the insert
            // otherwise. Same transaction, so a failure rolls both steps back.
            jdbc.update("""
                    UPDATE entitlement_overrides
                       SET status = 'SUPERSEDED', updated_at = now()
                     WHERE id = ?
                    """, active.get(0));
        }

        UUID newId = UUID.randomUUID();
        jdbc.update("""
                INSERT INTO entitlement_overrides
                    (id, tenant_id, scope_type, scope_id, entitlement_key, operation, value,
                     priority, starts_at, expires_at, status, reason, approved_by, created_by)
                VALUES (?, ?, ?, ?, ?, ?, ?::jsonb, ?, ?, ?, 'ACTIVE', ?, ?, ?)
                """,
                newId, rowTenantId, scopeType.name(), scopeId, catalogKey.name(), storedOp.name(),
                toJson(storedValue), priority,
                OffsetDateTime.ofInstant(startsAt, java.time.ZoneOffset.UTC),
                expiresAt == null ? null : OffsetDateTime.ofInstant(expiresAt, java.time.ZoneOffset.UTC),
                reason, req.approvedBy(), actorUserId);

        if (!active.isEmpty()) {
            jdbc.update("UPDATE entitlement_overrides SET superseded_by = ? WHERE id = ?",
                    newId, active.get(0));
        }

        Object effectiveAfter = scalar(effectiveRaw(scopeType, scopeId, catalogKey.name()));

        // PR 2.2 — every mutation leaves a hash-chained audit entry. The record
        // itself is written by AuditService in its own transaction, so a failure
        // here is logged rather than rolling back a legitimate grant.
        Map<String, Object> details = new LinkedHashMap<>();
        details.put("scopeType", scopeType.name());
        details.put("scopeId", scopeId.toString());
        details.put("entitlementKey", catalogKey.name());
        details.put("requestedOperation", op.name());
        details.put("operation", storedOp.name());
        details.put("value", req.value());
        details.put("priority", priority);
        details.put("startsAt", startsAt.toString());
        details.put("expiresAt", expiresAt == null ? null : expiresAt.toString());
        details.put("reason", reason);
        details.put("approvedBy", req.approvedBy() == null ? null : req.approvedBy().toString());
        details.put("superseded", active.isEmpty() ? null : active.get(0).toString());
        details.put("effectiveBefore", effectiveBefore);
        details.put("effectiveAfter", effectiveAfter);
        if (op == OverrideOperation.INCREASE || op == OverrideOperation.DECREASE) {
            details.put("computation", Map.of(
                    "before", effectiveBefore == null ? "n/a" : effectiveBefore,
                    "delta", req.value(),
                    "after", effectiveAfter == null ? "n/a" : effectiveAfter));
        }

        audit.record(tenantId, "USER", actorUserId,
                "entitlement.override.create", "entitlement_override", newId,
                details, null, null, null);

        return get(newId);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Read
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * {@code @Transactional(readOnly = true)} is required, not decorative: the
     * table is row-level secured and the RLS aspect issues {@code SET LOCAL}
     * inside the transaction boundary. Called without one, this returns zero rows
     * and looks like "no overrides exist" — which is how this bug first showed up.
     */
    @Transactional(readOnly = true)
    public OverrideView get(UUID id) {
        List<OverrideView> rows = jdbc.query(BASE_SELECT + " WHERE id = ?", ROW_MAPPER, id);
        if (rows.isEmpty()) {
            throw new SheException("NOT_FOUND", "Override not found", 404);
        }
        return rows.get(0);
    }

    /** Filters are optional; omitting them lists everything the caller may see (RLS applies). */
    @Transactional(readOnly = true)
    public List<OverrideView> list(UUID scopeId, String status, String key) {
        StringBuilder sql = new StringBuilder(BASE_SELECT).append(" WHERE 1 = 1");
        List<Object> args = new java.util.ArrayList<>();
        if (scopeId != null) {
            sql.append(" AND scope_id = ?");
            args.add(scopeId);
        }
        if (status != null && !status.isBlank()) {
            sql.append(" AND status = ?");
            args.add(status.trim().toUpperCase());
        }
        if (key != null && !key.isBlank()) {
            sql.append(" AND entitlement_key = ?");
            args.add(key.trim());
        }
        sql.append(" ORDER BY created_at DESC LIMIT 500");
        return jdbc.query(sql.toString(), ROW_MAPPER, args.toArray());
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Cancel
    // ───────────────────────────────────────────────────────────────────────────

    /** Never a hard delete — the history is the audit trail (retention D-28). */
    @Transactional
    public OverrideView cancel(UUID id, UUID actorUserId) {
        OverrideView existing = get(id);
        if (!"ACTIVE".equals(existing.status())) {
            throw new SheException("CONFLICT_STATE",
                    "Only an ACTIVE override can be cancelled (current: " + existing.status() + ")", 409);
        }

        Object effectiveBefore = scalar(effectiveRaw(
                EntitlementOverride.ScopeType.valueOf(existing.scopeType()),
                existing.scopeId(), existing.entitlementKey()));

        jdbc.update("""
                UPDATE entitlement_overrides
                   SET status = 'CANCELED', updated_at = now()
                 WHERE id = ?
                """, id);

        Object effectiveAfter = scalar(effectiveRaw(
                EntitlementOverride.ScopeType.valueOf(existing.scopeType()),
                existing.scopeId(), existing.entitlementKey()));

        UUID tenantId = jdbc.queryForObject(
                "SELECT tenant_id FROM entitlement_overrides WHERE id = ?", UUID.class, id);

        Map<String, Object> details = new LinkedHashMap<>();
        details.put("scopeType", existing.scopeType());
        details.put("scopeId", String.valueOf(existing.scopeId()));
        details.put("entitlementKey", existing.entitlementKey());
        details.put("operation", existing.operation());
        details.put("value", existing.value());
        details.put("reason", existing.reason());
        details.put("effectiveBefore", effectiveBefore);
        details.put("effectiveAfter", effectiveAfter);

        audit.record(tenantId, "USER", actorUserId,
                "entitlement.override.cancel", "entitlement_override", id,
                details, null, null, null);

        return get(id);
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Audit helpers
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * The key's effective value for this scope, or {@code null} when it cannot be
     * computed (tenant scope has no single customer; or the engine is unavailable).
     * Auditing must never fail the mutation it is recording.
     */
    private EntitlementValue effectiveRaw(EntitlementOverride.ScopeType scopeType,
                                          UUID scopeId, String key) {
        if (scopeType != EntitlementOverride.ScopeType.CUSTOMER) {
            return null;
        }
        try {
            EvaluationResult r = entitlements.evaluate(scopeId);
            return r.effective().get(key);
        } catch (RuntimeException e) {
            return null;
        }
    }

    private static Object scalar(EntitlementValue v) {
        if (v == null) {
            return null;
        }
        return switch (v) {
            case EntitlementValue.Num n -> n.value();
            case EntitlementValue.Flag f -> f.value();
        };
    }

    // ───────────────────────────────────────────────────────────────────────────
    // Validation helpers
    // ───────────────────────────────────────────────────────────────────────────

    /**
     * V3.4 review H7 — the tenant the override ROW must carry. For a CUSTOMER
     * scope that is the customer's own tenant (looked up while the platform-admin
     * window is open, so a foreign customer is visible); for a TENANT scope it is
     * the scoped tenant itself.
     */
    private UUID subjectTenantId(EntitlementOverride.ScopeType scopeType, UUID scopeId) {
        if (scopeType == EntitlementOverride.ScopeType.TENANT) {
            return scopeId;
        }
        List<UUID> tenantIds = jdbc.queryForList(
                "SELECT tenant_id FROM users WHERE id = ?", UUID.class, scopeId);
        if (tenantIds.isEmpty() || tenantIds.get(0) == null) {
            throw new SheException("NOT_FOUND", "Customer not found", 404);
        }
        return tenantIds.get(0);
    }

    /**
     * V3.4 review M3 — the second approver must be a real, active administrator.
     * A fabricated or non-privileged UUID must not satisfy dual control.
     */
    private void requirePrivilegedApprover(UUID approvedBy) {
        List<String> roles = jdbc.queryForList(
                """
                SELECT platform_role FROM users
                 WHERE id = ? AND deleted_at IS NULL
                   AND platform_role IN ('SUPER_ADMIN', 'PLATFORM_ADMIN')
                """,
                String.class, approvedBy);
        if (roles.isEmpty()) {
            throw new SheException("APPROVAL_REQUIRED",
                    "approvedBy must be an active platform administrator (SUPER_ADMIN or PLATFORM_ADMIN)",
                    403);
        }
    }

    private EntitlementCatalog.Key requireKey(String key) {
        if (key == null || key.isBlank()) {
            throw new SheException("VALIDATION_FAILED", "entitlementKey is required", 422);
        }
        try {
            return EntitlementCatalog.require(key.trim());
        } catch (IllegalArgumentException e) {
            throw new SheException("UNKNOWN_ENTITLEMENT_KEY",
                    "Not in the entitlement catalog: " + key, 422);
        }
    }

    private EntitlementOverride.ScopeType parseScope(String raw) {
        if (raw == null) {
            throw new SheException("VALIDATION_FAILED", "scopeType is required", 422);
        }
        try {
            return EntitlementOverride.ScopeType.valueOf(raw.trim().toUpperCase());
        } catch (IllegalArgumentException e) {
            throw new SheException("VALIDATION_FAILED",
                    "scopeType must be CUSTOMER or TENANT", 422);
        }
    }

    private OverrideOperation parseOperation(String raw) {
        if (raw == null) {
            throw new SheException("VALIDATION_FAILED", "operation is required", 422);
        }
        try {
            return OverrideOperation.valueOf(raw.trim().toUpperCase());
        } catch (IllegalArgumentException e) {
            throw new SheException("VALIDATION_FAILED", "Unknown operation: " + raw, 400);
        }
    }

    /** Type-checks the operation against the catalog entry (D-16). */
    private EntitlementValue validateValue(EntitlementCatalog.Key key,
                                           OverrideOperation op,
                                           Object raw) {
        boolean numericKey = key.type() == EntitlementCatalog.Type.NUMBER;

        if (op.isNumericOnly() && !numericKey) {
            throw new SheException("TYPE_MISMATCH",
                    op + " is numeric-only but " + key.name() + " is a boolean key", 422);
        }
        if ((op == OverrideOperation.ENABLE || op == OverrideOperation.DISABLE) && numericKey) {
            throw new SheException("TYPE_MISMATCH",
                    op + " is boolean-only but " + key.name() + " is a numeric key", 422);
        }
        if (op == OverrideOperation.SET_UNLIMITED || op == OverrideOperation.ENABLE
                || op == OverrideOperation.DISABLE) {
            return null;                       // value not used by these operations
        }

        if (raw == null) {
            throw new SheException("VALIDATION_FAILED", op + " requires a value", 422);
        }
        if (raw instanceof Boolean b) {
            if (numericKey) {
                throw new SheException("TYPE_MISMATCH",
                        key.name() + " is numeric; a boolean value was supplied", 422);
            }
            return EntitlementValue.flag(b);
        }
        if (raw instanceof Number n) {
            if (!numericKey) {
                throw new SheException("TYPE_MISMATCH",
                        key.name() + " is boolean; a numeric value was supplied", 422);
            }
            return EntitlementValue.num(n.intValue());
        }
        throw new SheException("TYPE_MISMATCH",
                "value must be a number or a boolean", 422);
    }

    private String toJson(EntitlementValue v) {
        if (v == null) {
            return null;
        }
        try {
            return switch (v) {
                case EntitlementValue.Num n -> json.writeValueAsString(n.value());
                case EntitlementValue.Flag f -> json.writeValueAsString(f.value());
            };
        } catch (Exception e) {
            throw new IllegalStateException("Cannot serialize override value", e);
        }
    }

    // ───────────────────────────────────────────────────────────────────────────

    private static final String BASE_SELECT = """
            SELECT id, scope_type, scope_id, entitlement_key, operation, value::text AS value_text,
                   priority, starts_at, expires_at, status, reason, created_by, approved_by,
                   superseded_by, created_at
              FROM entitlement_overrides
            """;

    private static final org.springframework.jdbc.core.RowMapper<OverrideView> ROW_MAPPER =
            (rs, i) -> new OverrideView(
                    rs.getObject("id", UUID.class),
                    rs.getString("scope_type"),
                    rs.getObject("scope_id", UUID.class),
                    rs.getString("entitlement_key"),
                    rs.getString("operation"),
                    rawValue(rs.getString("value_text")),
                    rs.getInt("priority"),
                    toInstant(rs.getObject("starts_at", OffsetDateTime.class)),
                    toInstant(rs.getObject("expires_at", OffsetDateTime.class)),
                    rs.getString("status"),
                    rs.getString("reason"),
                    rs.getObject("created_by", UUID.class),
                    rs.getObject("approved_by", UUID.class),
                    rs.getObject("superseded_by", UUID.class),
                    toInstant(rs.getObject("created_at", OffsetDateTime.class)));

    /** JSON scalar → Java scalar, so the API returns 20 rather than {"value":20}. */
    private static Object rawValue(String jsonText) {
        if (jsonText == null || jsonText.isBlank() || "null".equals(jsonText)) {
            return null;
        }
        String t = jsonText.trim();
        if ("true".equals(t) || "false".equals(t)) {
            return Boolean.valueOf(t);
        }
        try {
            return Integer.valueOf(t);
        } catch (NumberFormatException e) {
            return t;
        }
    }

    private static Instant toInstant(OffsetDateTime odt) {
        return odt == null ? null : odt.toInstant();
    }

    /** Exposed for the controller's response shaping. */
    public static Map<String, Object> toMap(OverrideView v) {
        Map<String, Object> m = new LinkedHashMap<>();
        m.put("id", v.id());
        m.put("scopeType", v.scopeType());
        m.put("scopeId", v.scopeId());
        m.put("entitlementKey", v.entitlementKey());
        m.put("operation", v.operation());
        m.put("value", v.value());
        m.put("priority", v.priority());
        m.put("startsAt", v.startsAt());
        m.put("expiresAt", v.expiresAt());
        m.put("status", v.status());
        m.put("reason", v.reason());
        m.put("createdBy", v.createdBy());
        m.put("approvedBy", v.approvedBy());
        m.put("supersededBy", v.supersededBy());
        m.put("createdAt", v.createdAt());
        return m;
    }
}
