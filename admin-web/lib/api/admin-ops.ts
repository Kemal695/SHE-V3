// =============================================================================
// SHE V3 Admin — Admin operations API (impersonation + tenant-scoped views)
// (local-first kit)
// =============================================================================
// Three backend surfaces that had NO console UI:
//
//   Impersonation (V3-ADMIN-PLATFORM §4.4):
//     POST   /api/admin/impersonate/{userId}  → 15-min JWT for the target user
//     DELETE /api/admin/impersonate           → audit-log the session end
//     The token is a SUPPORT instrument: use it to reproduce the user's API
//     view (their /auth/me, their nodes) with curl/Postman. It must NOT replace
//     the admin session in this console — ending impersonation requires the
//     ORIGINAL admin JWT (ImpersonationService.endImpersonation), and every
//     action is audit-logged with both IDs.
//
//   Per-tenant views (backend kit B6 — TenantScopedAdminController):
//     GET    /api/admin/tenants/{id}/audit-log      (already in the repo)
//     GET    /api/admin/tenants/{id}/billing        (kit B6 — SUPER_ADMIN)
//     GET    /api/admin/tenants/{id}/api-keys       (kit B6 — SUPER_ADMIN)
//     POST   /api/admin/tenants/{id}/api-keys       (kit B6 — SUPER_ADMIN)
//     DELETE /api/admin/tenants/{id}/api-keys/{keyId}
//     The repo's /api/admin/billing/* and /api/v3/tenant/api-keys are
//     CALLER-tenant scoped, so a SUPER_ADMIN viewing tenant X could never see
//     X's invoices or keys — these endpoints close that gap.
// =============================================================================

import { api } from './client';
import type { ApiSuccess, AuditLogEntry, ApiKey, ApiKeyWithSecret } from '@/lib/types';

// ---- Impersonation -------------------------------------------------------------

export interface ImpersonationSession {
  access_token: string;
  impersonated_email: string;
  expires_at: string;
  impersonated_by: string;
}

export const impersonationApi = {
  /** Returns a 15-minute JWT for the target user. RBAC: SUPER_ADMIN any tenant,
   *  TENANT_ADMIN own tenant only; chains are refused. */
  start: (userId: string) =>
    api.post<ApiSuccess<ImpersonationSession>>(`/api/admin/impersonate/${userId}`, {}),

  /** Marks the session ended in the audit log. Must be called with the admin's
   *  own JWT — which is why the console never swaps the active session. */
  end: () => api.delete<void>('/api/admin/impersonate'),
};

// ---- Per-tenant views -------------------------------------------------------------

export interface TenantInvoice {
  id: string;
  amount_etb: string;
  plan: string;
  status: string;
  created_at: string;
  paid_at: string;
  chapa_ref: string;
}

export interface TenantBilling {
  mrr_etb: string;
  outstanding_etb: string;
  total_payments: number;
  active_subscription: { plan: string; expires_at: string } | null;
  payments: TenantInvoice[];
}

export interface CreateApiKeyInput {
  name: string;
  scopes?: string[];
  expires_at?: string;
}

export const tenantAdminApi = {
  /** Repo endpoint (TenantController:79) — audit log filtered by tenant. */
  auditLog: (tenantId: string, page = 0, size = 50) =>
    api.get<ApiSuccess<AuditLogEntry[]> & { meta?: { total: number; has_more: boolean } }>(
      `/api/admin/tenants/${tenantId}/audit-log?page=${page}&size=${size}`
    ),

  /** Kit B6 — one round trip for the tenant billing tab. */
  billing: (tenantId: string) =>
    api.get<ApiSuccess<TenantBilling>>(`/api/admin/tenants/${tenantId}/billing`),

  /** Kit B6 — safe fields only (prefix, never the secret). */
  apiKeys: (tenantId: string) =>
    api.get<ApiSuccess<ApiKey[]>>(`/api/admin/tenants/${tenantId}/api-keys`),

  /** Kit B6 — the full key is returned ONCE (ApiKeyService contract). */
  createApiKey: (tenantId: string, input: CreateApiKeyInput) =>
    api.post<ApiSuccess<ApiKeyWithSecret>>(`/api/admin/tenants/${tenantId}/api-keys`, input),

  revokeApiKey: (tenantId: string, keyId: string) =>
    api.delete<void>(`/api/admin/tenants/${tenantId}/api-keys/${keyId}`),
};
