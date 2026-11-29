-- =============================================================================
-- SHE V3 — Flyway migration V47: published pricing + Free tier without automations
-- =============================================================================
-- Product decisions confirmed 2026-11-29:
--
--   Basic    ETB 400 / month      Standard ETB 700 / month
--   Premium  ETB 900 / month      annual billing = 30% off (10 months' worth)
--
-- and: the Free tier no longer includes automations.
--
-- WHY plan_free GETS A VERSION 2 RATHER THAN AN EDIT
--   Version 1 of plan_free is already PUBLISHED, and published versions are
--   append-only (D-05). Removing a capability is a BREAKING change, so v1
--   subscribers are grandfathered by design. That is the correct rule — but it
--   would leave the one existing Free customer on 2 automation rules forever, so
--   this migration also runs the explicit migration campaign the guide describes
--   (PR 1.1, "breaking versions grandfather existing subscribers; migration is an
--   admin campaign"). Both halves are deliberate: the version bump protects the
--   rule, the UPDATE applies product's intent.
-- =============================================================================

BEGIN;

-- ── annual pricing ──────────────────────────────────────────────────────────
-- One column, not a price table: the package models a version with a single
-- price, and annual is a fixed discount off 12 months rather than a second
-- product. If per-cycle promotions ever arrive this becomes its own table.

ALTER TABLE plan_versions
    ADD COLUMN IF NOT EXISTS price_etb_annual NUMERIC(10,2);

COMMENT ON COLUMN plan_versions.price_etb_annual IS
    'Annual price for one year of this version. NULL = annual billing not offered. '
    'Product rule 2026-11-29: 30% off 12 monthly payments (= 10 months).';

-- ── Free tier: automations removed ──────────────────────────────────────────
-- BREAKING: automation rules and their action allowance drop to zero. Boolean
-- automation feature flags were already false on Free, so only the two numbers
-- change.

INSERT INTO plan_versions (plan_id, version, change_type, changelog, entitlements,
                           price_etb, price_etb_annual, published_at)
SELECT 'plan_free', 2, 'BREAKING',
       'Automations removed from the Free tier (product decision 2026-11-29). '
       'Existing Free subscribers are migrated to this version by the same migration.',
       jsonb_set(jsonb_set(entitlements, '{automations.max_rules}', '0'),
                 '{automations.max_actions_per_rule}', '0'),
       0, 0, now()
  FROM plan_versions
 WHERE plan_id = 'plan_free' AND version = 1;

-- The migration campaign: move existing Free subscribers onto v2. Without this
-- they stay pinned at v1 and keep the automations the product just removed.
UPDATE subscriptions
   SET plan_version = 2, updated_at = now()
 WHERE plan = 'B2C_FREE' AND plan_version < 2;

-- ── publish the paid tiers ──────────────────────────────────────────────────
-- Annual = round(monthly * 12 * 0.70), i.e. 30% off, charged once for a year.
--   400 -> 3360   700 -> 5880   900 -> 7560

UPDATE plan_versions
   SET price_etb = 400,
       price_etb_annual = 3360,
       published_at = now()
 WHERE plan_id = 'plan_basic' AND version = 1 AND published_at IS NULL;

UPDATE plan_versions
   SET price_etb = 700,
       price_etb_annual = 5880,
       published_at = now()
 WHERE plan_id = 'plan_standard' AND version = 1 AND published_at IS NULL;

UPDATE plan_versions
   SET price_etb = 900,
       price_etb_annual = 7560,
       published_at = now()
 WHERE plan_id = 'plan_premium' AND version = 1 AND published_at IS NULL;

-- The plan rows themselves must be ACTIVE for a subscriber to resolve to them.
UPDATE plans SET status = 'ACTIVE'
 WHERE id IN ('plan_basic', 'plan_standard', 'plan_premium') AND status = 'DRAFT';

COMMIT;
