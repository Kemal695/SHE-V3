-- =============================================================================
-- SHE V3 — Flyway migration V44: device_local_store (cloud mirror of the
-- board's offline stores: schedules / scenes / rules)
-- =============================================================================
-- R4 + R5 of the local-first platform. The board executes these stores with
-- NO internet (firmware local_scenes.c / local_rules.c / schedule_store.c,
-- managed over LAN via local_ext.c). The backend mirrors whatever the device
-- reports so the app can show and reconcile them once connectivity returns.
--
-- One row per (node, kind). The device is the source of truth; this table is
-- a cache of its reports (see DeviceLocalStore.java for the policy).
-- =============================================================================

CREATE TABLE device_local_store (
    id          UUID          PRIMARY KEY DEFAULT uuid_generate_v4(),
    tenant_id   UUID          NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    node_id     UUID          NOT NULL REFERENCES nodes(id) ON DELETE CASCADE,
    kind        VARCHAR(20)   NOT NULL CHECK (kind IN ('schedules', 'scenes', 'rules')),
    payload     JSONB         NOT NULL,
    reported_at TIMESTAMPTZ   NOT NULL DEFAULT now(),
    created_at  TIMESTAMPTZ   NOT NULL DEFAULT now(),
    updated_at  TIMESTAMPTZ   NOT NULL DEFAULT now(),

    CONSTRAINT uq_device_local_store_node_kind UNIQUE (node_id, kind)
);

COMMENT ON TABLE device_local_store IS
    'Cloud mirror of each board''s device-local schedules/scenes/rules (offline-executable automation). Device is authoritative; rows update from MQTT device reports.';

CREATE TRIGGER trg_device_local_store_set_updated_at
    BEFORE UPDATE ON device_local_store
    FOR EACH ROW EXECUTE FUNCTION she_set_updated_at();

ALTER TABLE device_local_store ENABLE ROW LEVEL SECURITY;
ALTER TABLE device_local_store FORCE ROW LEVEL SECURITY;

CREATE POLICY tenant_isolation ON device_local_store
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

CREATE INDEX idx_device_local_store_tenant_node ON device_local_store (tenant_id, node_id);

GRANT SELECT, INSERT, UPDATE, DELETE ON device_local_store TO she_app;
