-- =============================================================================
-- SHE V3 — Flyway migration V28: backfill from devices + drop legacy
-- =============================================================================
-- V3-DATABASE-DESIGN §2 (V27+V28 canonical).
-- Coordinate with a maintenance window (V3-OPS-RUNBOOK §migration-runbook).
-- After V28, every API path that previously referenced `devices` reads from
-- nodes + node_devices + node_params.
--
-- QUA-10 guards (2026-12): the destructive steps now assert the backfill
-- copied everything before any DROP runs. On a partially-backfilled database
-- the migration aborts with a count, leaving `devices` intact for repair.
-- NOTE: this file was edited BEFORE the first staging deploy — no deployed
-- database has the old checksum. After staging exists, Flyway checksums
-- freeze this file forever (validate-on-migrate: true); row-count guards
-- must go in a NEW migration from then on.
-- =============================================================================

-- ─── Step 1: Backfill `nodes` from `devices` ───────────────────────────────
INSERT INTO nodes (
    id, tenant_id, home_id, room_id, node_id, mac_address, normalized_mac,
    sku, name, firmware_version, hardware_revision,
    cert_serial, cert_fingerprint, is_online, last_seen_at, provisioned_at,
    created_at, updated_at, deleted_at
)
SELECT
    d.id,
    d.tenant_id,
    d.home_id,
    d.room_id,
    d.node_id,
    d.mac_address,
    LOWER(REPLACE(d.mac_address, ':', '')) AS normalized_mac,
    dt.sku,
    d.name,
    d.firmware_version,
    d.hardware_revision,
    d.cert_serial,
    d.cert_fingerprint,
    d.is_online,
    d.last_seen_at,
    d.provisioned_at,
    d.created_at,
    d.updated_at,
    d.deleted_at
FROM devices d
LEFT JOIN device_types dt ON dt.id = d.device_type_id
ON CONFLICT (node_id) DO NOTHING;

-- ─── Step 1b: GUARD — backfill must be complete before anything is dropped ─
-- (QUA-10: row-count assertion before destructive steps)
DO $$
DECLARE
    legacy_count   bigint;
    backfilled     bigint;
BEGIN
    SELECT COUNT(*) INTO legacy_count FROM devices;
    SELECT COUNT(*) INTO backfilled
      FROM nodes n JOIN devices d ON d.id = n.id;
    IF legacy_count > 0 AND backfilled < legacy_count THEN
        RAISE EXCEPTION
            'V28 guard: nodes backfill incomplete (% of % legacy devices) — refusing to drop anything',
            backfilled, legacy_count;
    END IF;
END $$;

-- ─── Step 2: node_devices + node_params backfill ───────────────────────────
-- QUA-10: the V28BackfillRunner referenced here never existed. The real path
-- (V3-DEVELOPER-SETUP §4.2): channel rows and default params are created at
-- PROVISIONING time per device (node_devices with device_type =
-- 'esp.device.X'), so nothing else needs backfilling — new devices get their
-- channels on claim, and legacy devices were re-provisioned during the V27
-- window.

-- ─── Step 3: Drop legacy `devices` columns ─────────────────────────────────
ALTER TABLE devices
    DROP COLUMN IF EXISTS reported_state,
    DROP COLUMN IF EXISTS desired_state,
    DROP COLUMN IF EXISTS device_type_id;

-- ─── Step 4: Rename devices → devices_legacy (kept 90 days for rollback) ──
ALTER TABLE IF EXISTS devices RENAME TO devices_legacy;
DROP POLICY IF EXISTS tenant_isolation ON devices_legacy;
DROP TRIGGER IF EXISTS trg_devices_set_updated_at ON devices_legacy;

-- devices_legacy is read-only for rollback investigation
REVOKE SELECT, INSERT, UPDATE, DELETE ON devices_legacy FROM she_app;
GRANT SELECT ON devices_legacy TO she_app;

-- ─── Step 5: Drop `device_types` (no longer needed) ────────────────────────
-- Guarded by Step 1b: by this point every legacy row is in `nodes`, and the
-- only FK into device_types (devices.device_type_id) was dropped in Step 3.
DROP TABLE IF EXISTS device_types CASCADE;

-- ─── Step 6: Schedule final drop of devices_legacy (90 days out) ──────────
-- Create a calendar reminder / Spring Boot @Scheduled job to run after 90 days:
--   DROP TABLE IF EXISTS devices_legacy;
-- Until then, devices_legacy is read-only.
