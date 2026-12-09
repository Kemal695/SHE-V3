// =============================================================================
// SHE V3 Admin — Plans API
// =============================================================================
// The plan catalogue management layer (2026-12-10): how an offering is changed
// without a migration file. The flow mirrors the schema's append-only rule:
//
//   draft   POST   /api/admin/plans/{planId}/versions        (clones newest)
//   edit    PUT    /api/admin/plans/{planId}/versions/{v}    (drafts only)
//   publish POST   /api/admin/plans/{planId}/versions/{v}/publish
//   apply   POST   /api/admin/plans/{planId}/versions/{v}/apply   (move subscribers)
//
// Publishing never touches existing subscribers — they stay pinned to their
// version until renewal re-pins them. "Apply" is the explicit migration step
// (what V47 did for Free v2 by hand), and a BREAKING version needs
// confirmBreaking because grandfathering is the safe default.
//
// Giveaways (promotions page) deliberately do NOT appear here: a campaign is
// a per-key bonus on top of the plan, never a second plan. This page is the
// only place the plan baseline itself changes.
// =============================================================================

import { api } from './client';
import type { ApiSuccess } from '@/lib/types';
import type { EntitlementScalar } from './entitlements';

// ---- Types -------------------------------------------------------------------

export type PlanStatus = 'DRAFT' | 'ACTIVE' | 'DEPRECATED';
export type ChangeType = 'ADDITIVE' | 'BREAKING';

/** One row of GET /api/admin/plans — a plan × version pair (history included). */
export interface PlanVersionRow {
  id: string;                      // plan id, e.g. 'plan_premium'
  tier: string;
  name: string;
  status: PlanStatus;              // the PLAN's sellable status, not the version's
  customPricing: boolean;
  legacyPlan: string | null;
  version: number;
  changeType: ChangeType;
  priceEtb: number | null;
  priceEtbAnnual: number | null;
  published: boolean;
  publishedAt: string | null;
  entitlementCount: number;
  /** Subscribers on this plan (all versions), for the plan card. */
  subscribers: number;
}

/** Full detail of one version — what the editor loads. */
export interface PlanVersionDetail {
  planId: string;
  planName: string;
  planStatus: PlanStatus;
  customPricing: boolean;
  legacyPlan: string | null;
  version: number;
  changeType: ChangeType;
  changelog: string;
  entitlements: Record<string, EntitlementScalar>;
  priceEtb: number | null;
  priceEtbAnnual: number | null;
  published: boolean;
  publishedAt: string | null;
  subscribersOnThisVersion: number;
}

/** Impact preview for Apply: who sits on which version. */
export interface SubscribersByStatus {
  version: number;
  status: string;
  count: number;
}

export interface PlanSubscribers {
  planId: string;
  legacyPlan: string | null;
  total: number;
  byVersion: SubscribersByStatus[];
}

export interface CreateVersionBody {
  changeType: ChangeType;
  changelog?: string;
  /** Omit to clone the newest version's entitlements. */
  entitlements?: Record<string, EntitlementScalar>;
  priceEtb?: number | null;
  priceEtbAnnual?: number | null;
}

/** Every field optional — only what the request carries is updated. */
export interface UpdateVersionBody {
  changeType?: ChangeType;
  changelog?: string;
  entitlements?: Record<string, EntitlementScalar>;
  priceEtb?: number | null;
  priceEtbAnnual?: number | null;
}

export interface PublishResult {
  planId: string;
  version: number;
  priceEtb: number | null;
  priceEtbAnnual: number | null;
  published: boolean;
}

export interface ApplyResult {
  planId: string;
  version: number;
  migrated: number;
}

// ---- API -----------------------------------------------------------------------

export const plansApi = {
  /** Plan catalogue with full version history (one row per version). */
  list: () =>
    api.get<ApiSuccess<PlanVersionRow[]>>('/api/admin/plans'),

  version: (planId: string, version: number) =>
    api.get<ApiSuccess<PlanVersionDetail>>(
      `/api/admin/plans/${planId}/versions/${version}`),

  subscribers: (planId: string) =>
    api.get<ApiSuccess<PlanSubscribers>>(`/api/admin/plans/${planId}/subscribers`),

  createVersion: (planId: string, body: CreateVersionBody) =>
    api.post<ApiSuccess<PlanVersionDetail>>(
      `/api/admin/plans/${planId}/versions`, body),

  /** Drafts only — published history is immutable (the backend answers 409). */
  updateVersion: (planId: string, version: number, body: UpdateVersionBody) =>
    api.put<ApiSuccess<PlanVersionDetail>>(
      `/api/admin/plans/${planId}/versions/${version}`, body),

  deleteVersion: (planId: string, version: number) =>
    api.delete<ApiSuccess<{ planId: string; version: number; deleted: boolean }>>(
      `/api/admin/plans/${planId}/versions/${version}`),

  publishVersion: (planId: string, version: number,
                   body: { priceEtb?: number | null; priceEtbAnnual?: number | null } = {}) =>
    api.post<ApiSuccess<PublishResult>>(
      `/api/admin/plans/${planId}/versions/${version}/publish`, body),

  /** Move subscribers pinned to older versions onto this one. */
  applyVersion: (planId: string, version: number, confirmBreaking = false) =>
    api.post<ApiSuccess<ApplyResult>>(
      `/api/admin/plans/${planId}/versions/${version}/apply`, { confirmBreaking }),

  /** Stop selling the plan — existing subscribers keep their entitlements. */
  deprecate: (planId: string) =>
    api.post<ApiSuccess<{ planId: string; status: PlanStatus }>>(
      `/api/admin/plans/${planId}/deprecate`, {}),

  restore: (planId: string) =>
    api.post<ApiSuccess<{ planId: string; status: PlanStatus }>>(
      `/api/admin/plans/${planId}/restore`, {}),
};

// ---- Helpers -------------------------------------------------------------------

export const CHANGE_TYPE_HINT: Record<ChangeType, string> = {
  ADDITIVE: 'Only adds or improves benefits — safe for everyone',
  BREAKING: 'Removes or reduces something — existing subscribers are grandfathered until they are migrated',
};

/**
 * True when version `candidate` takes something away compared to `base` —
 * used to warn the operator BEFORE publishing, because the backend's
 * change_type is a declaration, not a computation.
 */
export function reducesAnything(
  base: Record<string, EntitlementScalar>,
  candidate: Record<string, EntitlementScalar>,
): string[] {
  const reduced: string[] = [];
  for (const [key, before] of Object.entries(base)) {
    const after = candidate[key];
    if (after === undefined) {
      reduced.push(`${key} removed`);
      continue;
    }
    if (typeof before === 'number' && typeof after === 'number') {
      if (before !== -1 && (after === -1 || after > before)) continue; // grew
      if (before === -1 && after !== -1) reduced.push(`${key} ${before} → ${after}`);
      else if (before !== -1 && after < before) reduced.push(`${key} ${before} → ${after}`);
    } else if (before === true && after === false) {
      reduced.push(`${key} on → off`);
    }
  }
  return reduced;
}
