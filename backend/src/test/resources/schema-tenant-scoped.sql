-- Schema for TenantScopedRepositoryTest (QUA-02 tranche 2).
-- Hand-written instead of Hibernate's create-drop: several entities in this
-- project map jsonb/inet columns, which H2 cannot create. Only the three
-- tables under test are created here, matching the real migrations' column
-- names (V4 homes, V5 home_members, V18 audit_log).
DROP TABLE IF EXISTS home_members;
DROP TABLE IF EXISTS audit_log;
DROP TABLE IF EXISTS homes;

CREATE TABLE homes (
    id            UUID PRIMARY KEY,
    tenant_id     UUID NOT NULL,
    owner_user_id UUID NOT NULL,
    name          VARCHAR(100) NOT NULL,
    address       VARCHAR(255),
    latitude      DOUBLE PRECISION,
    longitude     DOUBLE PRECISION,
    created_at    TIMESTAMP WITH TIME ZONE NOT NULL,
    updated_at    TIMESTAMP WITH TIME ZONE,
    deleted_at    TIMESTAMP WITH TIME ZONE
);

CREATE TABLE home_members (
    id                UUID PRIMARY KEY,
    tenant_id         UUID NOT NULL,
    home_id           UUID NOT NULL,
    user_id           UUID NOT NULL,
    role              VARCHAR(20) NOT NULL,
    granted_by_user_id UUID,
    granted_at        TIMESTAMP WITH TIME ZONE NOT NULL,
    revoked_at        TIMESTAMP WITH TIME ZONE
);

CREATE TABLE audit_log (
    id             UUID PRIMARY KEY,
    tenant_id      UUID,
    actor_user_id  UUID,
    actor_type     VARCHAR(20) NOT NULL,
    action         VARCHAR(50) NOT NULL,
    target_type    VARCHAR(20),
    target_id      UUID,
    details        CLOB,
    ip_address     VARCHAR(45),
    user_agent     VARCHAR(255),
    request_id     VARCHAR(64),
    sequence_number BIGINT,
    prev_hash      VARCHAR(64),
    hash           VARCHAR(64),
    created_at     TIMESTAMP WITH TIME ZONE NOT NULL
);
