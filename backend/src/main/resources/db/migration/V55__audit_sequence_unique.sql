-- =============================================================================
-- V55 — audit chain: unique (tenant_id, sequence_number)
--
-- V3.4 review M2. The hash chain's integrity rests on sequence numbers being
-- gapless per tenant; two concurrent writers could both read the same
-- MAX(sequence_number) and insert duplicate rows, forking the chain and
-- triggering false SECURITY_ALERTs from the nightly verifier. AuditService now
-- takes a per-tenant advisory lock; this constraint makes the invariant
-- enforceable by the database as well.
-- =============================================================================

ALTER TABLE audit_log
    ADD CONSTRAINT uq_audit_log_tenant_sequence UNIQUE (tenant_id, sequence_number);
