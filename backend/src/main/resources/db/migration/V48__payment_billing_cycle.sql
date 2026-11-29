-- =============================================================================
-- SHE V3 — Flyway migration V48: billing cycle on payments
-- =============================================================================
-- Checkout could only sell monthly: PaymentService extended every subscription by
-- 30 days and had no notion of a cycle. The 30% annual discount (V47) was priced
-- but unreachable.
--
-- Default MONTHLY so existing rows keep their meaning without a backfill guess.
-- =============================================================================

BEGIN;

ALTER TABLE payments
    ADD COLUMN IF NOT EXISTS billing_cycle VARCHAR(10) NOT NULL DEFAULT 'MONTHLY'
        CHECK (billing_cycle IN ('MONTHLY', 'ANNUAL'));

COMMENT ON COLUMN payments.billing_cycle IS
    'Which price was charged: MONTHLY (price_etb) or ANNUAL (price_etb_annual). '
    'Also decides the period granted on success — 30 days or 365.';

COMMIT;
