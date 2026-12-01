-- =============================================================================
-- V51 — per-user token_version (SEC-03 fix).
--
-- The production readiness review (2026-12-01, finding SEC-03) found that
-- password reset and account disable did not revoke outstanding sessions:
-- a user whose password was reset (or account disabled) kept full API access
-- until each token's natural expiry. Password reset, disable and role change
-- need a single "all previously issued tokens are now invalid" lever.
--
-- This migration adds users.token_version, issued into every JWT as the
-- `token_version` claim and re-checked on every authenticated request by
-- JwtAuthenticationFilter. Bumping the column invalidates every outstanding
-- access/refresh token for that user in one UPDATE.
--
-- The claim is also the atomic reset-token guard: confirmPasswordReset()
-- reads and bumps the version inside the same row update that sets the new
-- password hash, so two concurrent confirmations cannot both succeed against
-- the same one-time token.
-- =============================================================================

ALTER TABLE users
    ADD COLUMN IF NOT EXISTS token_version BIGINT NOT NULL DEFAULT 0;

COMMENT ON COLUMN users.token_version IS
    'Monotonic per-user token invalidation counter; bumped on password reset, disable and role change (SEC-03)';
