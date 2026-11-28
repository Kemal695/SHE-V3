// =============================================================================
// SHE V3 Admin — Account API (profile, MFA, password) (local-first kit)
// =============================================================================
// Backs the Settings page. The repo shipped that page with FAKE cards —
// uncontrolled inputs, dead buttons, a hardcoded email and an "Enabled" MFA
// badge — while the backend had the whole self-service surface already built:
//
//   PATCH  /api/v3/auth/me               {full_name?, phone_number?, preferred_language?}
//   GET    /api/v3/auth/mfa/status       → {enabled, recovery_codes}
//   POST   /api/v3/auth/mfa/enroll       → {secret, otp_auth_uri, issuer}
//   POST   /api/v3/auth/mfa/confirm      {code} → {enabled, recovery_codes[]} (codes ONCE)
//   POST   /api/v3/auth/mfa/disable      {password} → {enabled}
//   POST   /api/v3/auth/password-reset/request  {email} → {sent, dev_token?}
//   POST   /api/v3/auth/password-reset/confirm  {token, new_password}
//
// The password-reset path is the backend's only password-change flow: request
// issues a single-use 15-min token. With SMTP configured the token is emailed
// (dev_token null); in this deployment (no mailer) the token comes back in the
// response, so the admin can complete the change in-console.
// =============================================================================

import { api } from './client';
import type { ApiSuccess, MeResponse } from '@/lib/types';

export interface MfaStatus {
  enabled: boolean;
  recovery_codes: string[];
}

export interface MfaEnroll {
  secret: string;
  otp_auth_uri: string;
  issuer: string;
}

export interface UpdateProfileInput {
  full_name?: string;
  phone_number?: string;
  preferred_language?: 'am' | 'en';
}

export interface PasswordResetRequestResult {
  sent: boolean;
  /** Present only when no SMTP is configured (this deployment) — the token the
   *  email WOULD have carried, so the flow is completable in-console. */
  dev_token?: string | null;
}

export const accountApi = {
  me: () => api.get<ApiSuccess<MeResponse>>('/api/v3/auth/me'),

  updateProfile: (input: UpdateProfileInput) =>
    api.patch<ApiSuccess<MeResponse>>('/api/v3/auth/me', input),

  mfaStatus: () =>
    api.get<ApiSuccess<MfaStatus>>('/api/v3/auth/mfa/status'),

  mfaEnroll: () =>
    api.post<ApiSuccess<MfaEnroll>>('/api/v3/auth/mfa/enroll', {}),

  mfaConfirm: (code: string) =>
    api.post<ApiSuccess<MfaStatus>>('/api/v3/auth/mfa/confirm', { code }),

  mfaDisable: (password: string) =>
    api.post<ApiSuccess<MfaStatus>>('/api/v3/auth/mfa/disable', { password }),

  requestPasswordReset: (email: string) =>
    api.post<ApiSuccess<PasswordResetRequestResult>>('/api/v3/auth/password-reset/request', { email }),

  confirmPasswordReset: (token: string, newPassword: string) =>
    api.post<ApiSuccess<{ reset: boolean }>>('/api/v3/auth/password-reset/confirm', {
      token,
      new_password: newPassword,
    }),
};

/** The backend password policy (documented in the repo's password-reset card):
 *  min 12 chars with upper, lower, digit and special. Mirrored client-side so
 *  the admin gets instant feedback; the backend re-validates regardless. */
export function validatePassword(pw: string): string | null {
  if (pw.length < 12) return 'At least 12 characters';
  if (!/[A-Z]/.test(pw)) return 'At least one uppercase letter';
  if (!/[a-z]/.test(pw)) return 'At least one lowercase letter';
  if (!/[0-9]/.test(pw)) return 'At least one digit';
  if (!/[^A-Za-z0-9]/.test(pw)) return 'At least one special character';
  return null;
}
