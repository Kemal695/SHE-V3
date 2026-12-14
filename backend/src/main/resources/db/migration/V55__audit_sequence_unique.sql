-- =============================================================================
-- V55 — audit chain: unique (tenant_id, sequence_number)
--
-- V3.4 review M2. The hash chain's integrity rests on sequence numbers being
-- gapless per tenant; two concurrent writers could both read the same
-- MAX(sequence_number) and insert duplicate rows, forking the chain and
-- triggering false SECURITY_ALERTs from the nightly verifier. AuditService now
-- takes a per-tenant advisory lock; this index makes the invariant
-- enforceable by the database as well.
--
-- audit_log is a TimescaleDB hypertable partitioned on created_at, and
-- TimescaleDB requires every unique index on a hypertable to include the
-- partitioning column. The index therefore carries created_at as well; the
-- advisory lock in AuditService is what serialises writers across chunks.
-- =============================================================================

CREATE UNIQUE INDEX IF NOT EXISTS uq_audit_log_tenant_sequence
    ON audit_log (tenant_id, sequence_number, created_at);
