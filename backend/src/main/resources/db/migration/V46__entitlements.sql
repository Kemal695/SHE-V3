-- =============================================================================
-- SHE V3 — Flyway migration V46: dynamic subscription & entitlement management
-- =============================================================================
-- Four layers, per the entitlements package (README.md in
-- she-entitlements-ai-package):
--
--   L1 plans          versioned rows — no more hardcoded tier constants
--   L2 catalog        typed keys (devices.total, voice.wake_word, ...)
--   L3 exceptions     overrides (one ACTIVE per scope+key) + campaign enrollments
--   L4 engine         pure function merging the three above (Java port lives in
--                     et.she.v3.entitlement.EntitlementEngine)
--
-- WHY THIS MIGRATION DIFFERS FROM 07-database-schema.sql IN THE PACKAGE
-- ---------------------------------------------------------------------------
-- 1. `subscriptions` ALREADY EXISTS (V15__payments.sql, tenant-scoped). The
--    package does `CREATE TABLE subscriptions`, which would fail. We ALTER it:
--    add plan_version / period_end / grace_until / customer_user_id, and widen
--    the status CHECK to the state machine (PAST_DUE, PAUSED).
-- 2. Plans are not a table here — they are a CHECK on tenants.plan with six
--    values, spelled with UNDERSCORES since V33__tenants_plan_underscores.sql:
--    B2C_FREE, B2C_PREMIUM, B2C_FAMILY, B2B_100, B2B_1000, B2B_UNLIMITED.
--    The package's five commercial tiers (FREE/BASIC/STANDARD/PREMIUM/BUSINESS)
--    are seeded as documented, and `plans.legacy_plan` maps each row back to the
--    tenants.plan value it replaces. That keeps one tier vocabulary (the
--    package's) while staying resolvable from the existing tenant column — the
--    three B2B values become three BUSINESS plans that differ only in
--    devices.total.
-- 3. Identity: the package uses `customer_id TEXT`. Here the customer is a
--    USER — specifically the home owner (`homes.owner_user_id`), which is the
--    same thing as "node owner" (nodes belong to homes). So every customer
--    reference is UUID and every quota resolves through
--    users -> homes.owner_user_id -> devices.home_id.
-- 4. Every tenant-scoped table carries `tenant_id` + the same RLS policy as
--    V44, otherwise the app role cannot see the rows it just wrote.
-- 5. `entitlement_catalog` and `plans`/`plan_versions` are platform-level
--    (not tenant data) and are deliberately NOT row-level-secured; they are
--    read-only for she_app.
--
-- SEEDING (08-seed-data.json of the package)
-- ---------------------------------------------------------------------------
-- The five documented tiers are seeded as plan version 1, verbatim from
-- 08-seed-data.json, plus three BUSINESS variants for the existing B2B tiers
-- (they differ only in devices.total: 100 / 1000 / unlimited).
--
-- Publication follows the package's own rule: a version may only be published
-- when price_etb is set, unless the plan uses custom pricing.
--   FREE      price 0    -> PUBLISHED
--   BUSINESS  custom     -> PUBLISHED (price legitimately NULL)
--   BASIC / STANDARD / PREMIUM
--             price NULL -> left as DRAFT, because 09-implementation-guide.md
--             PR 1.1 says those prices are [CONFIRM by product] and must be set
--             before publish. An unpublished version is never enforced; the
--             engine falls back to the Free baseline for those customers.
-- =============================================================================

BEGIN;

-- ─────────────────────────── L2: entitlement catalog ────────────────────────
-- The single vocabulary of commercial rights. Keys are added only by a new
-- catalog version, never ad-hoc (defect D-17 in the package's review).

CREATE TABLE entitlement_catalog (
    key         VARCHAR(64)  PRIMARY KEY,
    value_type  VARCHAR(10)  NOT NULL CHECK (value_type IN ('NUMBER','BOOLEAN')),
    category    VARCHAR(32)  NOT NULL,
    description TEXT         NOT NULL,
    version     INT          NOT NULL DEFAULT 1
);

COMMENT ON TABLE entitlement_catalog IS
    'Typed entitlement vocabulary. Numeric -1 = UNLIMITED (never null/Infinity).';

-- ────────────────────────────── L1: plans ───────────────────────────────────

CREATE TABLE plans (
    id             VARCHAR(40)  PRIMARY KEY,      -- 'plan_free', 'plan_basic', ...
    tier           VARCHAR(12)  NOT NULL CHECK (tier IN
                       ('FREE','BASIC','STANDARD','PREMIUM','BUSINESS')),
    name           VARCHAR(100) NOT NULL,
    status         VARCHAR(12)  NOT NULL DEFAULT 'DRAFT'
                       CHECK (status IN ('DRAFT','ACTIVE','DEPRECATED')),
    custom_pricing BOOLEAN      NOT NULL DEFAULT FALSE,
    legacy_plan    VARCHAR(20)  UNIQUE,           -- tenants.plan value this replaces
    row_version    INT          NOT NULL DEFAULT 1,   -- optimistic locking (D-18)
    created_at     TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at     TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE plans IS
    'Plan catalogue. Deprecated plans keep serving existing subscribers (D-19).';
COMMENT ON COLUMN plans.legacy_plan IS
    'The tenants.plan value this plan supersedes (B2C_FREE, B2B_1000, ...). '
    'Lets an existing tenant resolve to a plan without touching tenants.plan.';

-- Append-only versions. A published ADDITIVE version auto-bumps subscribers;
-- a BREAKING version grandfathers them (D-05).
CREATE TABLE plan_versions (
    id           UUID         PRIMARY KEY DEFAULT uuid_generate_v4(),
    plan_id      VARCHAR(40)  NOT NULL REFERENCES plans(id) ON DELETE RESTRICT,
    version      INT          NOT NULL,
    change_type  VARCHAR(10)  NOT NULL CHECK (change_type IN ('ADDITIVE','BREAKING')),
    changelog    TEXT         NOT NULL CHECK (length(trim(changelog)) > 0),
    entitlements JSONB        NOT NULL,           -- { "devices.total": 40, ... }
    price_etb    NUMERIC(10,2),                   -- NULL only when custom_pricing
    published_at TIMESTAMPTZ,                     -- NULL = draft, never enforced
    published_by UUID         REFERENCES users(id) ON DELETE SET NULL,
    created_at   TIMESTAMPTZ  NOT NULL DEFAULT now(),
    UNIQUE (plan_id, version)
);

CREATE INDEX idx_plan_versions_latest ON plan_versions (plan_id, version DESC);

-- ───────────────────── subscriptions: extend, do not recreate ───────────────

ALTER TABLE subscriptions
    ADD COLUMN IF NOT EXISTS customer_user_id UUID REFERENCES users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS plan_version     INT NOT NULL DEFAULT 1,
    ADD COLUMN IF NOT EXISTS period_end       TIMESTAMPTZ,
    ADD COLUMN IF NOT EXISTS grace_until      TIMESTAMPTZ;

COMMENT ON COLUMN subscriptions.customer_user_id IS
    'B2C customer = home owner (users.id). NULL for tenant-level B2B subscriptions.';
COMMENT ON COLUMN subscriptions.grace_until IS
    'Set when entering PAST_DUE; entitlements keep the paid tier until then (D-04).';

-- The V15 CHECK knows only ACTIVE/CANCELLED/EXPIRED/SUSPENDED/TRIALING.
-- The state machine needs PAST_DUE and PAUSED, and uses one L (CANCELED).
-- Both spellings are accepted so existing rows keep working.
ALTER TABLE subscriptions DROP CONSTRAINT IF EXISTS subscriptions_status_check;
ALTER TABLE subscriptions ADD CONSTRAINT subscriptions_status_check
    CHECK (status IN ('TRIALING','ACTIVE','PAST_DUE','CANCELED','CANCELLED',
                      'EXPIRED','PAUSED','SUSPENDED'));

-- One subscription per customer (v1). Partial so B2B tenant rows are unaffected.
CREATE UNIQUE INDEX uq_subscription_customer
    ON subscriptions (customer_user_id)
    WHERE customer_user_id IS NOT NULL;

-- ────────────────────── L3: manual overrides (one per key) ──────────────────

CREATE TABLE entitlement_overrides (
    id              UUID         PRIMARY KEY DEFAULT uuid_generate_v4(),
    tenant_id       UUID         NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    scope_type      VARCHAR(10)  NOT NULL CHECK (scope_type IN ('CUSTOMER','TENANT')),
    scope_id        UUID         NOT NULL,        -- users.id or tenants.id
    entitlement_key VARCHAR(64)  NOT NULL REFERENCES entitlement_catalog(key),
    operation       VARCHAR(20)  NOT NULL CHECK (operation IN
                        ('ENABLE','DISABLE','REPLACE','INCREASE','DECREASE',
                         'SET_UNLIMITED','TEMPORARY_GRANT')),
    value           JSONB,                        -- number|boolean; NULL for ENABLE/DISABLE/SET_UNLIMITED
    priority        INT          NOT NULL DEFAULT 100,
    starts_at       TIMESTAMPTZ  NOT NULL DEFAULT now(),
    expires_at      TIMESTAMPTZ,                  -- required for TEMPORARY_GRANT (service-checked)
    status          VARCHAR(12)  NOT NULL DEFAULT 'ACTIVE'
                        CHECK (status IN ('ACTIVE','EXPIRED','CANCELED','SUPERSEDED')),
    reason          TEXT         NOT NULL CHECK (length(trim(reason)) > 0),
    approved_by     UUID         REFERENCES users(id) ON DELETE SET NULL,
    created_by      UUID         NOT NULL REFERENCES users(id) ON DELETE RESTRICT,
    superseded_by   UUID         REFERENCES entitlement_overrides(id) ON DELETE SET NULL,
    created_at      TIMESTAMPTZ  NOT NULL DEFAULT now(),
    updated_at      TIMESTAMPTZ  NOT NULL DEFAULT now()
);

COMMENT ON TABLE entitlement_overrides IS
    'Support grants/restrictions. At most ONE active row per (scope, key) — '
    'a new override supersedes the old one instead of stacking (D-01).';

-- D-01 hard backstop: stacking is structurally impossible.
CREATE UNIQUE INDEX uq_override_active
    ON entitlement_overrides (scope_type, scope_id, entitlement_key)
    WHERE status = 'ACTIVE';

CREATE INDEX idx_override_scope ON entitlement_overrides (tenant_id, scope_type, scope_id)
    WHERE status = 'ACTIVE';
CREATE INDEX idx_override_expiry ON entitlement_overrides (expires_at)
    WHERE status = 'ACTIVE' AND expires_at IS NOT NULL;
CREATE INDEX idx_override_history ON entitlement_overrides (scope_id, created_at DESC);

-- ──────────────────── L3: campaigns + enrollment snapshots ──────────────────

CREATE TABLE promotion_campaigns (
    id            UUID         PRIMARY KEY DEFAULT uuid_generate_v4(),
    tenant_id     UUID         NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    name          VARCHAR(120) NOT NULL,
    type          VARCHAR(20)  NOT NULL CHECK (type IN
                      ('HOLIDAY','BIRTHDAY','SIGNUP','REFERRAL','LOYALTY',
                       'COMPENSATION','BETA','TENANT_EXCLUSIVE')),
    segment_plans TEXT[]       NOT NULL,          -- e.g. '{B2C_FREE,B2C_PREMIUM}'
    package       JSONB        NOT NULL,          -- ABSOLUTE values only (D-14)
    duration_days INT          NOT NULL CHECK (duration_days BETWEEN 1 AND 365),
    starts_at     TIMESTAMPTZ  NOT NULL,
    ends_at       TIMESTAMPTZ  NOT NULL,
    exclusive     BOOLEAN      NOT NULL DEFAULT TRUE,
    status        VARCHAR(12)  NOT NULL DEFAULT 'DRAFT'
                      CHECK (status IN ('DRAFT','ACTIVE','ENDED','CANCELED')),
    created_by    UUID         REFERENCES users(id) ON DELETE SET NULL,
    created_at    TIMESTAMPTZ  NOT NULL DEFAULT now(),
    CHECK (ends_at > starts_at)
);

CREATE TABLE campaign_enrollments (
    id               UUID        PRIMARY KEY DEFAULT uuid_generate_v4(),
    tenant_id        UUID        NOT NULL REFERENCES tenants(id) ON DELETE RESTRICT,
    campaign_id      UUID        NOT NULL REFERENCES promotion_campaigns(id) ON DELETE RESTRICT,
    customer_user_id UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    granted_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    expires_at       TIMESTAMPTZ NOT NULL,        -- granted_at + duration_days (D-06)
    package_snapshot JSONB       NOT NULL,        -- immutable copy at grant time
    source           VARCHAR(8)  NOT NULL DEFAULT 'AUTO'
                         CHECK (source IN ('AUTO','MANUAL','CODE')),
    status           VARCHAR(10) NOT NULL DEFAULT 'ACTIVE'
                         CHECK (status IN ('ACTIVE','EXPIRED','CANCELED')),
    UNIQUE (campaign_id, customer_user_id)        -- idempotent enrollment (D-12)
);

COMMENT ON COLUMN campaign_enrollments.package_snapshot IS
    'Frozen at grant time. Editing a campaign must never retroactively change '
    'gifts already handed out (D-06/D-29).';

CREATE INDEX idx_enrollment_customer ON campaign_enrollments (tenant_id, customer_user_id)
    WHERE status = 'ACTIVE';
CREATE INDEX idx_enrollment_expiry ON campaign_enrollments (expires_at)
    WHERE status = 'ACTIVE';

-- ───────────────────── usage counters (race-safe pattern B, D-03) ───────────

CREATE TABLE usage_counters (
    tenant_id        UUID        NOT NULL REFERENCES tenants(id) ON DELETE CASCADE,
    customer_user_id UUID        NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    counter_key      VARCHAR(64) NOT NULL,
    used             INT         NOT NULL DEFAULT 0,
    updated_at       TIMESTAMPTZ NOT NULL DEFAULT now(),
    PRIMARY KEY (customer_user_id, counter_key)
);

COMMENT ON TABLE usage_counters IS
    'Atomic conditional counters for hot paths: '
    'UPDATE ... WHERE used < :limit. Reconciled nightly from domain tables.';

-- ───────────────────────────── idempotency (D-12) ───────────────────────────

CREATE TABLE idempotency_keys (
    key        VARCHAR(120) PRIMARY KEY,
    response   JSONB        NOT NULL,
    created_at TIMESTAMPTZ  NOT NULL DEFAULT now()
);
CREATE INDEX idx_idempotency_age ON idempotency_keys (created_at);

-- ─────────────────────────── updated_at triggers ────────────────────────────

CREATE TRIGGER trg_plans_set_updated_at
    BEFORE UPDATE ON plans
    FOR EACH ROW EXECUTE FUNCTION she_set_updated_at();

CREATE TRIGGER trg_entitlement_overrides_set_updated_at
    BEFORE UPDATE ON entitlement_overrides
    FOR EACH ROW EXECUTE FUNCTION she_set_updated_at();

CREATE TRIGGER trg_usage_counters_set_updated_at
    BEFORE UPDATE ON usage_counters
    FOR EACH ROW EXECUTE FUNCTION she_set_updated_at();

-- ─────────────────────────────── RLS ────────────────────────────────────────
-- Same policy as V44. plans / plan_versions / entitlement_catalog are platform
-- data and intentionally excluded.

ALTER TABLE entitlement_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE entitlement_overrides FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON entitlement_overrides
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

ALTER TABLE promotion_campaigns ENABLE ROW LEVEL SECURITY;
ALTER TABLE promotion_campaigns FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON promotion_campaigns
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

ALTER TABLE campaign_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE campaign_enrollments FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON campaign_enrollments
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

ALTER TABLE usage_counters ENABLE ROW LEVEL SECURITY;
ALTER TABLE usage_counters FORCE ROW LEVEL SECURITY;
CREATE POLICY tenant_isolation ON usage_counters
    USING (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    )
    WITH CHECK (
        tenant_id = current_setting('app.tenant_id', true)::uuid
        OR current_setting('app.is_platform_admin', true)::boolean
    );

-- ─────────────────────────────── grants ─────────────────────────────────────

GRANT SELECT, INSERT, UPDATE, DELETE ON
    entitlement_overrides, promotion_campaigns, campaign_enrollments,
    usage_counters, idempotency_keys
    TO she_app;

GRANT SELECT ON plans, plan_versions, entitlement_catalog TO she_app;

-- ────────────────────────── catalog seed (47 keys) ──────────────────────────

INSERT INTO entitlement_catalog (key, value_type, category, description) VALUES
-- devices
('devices.total',                 'NUMBER',  'devices',     'Max paired devices per customer'),
('devices.per_home',              'NUMBER',  'devices',     'Max devices per home'),
('devices.type.light',            'NUMBER',  'devices',     'Max smart lights'),
('devices.type.switch',           'NUMBER',  'devices',     'Max smart switches'),
('devices.type.socket',           'NUMBER',  'devices',     'Max smart sockets/plugs'),
('devices.type.sensor',           'NUMBER',  'devices',     'Max sensors'),
('devices.type.lock',             'NUMBER',  'devices',     'Max smart locks'),
('devices.type.gate',             'NUMBER',  'devices',     'Max gate actuators'),
('devices.type.camera',           'NUMBER',  'devices',     'Max cameras'),
('devices.type.energy_meter',     'NUMBER',  'devices',     'Max energy meters'),
('devices.type.hvac',             'NUMBER',  'devices',     'Max HVAC controllers'),
('devices.type.other',            'NUMBER',  'devices',     'Max uncategorized devices'),
-- automations
('automations.max_rules',         'NUMBER',  'automations', 'Max automation rules'),
('automations.advanced_conditions','BOOLEAN','automations', 'Conditions beyond a single trigger'),
('automations.and_or',            'BOOLEAN', 'automations', 'AND/OR composition of conditions'),
('automations.schedules',         'BOOLEAN', 'automations', 'Time-based schedules'),
('automations.sensor_triggers',   'BOOLEAN', 'automations', 'Sensor-based triggers'),
('automations.multi_device',      'BOOLEAN', 'automations', 'Rules acting on multiple devices'),
('automations.max_actions_per_rule','NUMBER', 'automations', 'Max actions per rule'),
-- Robi voice
('voice.manual_control',          'BOOLEAN', 'voice',       'Basic voice commands (on/off)'),
('voice.wake_word',               'BOOLEAN', 'voice',       'Hands-free wake word'),
('voice.background_listening',    'BOOLEAN', 'voice',       'Always-on listening mode'),
('voice.lockscreen',              'BOOLEAN', 'voice',       'Voice control from lock screen'),
('voice.amharic_engine',          'BOOLEAN', 'voice',       'Amharic speech engine'),
('voice.english_engine',          'BOOLEAN', 'voice',       'English speech engine'),
('voice.custom_commands',         'BOOLEAN', 'voice',       'User-defined commands'),
('voice.max_custom_commands',     'NUMBER',  'voice',       'Max custom commands'),
('voice.secret_commands',         'BOOLEAN', 'voice',       'Whisper/secret command mode'),
('voice.advanced_interpretation', 'BOOLEAN', 'voice',       'Contextual multi-intent understanding'),
('voice.automations',             'BOOLEAN', 'voice',       'Voice-triggered automations'),
-- scenes / members / homes
('scenes.max_scenes',             'NUMBER',  'scenes',      'Max scenes'),
('scenes.advanced',               'BOOLEAN', 'scenes',      'Advanced scene composition'),
('scenes.scheduling',             'BOOLEAN', 'scenes',      'Scheduled scenes'),
('members.max_members',           'NUMBER',  'members',     'Max home members'),
('members.guests',                'BOOLEAN', 'members',     'Guest accounts'),
('members.temporary',             'BOOLEAN', 'members',     'Time-limited member access'),
('homes.max_homes',               'NUMBER',  'homes',       'Max homes per customer'),
-- energy / analytics
('energy.basic_monitoring',       'BOOLEAN', 'energy',      'Real-time consumption view'),
('energy.history_days',           'NUMBER',  'energy',      'Days of retained history'),
('energy.etb_cost',               'BOOLEAN', 'energy',      'ETB cost calculation'),
('energy.anomaly_detection',      'BOOLEAN', 'energy',      'Anomaly alerts'),
('energy.predictions',            'BOOLEAN', 'energy',      'Usage forecasts'),
('energy.exports',                'BOOLEAN', 'energy',      'CSV/PDF export'),
('analytics.advanced',            'BOOLEAN', 'analytics',   'Advanced analytics dashboards'),
-- support / business
('support.priority',              'BOOLEAN', 'support',     'Priority support queue'),
('tenants.manage',                'BOOLEAN', 'tenants',     'Sub-tenant administration'),
('branding.custom',               'BOOLEAN', 'branding',    'Custom branding')
ON CONFLICT (key) DO NOTHING;

-- ───────────────────── plan seed (08-seed-data.json v1) ─────────────────────
-- Entitlement maps are verbatim from the package's seed file. `legacy_plan` is
-- the tenants.plan value each plan supersedes; it is UNIQUE so a tenant value
-- can never resolve to two plans. B2C_FAMILY -> plan_standard is PROVISIONAL
-- (the package has no family tier) and needs product confirmation.

INSERT INTO plans (id, tier, name, status, custom_pricing, legacy_plan) VALUES
    ('plan_free',               'FREE',     'Free',                     'ACTIVE', FALSE, 'B2C_FREE'),
    ('plan_basic',              'BASIC',    'Basic',                    'ACTIVE', FALSE, NULL),
    ('plan_standard',           'STANDARD', 'Standard',                 'ACTIVE', FALSE, 'B2C_FAMILY'),
    ('plan_premium',            'PREMIUM',  'Premium',                  'ACTIVE', FALSE, 'B2C_PREMIUM'),
    ('plan_business',           'BUSINESS', 'Business',                 'ACTIVE', TRUE,  NULL),
    ('plan_business_100',       'BUSINESS', 'Business 100 devices',     'ACTIVE', TRUE,  'B2B_100'),
    ('plan_business_1000',      'BUSINESS', 'Business 1000 devices',    'ACTIVE', TRUE,  'B2B_1000'),
    ('plan_business_unlimited', 'BUSINESS', 'Business unlimited devices','ACTIVE', TRUE, 'B2B_UNLIMITED');

-- FREE — price 0, publishable now.
INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
VALUES ('plan_free', 1, 'ADDITIVE',
        'Initial seed from legacy hardcoded limits (Phase 0 catalog freeze).',
        '{"devices.total":5,"devices.per_home":5,"automations.max_rules":2,
          "automations.and_or":false,"automations.schedules":false,
          "automations.max_actions_per_rule":1,"voice.manual_control":true,
          "voice.amharic_engine":true,"voice.english_engine":true,
          "voice.max_custom_commands":0,"scenes.max_scenes":2,
          "members.max_members":2,"homes.max_homes":1,"energy.history_days":0}'::jsonb,
        0, now());

-- BASIC — price [CONFIRM by product] -> left DRAFT, never enforced.
INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
VALUES ('plan_basic', 1, 'ADDITIVE',
        'Initial seed from legacy hardcoded limits (Phase 0 catalog freeze). DRAFT: priceEtb must be set before publishing.',
        '{"devices.total":15,"devices.per_home":15,"automations.max_rules":5,
          "automations.and_or":true,"automations.schedules":true,
          "automations.max_actions_per_rule":2,"voice.manual_control":true,
          "voice.wake_word":true,"voice.amharic_engine":true,
          "voice.english_engine":true,"voice.max_custom_commands":0,
          "scenes.max_scenes":5,"members.max_members":4,"homes.max_homes":1,
          "energy.basic_monitoring":true,"energy.history_days":7}'::jsonb,
        NULL, NULL);

-- STANDARD — price [CONFIRM by product] -> DRAFT.
INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
VALUES ('plan_standard', 1, 'ADDITIVE',
        'Initial seed from legacy hardcoded limits (Phase 0 catalog freeze). DRAFT: priceEtb must be set before publishing.',
        '{"devices.total":40,"devices.per_home":40,"devices.type.light":25,
          "devices.type.switch":25,"devices.type.socket":10,"devices.type.sensor":15,
          "devices.type.lock":3,"devices.type.gate":1,"devices.type.camera":2,
          "devices.type.energy_meter":3,"devices.type.hvac":3,"devices.type.other":10,
          "automations.max_rules":20,"automations.advanced_conditions":true,
          "automations.and_or":true,"automations.schedules":true,
          "automations.sensor_triggers":true,"automations.multi_device":true,
          "automations.max_actions_per_rule":4,"voice.manual_control":true,
          "voice.wake_word":true,"voice.background_listening":true,
          "voice.lockscreen":true,"voice.amharic_engine":true,
          "voice.english_engine":true,"voice.custom_commands":true,
          "voice.max_custom_commands":10,"voice.advanced_interpretation":true,
          "voice.automations":true,"scenes.max_scenes":-1,"scenes.advanced":true,
          "scenes.scheduling":true,"members.max_members":8,"members.guests":true,
          "homes.max_homes":2,"energy.basic_monitoring":true,
          "energy.history_days":30,"energy.etb_cost":true}'::jsonb,
        NULL, NULL);

-- PREMIUM — price [CONFIRM by product] -> DRAFT.
INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
VALUES ('plan_premium', 1, 'ADDITIVE',
        'Initial seed from legacy hardcoded limits (Phase 0 catalog freeze). DRAFT: priceEtb must be set before publishing.',
        '{"devices.total":100,"devices.per_home":100,"devices.type.light":60,
          "devices.type.switch":60,"devices.type.socket":30,"devices.type.sensor":40,
          "devices.type.lock":10,"devices.type.gate":2,"devices.type.camera":6,
          "devices.type.energy_meter":10,"devices.type.hvac":10,"devices.type.other":30,
          "automations.max_rules":-1,"automations.advanced_conditions":true,
          "automations.and_or":true,"automations.schedules":true,
          "automations.sensor_triggers":true,"automations.multi_device":true,
          "automations.max_actions_per_rule":8,"voice.manual_control":true,
          "voice.wake_word":true,"voice.background_listening":true,
          "voice.lockscreen":true,"voice.amharic_engine":true,
          "voice.english_engine":true,"voice.custom_commands":true,
          "voice.max_custom_commands":50,"voice.secret_commands":true,
          "voice.advanced_interpretation":true,"voice.automations":true,
          "scenes.max_scenes":-1,"scenes.advanced":true,"scenes.scheduling":true,
          "members.max_members":15,"members.guests":true,"members.temporary":true,
          "homes.max_homes":3,"energy.basic_monitoring":true,
          "energy.history_days":365,"energy.etb_cost":true,
          "energy.anomaly_detection":true,"energy.predictions":true,
          "energy.exports":true,"analytics.advanced":true,
          "support.priority":true}'::jsonb,
        NULL, NULL);

-- BUSINESS — custom pricing, so a NULL price is legal: publishable now.
INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
VALUES ('plan_business', 1, 'ADDITIVE',
        'Initial seed — provisioning defaults; the plan is copied per tenant and customized at provisioning (Phase 4).',
        '{"devices.total":-1,"devices.per_home":-1,"automations.max_rules":-1,
          "automations.advanced_conditions":true,"automations.and_or":true,
          "automations.schedules":true,"automations.sensor_triggers":true,
          "automations.multi_device":true,"automations.max_actions_per_rule":16,
          "voice.manual_control":true,"voice.wake_word":true,
          "voice.background_listening":true,"voice.lockscreen":true,
          "voice.amharic_engine":true,"voice.english_engine":true,
          "voice.custom_commands":true,"voice.max_custom_commands":-1,
          "voice.secret_commands":true,"voice.advanced_interpretation":true,
          "voice.automations":true,"scenes.max_scenes":-1,"scenes.advanced":true,
          "scenes.scheduling":true,"members.max_members":-1,"members.guests":true,
          "members.temporary":true,"homes.max_homes":-1,
          "energy.basic_monitoring":true,"energy.history_days":-1,
          "energy.etb_cost":true,"energy.anomaly_detection":true,
          "energy.predictions":true,"energy.exports":true,
          "analytics.advanced":true,"support.priority":true,
          "tenants.manage":true,"branding.custom":true}'::jsonb,
        NULL, now());

-- B2B variants — same package, only the device caps differ. Derived rather than
-- retyped, so the three can never drift from plan_business.
INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
SELECT 'plan_business_100', 1, 'ADDITIVE',
       'B2B_100: Business package capped at 100 devices.',
       jsonb_set(jsonb_set(entitlements, '{devices.total}', '100'), '{devices.per_home}', '100'),
       NULL, now()
  FROM plan_versions WHERE plan_id = 'plan_business' AND version = 1;

INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
SELECT 'plan_business_1000', 1, 'ADDITIVE',
       'B2B_1000: Business package capped at 1000 devices.',
       jsonb_set(jsonb_set(entitlements, '{devices.total}', '1000'), '{devices.per_home}', '1000'),
       NULL, now()
  FROM plan_versions WHERE plan_id = 'plan_business' AND version = 1;

INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements, price_etb, published_at)
SELECT 'plan_business_unlimited', 1, 'ADDITIVE',
       'B2B_UNLIMITED: Business package with no device cap.',
       entitlements, NULL, now()
  FROM plan_versions WHERE plan_id = 'plan_business' AND version = 1;

-- ────────────────── subscription backfill (PR 1.18 of the guide) ─────────────
-- One row per existing customer, derived from what they already have: a home
-- owner is the customer, and the tenant's plan column is what they were sold.
-- Idempotent by construction (NOT EXISTS on the partial unique key), so this
-- block is safe to re-run by hand if the batch is ever interrupted.

INSERT INTO subscriptions (tenant_id, customer_user_id, plan, plan_version, status, started_at)
SELECT DISTINCT ON (h.owner_user_id)
       h.tenant_id, h.owner_user_id, t.plan, 1, 'ACTIVE', now()
  FROM homes h
  JOIN tenants t ON t.id = h.tenant_id
 WHERE h.deleted_at IS NULL
   AND h.owner_user_id IS NOT NULL
   AND NOT EXISTS (SELECT 1 FROM subscriptions s WHERE s.customer_user_id = h.owner_user_id)
 ORDER BY h.owner_user_id, h.created_at;

COMMIT;
