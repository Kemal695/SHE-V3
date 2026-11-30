-- =============================================================================
-- SHE V3 — Flyway migration V50: SUPER_ADMIN as an audit_log actor_type
-- =============================================================================
-- The CHECK from V18 predates the platform distinguishing SUPER_ADMIN in the
-- audit log: its allowed actor types are USER / TENANT_ADMIN / PLATFORM_ADMIN
-- / SYSTEM / DEVICE. Every SUPER_ADMIN-only action introduced since (platform
-- role changes, impersonation, audit memos) would either fail the INSERT or
-- have to masquerade as PLATFORM_ADMIN — writing a false actor into a
-- tamper-evident chain defeats the point of the chain.
--
-- Extend the CHECK so the chain records the true actor.
--
-- Note: the V18 constraint was declared inline, so Postgres gave it the
-- default name audit_log_actor_type_check; that is the name dropped here.
-- The boot test (ApplicationBootSmokeTest) migrates an empty database through
-- this file on every CI run, so a wrong name fails the build, not a deploy.
-- =============================================================================

ALTER TABLE audit_log DROP CONSTRAINT audit_log_actor_type_check;

ALTER TABLE audit_log
    ADD CONSTRAINT audit_log_actor_type_check
    CHECK (actor_type IN ('USER','TENANT_ADMIN','PLATFORM_ADMIN','SUPER_ADMIN','SYSTEM','DEVICE'));
