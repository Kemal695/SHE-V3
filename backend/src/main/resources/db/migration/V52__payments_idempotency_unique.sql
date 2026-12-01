-- =============================================================================
-- V52 — unique idempotency key on payments (QUA-01 fix).
--
-- The readiness review found invoice idempotency was check-then-insert with a
-- RANDOM key: two instances sweeping the same tenant in the same month both
-- passed the "already invoiced?" check and both inserted, double-invoicing
-- every B2B tenant. BillingService now derives the key deterministically from
-- (tenant_id, month) so a collision is detectable, and this constraint makes
-- the second insert FAIL instead of silently duplicating.
--
-- Note: pre-existing duplicate rows (if any) must be cleaned by hand before
-- this migration runs; a partial unique index creation aborts loudly if
-- duplicates exist rather than skipping the guard.
-- =============================================================================

CREATE UNIQUE INDEX IF NOT EXISTS payments_idempotency_key_uidx
    ON payments (idempotency_key)
    WHERE idempotency_key IS NOT NULL;

COMMENT ON INDEX payments_idempotency_key_uidx IS
    'QUA-01: deterministic B2B invoice idempotency — one invoice per (tenant, month) pair';
