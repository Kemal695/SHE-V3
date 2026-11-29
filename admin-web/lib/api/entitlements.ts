// =============================================================================
// SHE V3 Admin — Entitlements API
// =============================================================================
// The console's window into the entitlement system (V46 + et.she.v3.entitlement).
//
//   GET    /api/admin/entitlement-catalog
//   GET    /api/admin/entitlement-overrides?scopeId=&status=&key=
//   POST   /api/admin/entitlement-overrides
//   DELETE /api/admin/entitlement-overrides/{id}
//   GET    /api/admin/customers/{id}/entitlements
//
// The catalog endpoint exists so this file never hardcodes a key list. If the
// backend adds a key, the picker gains it — no frontend release.
//
// `lineage` is the part that makes the screen worth having: for every key it says
// whether the value came from the plan, the Free fallback, a support override or
// a campaign, and for an override it carries the reason and the admin who set it.
// =============================================================================

import { api } from './client';
import type { ApiSuccess } from '@/lib/types';

// ---- Types -------------------------------------------------------------------

export type EntitlementScalar = number | boolean;

export type LineageSource = 'PLAN' | 'FREE_FALLBACK' | 'OVERRIDE' | 'CAMPAIGN';

export interface CatalogKey {
  key: string;
  type: 'NUMBER' | 'BOOLEAN';
  category: string;
  description: string;
}

export type OverrideStatus = 'ACTIVE' | 'EXPIRED' | 'CANCELED' | 'SUPERSEDED';

export type OverrideOperation =
  | 'ENABLE' | 'DISABLE' | 'REPLACE' | 'INCREASE' | 'DECREASE'
  | 'SET_UNLIMITED' | 'TEMPORARY_GRANT';

export interface OverrideRow {
  id: string;
  scopeType: 'CUSTOMER' | 'TENANT';
  scopeId: string;
  entitlementKey: string;
  operation: OverrideOperation;
  value: EntitlementScalar | null;
  priority: number;
  startsAt: string;
  expiresAt: string | null;
  status: OverrideStatus;
  reason: string;
  createdBy: string | null;
  approvedBy: string | null;
  supersededBy: string | null;
  createdAt: string;
}

export interface KeyLineage {
  value: EntitlementScalar | null;
  source: LineageSource;
  sourceId: string | null;
  reason: string | null;
  setBy: string | null;
}

export interface EntitlementSnapshot {
  customerId: string;
  effective: Record<string, EntitlementScalar>;
  lineage: Record<string, KeyLineage>;
  evaluatedAt: string;
  warnings: string[];
}

export interface CreateOverrideBody {
  scopeType: 'CUSTOMER' | 'TENANT';
  scopeId: string;
  entitlementKey: string;
  operation: OverrideOperation;
  value?: EntitlementScalar | null;
  priority?: number;
  startsAt?: string;
  expiresAt?: string | null;
  reason: string;
  supersede?: boolean;
  approvedBy?: string | null;
}

export interface OverrideFilters {
  scopeId?: string;
  status?: OverrideStatus | '';
  key?: string;
}

// ---- API ---------------------------------------------------------------------

export const entitlementsApi = {
  catalog: () =>
    api.get<ApiSuccess<CatalogKey[]>>('/api/admin/entitlement-catalog'),

  listOverrides: (filters: OverrideFilters = {}) => {
    const qs = new URLSearchParams();
    if (filters.scopeId) qs.set('scopeId', filters.scopeId);
    if (filters.status) qs.set('status', filters.status);
    if (filters.key) qs.set('key', filters.key);
    const suffix = qs.toString() ? `?${qs}` : '';
    return api.get<ApiSuccess<OverrideRow[]>>(`/api/admin/entitlement-overrides${suffix}`);
  },

  createOverride: (body: CreateOverrideBody) =>
    api.post<ApiSuccess<OverrideRow>>('/api/admin/entitlement-overrides', body),

  /** Cancels — never deletes. The row stays for the audit trail. */
  cancelOverride: (id: string) =>
    api.delete<ApiSuccess<OverrideRow>>(`/api/admin/entitlement-overrides/${id}`),

  customer: (customerId: string) =>
    api.get<EntitlementSnapshot>(`/api/admin/customers/${customerId}/entitlements`),
};

// ---- Helpers -----------------------------------------------------------------

/** Operations that take no value — the form hides the value input for these. */
export const VALUELESS_OPERATIONS: OverrideOperation[] = ['ENABLE', 'DISABLE', 'SET_UNLIMITED'];

/** Numeric-only operations, so the form can reject them on boolean keys up front. */
export const NUMERIC_OPERATIONS: OverrideOperation[] = ['INCREASE', 'DECREASE', 'SET_UNLIMITED'];

/**
 * Operations the backend treats as high-impact (D-22): it will refuse without a
 * second approver, so the form warns before submitting rather than after.
 */
export function needsApproval(op: OverrideOperation, scopeType: 'CUSTOMER' | 'TENANT', priority: number) {
  return op === 'SET_UNLIMITED' || priority >= 500 || scopeType === 'TENANT';
}
