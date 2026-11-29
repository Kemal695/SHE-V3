-- =============================================================================
-- SHE V3 — Flyway migration V49: make the Basic tier sellable
-- =============================================================================
-- Product's tier list is Free / Basic / Standard / Premium / Business, but the
-- tenants.plan vocabulary only had THREE B2C values:
--
--     B2C_FREE · B2C_PREMIUM · B2C_FAMILY
--
-- plan_standard took B2C_FAMILY and plan_premium took B2C_PREMIUM, which left
-- plan_basic with no legacy_plan — so nothing could resolve it, and
-- POST /payments/initiate for Basic returned "no published plan". The tier
-- existed, was priced at 400 ETB, and could not be bought.
--
-- Adding B2C_BASIC closes that. B2C_FAMILY keeps meaning Standard: it is the
-- legacy name for the middle tier and renaming it would break existing rows.
-- =============================================================================

BEGIN;

-- 1. Allow the value. DROP → ADD → UPDATE ordering matters, as V33 learned the
--    hard way: adding the constraint before normalising would reject the data.
ALTER TABLE tenants DROP CONSTRAINT IF EXISTS tenants_plan_check;

ALTER TABLE tenants ADD CONSTRAINT tenants_plan_check
    CHECK (plan IN (
        'B2B_100', 'B2B_1000', 'B2B_UNLIMITED',
        'B2C_FREE', 'B2C_BASIC', 'B2C_PREMIUM', 'B2C_FAMILY'
    ));

-- 2. Point plan_basic at it.
UPDATE plans SET legacy_plan = 'B2C_BASIC'
 WHERE id = 'plan_basic' AND legacy_plan IS NULL;

COMMENT ON COLUMN plans.legacy_plan IS
    'The tenants.plan value this plan supersedes. B2C_FREE -> plan_free, '
    'B2C_BASIC -> plan_basic, B2C_FAMILY -> plan_standard (legacy name for the '
    'middle tier), B2C_PREMIUM -> plan_premium, B2B_* -> the Business variants.';

COMMIT;
