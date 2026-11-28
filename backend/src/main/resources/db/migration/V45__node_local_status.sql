-- =============================================================================
-- SHE V3 — Flyway migration V45: node_local_status (device self-assessment)
-- =============================================================================
-- P2-6 of the deep review: a "local status page" (cert age, backup age, disk).
-- The board publishes everything only IT knows about its own offline health
-- on the `local-status` MQTT direction (firmware kit P9): which clock source
-- is in charge, how stale the NVS restore turned out to be (the measured
-- power-off duration), NVS capacity, offline store counts, uptime.
--
-- One row per node, upserted by the ingestion handler (BACKEND-PATCHES B7).
-- The status API (NodeLocalStatusController) JOINS this with what only the
-- cloud knows — device cert age (device_certs) and mirror/backup ages
-- (device_local_store) — so every number on the console's Local Status tab
-- is a real measurement, never an inference.
--
-- The device is authoritative; reported_at is INGEST time because a coarse
-- device clock cannot be trusted for ordering (see time_keeper.h).
-- =============================================================================

CREATE TABLE node_local_status (
    id          UUID        PRIMARY KEY DEFAULT uuid_generate_v4(),
    tenant_id   UUID        NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    node_id     UUID        NOT NULL UNIQUE REFERENCES nodes(id) ON DELETE CASCADE,
    payload     JSONB       NOT NULL,
    reported_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    created_at  TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ NOT NULL DEFAULT now()
);

COMMENT ON TABLE node_local_status IS
    'Latest device self-assessment (clock source/drift, NVS capacity, store counts) from the local-status MQTT direction. One row per node; device is authoritative.';

CREATE TRIGGER trg_node_local_status_set_updated_at
    BEFORE UPDATE ON node_local_status
    FOR EACH ROW EXECUTE FUNCTION she_set_updated_at();

ALTER TABLE node_local_status ENABLE ROW LEVEL SECURITY;
ALTER TABLE node_local_status FORCE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON node_local_status
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

CREATE INDEX idx_node_local_status_tenant_node ON node_local_status (tenant_id, node_id);

GRANT SELECT, INSERT, UPDATE, DELETE ON node_local_status TO she_app;
