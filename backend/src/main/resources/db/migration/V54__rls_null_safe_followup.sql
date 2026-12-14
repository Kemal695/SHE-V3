-- =============================================================================
-- V54 — RLS null-safe follow-up: policies created after V30
--
-- V30 rebuilt every tenant_isolation policy with the null-safe GUC read:
--
--     tenant_id = NULLIF(current_setting('app.tenant_id', true), '')::uuid
--     OR COALESCE(NULLIF(current_setting('app.is_platform_admin', true), ''), false)
--
-- because `current_setting(...)::uuid` evaluates to ''::uuid on a warm pooled
-- connection and raises 22P02 instead of cleanly denying (full rationale in
-- V30's header).
--
-- Ten tables were created AFTER V30 and reintroduced the raw cast:
--
--   V39 user_notifications          V44 device_local_store
--   V45 node_local_status           V46 entitlement_overrides
--   V46 promotion_campaigns         V46 campaign_enrollments
--   V46 usage_counters              V53 quota_locks
--   V53 quota_states                V53 quota_keepers
--
-- On those tables — the commercial ones included — any statement that runs in
-- a transaction where the GUC was not re-issued (scheduled sweeps, flows
-- without an authenticated user) fails with a 500 instead of a clean deny.
-- This migration rebuilds all ten with the V30 form.
-- =============================================================================

DO $$
DECLARE
    tbl text;
    n_rebuilt int := 0;
BEGIN
    FOREACH tbl IN ARRAY ARRAY[
        'user_notifications',
        'device_local_store',
        'node_local_status',
        'entitlement_overrides',
        'promotion_campaigns',
        'campaign_enrollments',
        'usage_counters',
        'quota_locks',
        'quota_states',
        'quota_keepers'
    ] LOOP
        EXECUTE format('DROP POLICY IF EXISTS tenant_isolation ON %I', tbl);
        EXECUTE format(
            'CREATE POLICY tenant_isolation ON %I '
            'USING (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid '
            '    OR COALESCE(NULLIF(current_setting(''app.is_platform_admin'', true), '''')::boolean, false)) '
            'WITH CHECK (tenant_id = NULLIF(current_setting(''app.tenant_id'', true), '''')::uuid '
            '    OR COALESCE(NULLIF(current_setting(''app.is_platform_admin'', true), '''')::boolean, false))',
            tbl);
        n_rebuilt := n_rebuilt + 1;
    END LOOP;
    RAISE NOTICE 'V54: rebuilt % tenant_isolation policies (null-safe GUC reads)', n_rebuilt;
END $$;
