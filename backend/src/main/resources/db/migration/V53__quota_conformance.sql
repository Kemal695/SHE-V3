-- ═══════════════════════════════════════════════════════════════════════════
-- V53 — Quota conformance: bring EXISTING resources back in line with the plan
-- ═══════════════════════════════════════════════════════════════════════════
--
-- SEC-06 enforcement gates CREATION: a Free customer with 5/5 devices cannot
-- claim a 6th. But it is deliberately not retroactive — a customer who once
-- sat on a higher tier (or was enrolled in a giveaway that has since expired)
-- keeps every resource they already created. 28 devices on a 5-device plan is
-- not a bug; it is grandfathering, and until now nothing ever reconciled it.
--
-- This migration is the storage for the conformance sweep (QuotaSweepService):
--
--   quota_locks    which concrete resources are PAUSED. A lock never deletes:
--                  the row stays, the UI shows it greyed out, and the lock
--                  auto-releases the moment the customer is back within their
--                  plan (upgrade, a new gift, or deleting other resources).
--   quota_states   the per-key grace clock. The first time a key is seen over
--                  its limit, over_since/grace_until are stamped; when the
--                  grace elapses (and the mode is enforce) the excess locks.
--   quota_keepers  the customer's "these are the ones I want to keep" choice.
--                  When the grace ends, keepers are locked LAST — the sweep
--                  pauses non-keepers first, so the customer decides what
--                  stays alive instead of losing their oldest devices by
--                  default. Default ordering without a choice: oldest first.
--
-- Design rules, same idiom as V46:
--   * every write goes through the service, which resolves the customer's
--     tenant and runs inside the RLS scope;
--   * locks are advisory rows ONLY — no domain table gains a "locked" column,
--     so no existing query can accidentally depend on (or miss) lock state;
--   * tenant_isolation RLS like every other customer-scoped table.
-- ═══════════════════════════════════════════════════════════════════════════

-- ─────────────────────────────── locks ─────────────────────────────────────

CREATE TABLE quota_locks (
    id                UUID        PRIMARY KEY DEFAULT uuid_generate_v4(),
    tenant_id         UUID        NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    customer_user_id  UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    entitlement_key   VARCHAR(64) NOT NULL REFERENCES entitlement_catalog(key),
    resource_type     VARCHAR(16) NOT NULL CHECK (resource_type IN
                          ('device','automation','scene','home','member')),
    resource_id       UUID        NOT NULL,
    locked_at         TIMESTAMPTZ NOT NULL DEFAULT now(),
    locked_reason     VARCHAR(24) NOT NULL CHECK (locked_reason IN
                          ('GRACE_EXPIRED','ADMIN_SWEEP','KEEPER_CHANGE')),
    UNIQUE (customer_user_id, resource_type, resource_id)
);

COMMENT ON TABLE quota_locks IS
    'Resources paused for being over the customer''s effective entitlements. '
    'Never a delete: locks auto-release when the customer conforms again.';

-- The runtime gates (device command, scene activate, automation fire, home
-- access) look a lock up BY RESOURCE, without knowing the customer.
CREATE INDEX idx_quota_locks_resource ON quota_locks (resource_type, resource_id);
-- The sweep and the quota panel walk a customer's locks per key.
CREATE INDEX idx_quota_locks_customer ON quota_locks (customer_user_id, entitlement_key);

-- ────────────────────────────── grace clock ────────────────────────────────

CREATE TABLE quota_states (
    tenant_id         UUID        NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    customer_user_id  UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    entitlement_key   VARCHAR(64) NOT NULL REFERENCES entitlement_catalog(key),
    over_since        TIMESTAMPTZ NOT NULL,
    grace_until       TIMESTAMPTZ NOT NULL,
    state             VARCHAR(12) NOT NULL CHECK (state IN ('GRACE','ENFORCED')),
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (customer_user_id, entitlement_key)
);

COMMENT ON TABLE quota_states IS
    'Per-key conformance clock. First sight of over-quota starts the grace '
    'window; state becomes ENFORCED once the sweep has locked the excess. '
    'The row is deleted when the customer is back within their entitlements.';

-- ─────────────────────────────── keepers ───────────────────────────────────

CREATE TABLE quota_keepers (
    tenant_id         UUID        NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    customer_user_id  UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    entitlement_key   VARCHAR(64) NOT NULL REFERENCES entitlement_catalog(key),
    resource_id       UUID        NOT NULL,
    position          INT         NOT NULL DEFAULT 0,
    updated_at        TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (customer_user_id, entitlement_key, resource_id)
);

COMMENT ON TABLE quota_keepers IS
    'The customer''s "keep these" choice per key. Locks prefer non-keepers, '
    'so an explicit choice survives a grace expiry. Cleaned up when the '
    'resource disappears.';

-- ──────────────────────────────── RLS ──────────────────────────────────────

ALTER TABLE quota_locks ENABLE ROW LEVEL SECURITY;
ALTER TABLE quota_locks FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON quota_locks
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

ALTER TABLE quota_states ENABLE ROW LEVEL SECURITY;
ALTER TABLE quota_states FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON quota_states
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

ALTER TABLE quota_keepers ENABLE ROW LEVEL SECURITY;
ALTER TABLE quota_keepers FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON quota_keepers
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

-- ─────────────────────────────── grants ────────────────────────────────────

GRANT SELECT, INSERT, UPDATE, DELETE ON
    quota_locks, quota_states, quota_keepers
    TO she_app;
