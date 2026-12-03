// =============================================================================
// SHE V3 Admin — Friendly API errors (ADM-15)
// =============================================================================
// Pages used to render `e.message` straight from the API client, i.e. whatever
// the backend put in error.message — which can quote internal state (stack
// fragments, class names, "JWT encode failed: …"). This module is the single
// normalization point: users see a short, stable, friendly message keyed by
// the machine-readable error CODE; the raw detail goes to console.debug for
// the operator's devtools (and the request_id is surfaced for support).
//
// Codes follow docs/v3-specs/V3-ERROR-CODES.md; unknown codes fall back to the
// caller-provided context message, never to the raw body.
// =============================================================================

import { ApiError } from './client';

const FRIENDLY_MESSAGES: Record<string, string> = {
  // Auth
  AUTH_INVALID_CREDENTIALS: 'Invalid email or password',
  AUTH_ACCOUNT_DISABLED: 'This account is disabled',
  AUTH_ACCOUNT_DELETED: 'This account no longer exists',
  AUTH_ACCOUNT_LOCKED: 'Account locked after too many attempts — try again in 15 minutes',
  AUTH_TOKEN_INVALID: 'Session no longer valid — sign in again',
  AUTH_TOKEN_EXPIRED: 'Session expired — sign in again',
  AUTH_TOKEN_REVOKED: 'This session was signed out elsewhere',
  AUTH_MFA_REQUIRED: 'Enter your MFA code to continue',
  AUTH_MFA_INVALID: 'That MFA code was not accepted',
  AUTH_MFA_LOCKED: 'MFA locked after too many attempts — try again in 15 minutes',
  RATE_LIMIT_LOGIN: 'Too many attempts — try again in 15 minutes',
  // Authorization
  RBAC_FORBIDDEN: 'You do not have permission to perform this action',
  RBAC_INSUFFICIENT_ROLE: 'You do not have permission to perform this action',
  RBAC_SUPER_ADMIN_REQUIRED: 'This action requires the SUPER_ADMIN role',
  RBAC_TENANT_ADMIN_REQUIRED: 'This action requires the TENANT_ADMIN role',
  RBAC_IMPERSONATION_CHAIN: 'End the current impersonation before starting another',
  // Validation / transport
  VALIDATION_FAILED: 'The request was rejected — check the values and retry',
  VALIDATION_PASSWORD_WEAK: 'Password does not meet the policy (min 12 chars, upper, lower, digit, special)',
  RESOURCE_NOT_FOUND: 'Not found — it may have been deleted',
  METHOD_NOT_ALLOWED: 'This operation is not supported',
  MEDIA_TYPE_NOT_SUPPORTED: 'This request format is not supported',
  RATE_LIMIT_EXCEEDED: 'Too many requests — slow down and retry',
  INTERNAL_ERROR: 'The server hit an unexpected error — retry; report it if it repeats',
  HTTP_ERROR: 'The server could not complete the request',
};

/**
 * Map an error thrown by the API client to a user-facing message.
 * Raw backend detail (code, status, message, request_id) is logged with
 * console.debug — visible in devtools, never rendered.
 */
export function friendlyError(e: unknown, fallback: string): string {
  if (e instanceof ApiError) {
    // ADM-15: details behind console.debug, not in the UI.
    console.debug('[api-error]', e.code, e.statusCode, e.requestId ?? '-', e.message);
    const friendly = FRIENDLY_MESSAGES[e.code] ?? fallback;
    // The request_id is the one raw detail worth showing: support can trace
    // the exact failed call from it.
    return e.requestId ? `${friendly} (ref ${e.requestId})` : friendly;
  }
  if (e instanceof Error && e.message) {
    console.debug('[api-error]', e.name, e.message);
  }
  return fallback;
}
