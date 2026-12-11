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
  /** Active grants beyond the plan: support overrides + campaign giveaways, per key. */
  grants?: GrantRow[];
  /** Which plan this customer is on (same block the mobile plan card reads). */
  plan?: PlanSnapshot;
  evaluatedAt: string;
  warnings: string[];
}

/** The customer's plan, as the admin snapshot reports it. */
export interface PlanSnapshot {
  id: string;
  tier: string;
  name: string;
  legacyPlan?: string | null;
  source?: string | null;
  status?: string | null;
  periodEnd?: string | null;
  graceUntil?: string | null;
  priceEtb?: number | string | null;
  priceEtbAnnual?: number | string | null;
  effectiveTier: string;
  isFree?: boolean;
}

/** One benefit currently lifting/restricting a customer beyond their plan. */
export interface GrantRow {
  source: 'OVERRIDE' | 'CAMPAIGN';
  key: string;
  operation: OverrideOperation | null;
  value: EntitlementScalar | null;
  grantedAt: string | null;
  expiresAt: string | null;
  reason: string | null;
  /** Campaign name when source === 'CAMPAIGN'. */
  name: string | null;
}

// ---- Campaigns (giveaway layer, 2026-12-05) ----------------------------------

export type CampaignStatus = 'DRAFT' | 'ACTIVE' | 'ENDED' | 'CANCELED';

export type CampaignType =
  | 'HOLIDAY' | 'BIRTHDAY' | 'SIGNUP' | 'REFERRAL' | 'LOYALTY'
  | 'COMPENSATION' | 'BETA' | 'TENANT_EXCLUSIVE';

export interface Campaign {
  id: string;
  name: string;
  type: CampaignType;
  segmentPlans: string[];
  entitlementPackage: Record<string, EntitlementScalar>;
  durationDays: number;
  startsAt: string;
  endsAt: string;
  exclusive: boolean;
  status: CampaignStatus;
  createdAt: string;
}

export interface CampaignEnrollment {
  id: string;
  campaignId: string;
  customerUserId: string;
  grantedAt: string;
  expiresAt: string;
  packageSnapshot: Record<string, EntitlementScalar>;
  source: 'AUTO' | 'MANUAL' | 'CODE';
  status: 'ACTIVE' | 'EXPIRED' | 'CANCELED';
}

export interface CreateCampaignBody {
  name: string;
  type: CampaignType;
  segmentPlans: string[];
  entitlementPackage: Record<string, EntitlementScalar>;
  durationDays: number;
  startsAt: string;
  endsAt: string;
  exclusive?: boolean;
  status?: 'DRAFT' | 'ACTIVE';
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

// ---- Campaigns API ------------------------------------------------------------

export const campaignsApi = {
  list: (status?: CampaignStatus | '') => {
    const qs = status ? `?status=${status}` : '';
    return api.get<ApiSuccess<Campaign[]>>(`/api/admin/campaigns${qs}`);
  },

  create: (body: CreateCampaignBody) =>
    api.post<ApiSuccess<Campaign>>('/api/admin/campaigns', body),

  activate: (id: string) =>
    api.post<ApiSuccess<Campaign>>(`/api/admin/campaigns/${id}/activate`, {}),

  end: (id: string) =>
    api.post<ApiSuccess<Campaign>>(`/api/admin/campaigns/${id}/end`, {}),

  cancel: (id: string) =>
    api.post<ApiSuccess<Campaign>>(`/api/admin/campaigns/${id}/cancel`, {}),

  enrollments: (id: string) =>
    api.get<ApiSuccess<CampaignEnrollment[]>>(`/api/admin/campaigns/${id}/enrollments`),

  /** Idempotent: an active enrollment is returned untouched on retry. */
  enroll: (id: string, customerId: string) =>
    api.post<ApiSuccess<CampaignEnrollment>>(`/api/admin/campaigns/${id}/enrollments`, { customerId }),

  cancelEnrollment: (id: string, customerId: string) =>
    api.delete<ApiSuccess<CampaignEnrollment>>(`/api/admin/campaigns/${id}/enrollments/${customerId}`),
};

// ---- Quota conformance (V53, 2026-12-06) --------------------------------------

export type QuotaKeyState = 'WITHIN' | 'GRACE' | 'ENFORCED';

export interface QuotaResource {
  id: string;
  name: string;
  locked: boolean;
  keeper: boolean;
}

export interface QuotaKeyStatus {
  key: string;
  resourceType: 'device' | 'scene' | 'automation' | 'home' | 'member';
  limit: number | null;          // null = unlimited / not capped
  total: number;
  active: number;
  locked: number;
  state: QuotaKeyState;
  overSince: string | null;
  graceUntil: string | null;
  overBy: number;
  resources: QuotaResource[];
}

export interface QuotaSnapshot {
  mode: 'off' | 'shadow' | 'enforce';
  graceDays: number;
  overLimit: boolean;
  keys: QuotaKeyStatus[];
}

export interface SweepOutcome {
  key: string;
  state: QuotaKeyState;
  lockedNow: number;
  released: number;
}

const quotaApi = {
  /** Live conformance status for one customer — the same view their app shows. */
  customer: (customerId: string) =>
    api.get<QuotaSnapshot>(`/api/admin/customers/${customerId}/quota`),

  /** Run the sweep for one customer now (nightly job does this at 03:30 UTC). */
  sweep: (customerId: string) =>
    api.post<{ outcomes: SweepOutcome[]; quota: QuotaSnapshot }>(
      `/api/admin/customers/${customerId}/quota/sweep`, {}),

  /**
   * Support lever: release every lock for one key. If the customer is still
   * over quota the next sweep stamps a FRESH grace window — this grants them
   * another window, it never disables conformance.
   */
  release: (customerId: string, key: string) =>
    api.delete<ApiSuccess<QuotaKeyStatus>>(
      `/api/admin/customers/${customerId}/quota/locks/${encodeURIComponent(key)}`),
};

export { quotaApi };

/** Human labels for the five countable keys the sweep reconciles. */
export const QUOTA_KEY_LABELS: Record<string, string> = {
  'devices.total': 'Devices',
  'scenes.max_scenes': 'Scenes',
  'automations.max_rules': 'Automations',
  'members.max_members': 'Home members',
  'homes.max_homes': 'Homes',
};

// ---- Helpers -----------------------------------------------------------------

/** Operations that take no value — the form hides the value input for these. */
export const VALUELESS_OPERATIONS: OverrideOperation[] = ['ENABLE', 'DISABLE', 'SET_UNLIMITED'];

/** Numeric-only operations, so the form can reject them on boolean keys up front. */
export const NUMERIC_OPERATIONS: OverrideOperation[] = ['INCREASE', 'DECREASE', 'SET_UNLIMITED'];

/**
 * Features that are USELESS without a quota beside them.
 *
 * `voice.custom_commands` is a gate, but `voice.max_custom_commands` is the
 * allowance. Granting the gate while the allowance stays 0 produces a feature
 * that is "enabled" and cannot be used — the console would report success and
 * the customer would see nothing. Found by an operator doing exactly that on
 * 2026-11-29: the override read `yes / Override` next to `max_custom_commands 0`.
 *
 * Keep this list to pairs the product actually couples; a wrong entry here would
 * nag about combinations that are fine.
 */
const PAIRED_QUOTA: Record<string, string> = {
  'voice.custom_commands': 'voice.max_custom_commands',
};

/**
 * True when granting `key` would leave a dependent quota at zero, i.e. the
 * feature would be switched on and still unusable.
 */
export function quotaBlocksFeature(
  key: string,
  effective: Record<string, EntitlementScalar>,
): { quotaKey: string; quotaValue: number } | null {
  const quotaKey = PAIRED_QUOTA[key];
  if (!quotaKey) return null;
  const raw = effective[quotaKey];
  if (typeof raw !== 'number') return null;      // not evaluated / not in plan
  if (raw === -1 || raw > 0) return null;        // unlimited or has allowance
  return { quotaKey, quotaValue: raw };
}

/**
 * Operations the backend treats as high-impact (D-22): it will refuse without a
 * second approver, so the form warns before submitting rather than after.
 */
export function needsApproval(op: OverrideOperation, scopeType: 'CUSTOMER' | 'TENANT', priority: number) {
  return op === 'SET_UNLIMITED' || priority >= 500 || scopeType === 'TENANT';
}
