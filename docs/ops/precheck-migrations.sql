-- =============================================================================
-- SHE V3 — migration duplicate pre-checks (V3.4 remediation follow-up)
--
-- Run against PRODUCTION data before the first deployment that includes V55
-- (master >= 291b76c). Every statement here is a read-only SELECT. Prefer a
-- replica if you have one; safe on the primary otherwise.
--
--   psql "$PROD_DATABASE_URL" -v ON_ERROR_STOP=1 -f docs/ops/precheck-migrations.sql
--
-- Reading the results: every query below returns ZERO rows on a clean
-- database. Any returned row is a duplicate group that would either abort a
-- migration (V46/V52, by design — their unique indexes fail loudly) or, for
-- V55, silently persist: audit_log is a TimescaleDB hypertable partitioned
-- on created_at, so V55's unique index is (tenant_id, sequence_number,
-- created_at) and cannot reject legacy forks with the same
-- (tenant_id, sequence_number) but different created_at. The per-tenant
-- advisory lock added alongside it (AuditService) prevents NEW forks; this
-- check is the pre-deploy detector for OLD ones.
--
-- Section 0 first tells you which of the three migrations have already run:
--   - already applied (success = t)  → the check is a post-hoc invariant
--     audit; a hit is legacy drift to investigate, not a deploy blocker.
--   - not applied yet                → a hit WILL block V46/V52 mid-deploy;
--     reconcile BEFORE deploying. For V55 a hit means you must reconcile
--     BEFORE deploying or the forks stay and the nightly audit verifier
--     keeps raising SECURITY_ALERT.
-- =============================================================================

-- ── Section 0: deployment state ─────────────────────────────────────────────

SELECT version, description, success, installed_on
FROM flyway_schema_history
WHERE version IN ('46', '52', '55')
ORDER BY installed_rank;

-- The five most recent migrations, for context (where prod actually is):

SELECT version, description, success, installed_on
FROM flyway_schema_history
ORDER BY installed_rank DESC
LIMIT 5;

-- ── Section 1: V46 (entitlements) ────────────────────────────────────────────
-- Gates: uq_subscription_customer, uq_override_active (partial unique indexes
-- that abort on duplicates) and the plain UNIQUE constraints on
-- plans.legacy_plan, plan_versions(plan_id, version),
-- campaign_enrollments(campaign_id, customer_user_id).

-- 1a. More than one subscription row for the same customer.
SELECT customer_user_id, count(*) AS dupes
FROM subscriptions
WHERE customer_user_id IS NOT NULL
GROUP BY customer_user_id
HAVING count(*) > 1;

-- 1b. Stacked ACTIVE overrides for the same (scope, key) — D-01 violation.
SELECT scope_type, scope_id, entitlement_key, count(*) AS dupes
FROM entitlement_overrides
WHERE status = 'ACTIVE'
GROUP BY scope_type, scope_id, entitlement_key
HAVING count(*) > 1;

-- 1c. Two plans superseding the same legacy tenants.plan value.
SELECT legacy_plan, count(*) AS dupes
FROM plans
WHERE legacy_plan IS NOT NULL
GROUP BY legacy_plan
HAVING count(*) > 1;

-- 1d. Duplicate plan version numbers.
SELECT plan_id, version, count(*) AS dupes
FROM plan_versions
GROUP BY plan_id, version
HAVING count(*) > 1;

-- 1e. Duplicate campaign enrollments (D-12 idempotency violation).
SELECT campaign_id, customer_user_id, count(*) AS dupes
FROM campaign_enrollments
GROUP BY campaign_id, customer_user_id
HAVING count(*) > 1;

-- ── Section 2: V52 (payments idempotency, QUA-01) ───────────────────────────
-- Gates: payments_idempotency_key_uidx ON payments(idempotency_key)
-- WHERE idempotency_key IS NOT NULL. Deterministic keys are derived from
-- (tenant_id, month), so a hit usually means the same B2B tenant was
-- double-invoiced for a month.

SELECT idempotency_key, count(*) AS dupes
FROM payments
WHERE idempotency_key IS NOT NULL
GROUP BY idempotency_key
HAVING count(*) > 1;

-- ── Section 3: V55 (audit chain uniqueness, M2) ──────────────────────────────
-- The amended index (tenant_id, sequence_number, created_at) builds silently
-- past legacy forks; this check is the only pre-deploy detector. Any row is a
-- forked hash chain for that tenant: reconcile BEFORE deploying V55 — keep
-- the fork row the chain continues through, archive the orphan (row-level
-- verdicts: docs/ops/diagnose-audit-forks.sql), and record the repair as a
-- SECURITY audit entry. The nightly verifier flags the KEEPER row, not the
-- orphan — do not delete the flagged row. If you get hits, stop and work
-- the reconciliation first; do not deploy V55 over a forked chain.

SELECT tenant_id, sequence_number, count(*) AS dupes
FROM audit_log
WHERE sequence_number IS NOT NULL
GROUP BY tenant_id, sequence_number
HAVING count(*) > 1;
