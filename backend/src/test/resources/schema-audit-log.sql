-- Schema for AuditLogRepositoryIT (QUA-02 tranche 2) on real Postgres.
-- The test profile disables Flyway (V18 needs the TimescaleDB extension, which
-- the plain postgres:16-alpine Testcontainer does not carry), so the columns
-- under test are created here, matching V18__audit_log.sql. IF NOT EXISTS keeps
-- the per-test @Sql run idempotent.
CREATE TABLE IF NOT EXISTS audit_log (
    id              UUID PRIMARY KEY,
    tenant_id       UUID,
    actor_user_id   UUID,
    actor_type      VARCHAR(20)   NOT NULL,
    action          VARCHAR(50)   NOT NULL,
    target_type     VARCHAR(20),
    target_id       UUID,
    details         JSONB,
    ip_address      INET,
    user_agent      TEXT,
    request_id      UUID,
    sequence_number BIGINT,
    prev_hash       BYTEA,
    hash            BYTEA,
    created_at      TIMESTAMPTZ   NOT NULL DEFAULT now()
);
