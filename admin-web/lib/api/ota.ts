// =============================================================================
// SHE V3 Admin — OTA API (firmware rollout batches) (local-first kit)
// =============================================================================
// The backend's whole §9 OTA workflow had UI only in the mobile app — and the
// mobile screen's own failure copy tells admins to "start a new rollout from
// the admin console", which did not exist. This module types the eight
// endpoints the repo already ships (OtaController):
//
//   POST   /api/v3/homes/{homeId}/ota/batches       create batch (home OWNER)
//   GET    /api/v3/homes/{homeId}/ota/batches       list batches  (MEMBER)
//   GET    /api/v3/ota/batches/{batchId}            batch detail  (MEMBER)
//   GET    /api/v3/ota/batches/{batchId}/approvals  per-node rows (MEMBER)
//   POST   /api/v3/ota/batches/{batchId}/start      start rollout (ADMIN)
//   POST   /api/v3/ota/batches/{batchId}/abort      abort rollout (OWNER)
//   POST   /api/v3/ota/approvals/{approvalId}/approve
//   POST   /api/v3/ota/approvals/{approvalId}/decline
//
// Home discovery follows the repo's own model: GET /api/v3/homes returns the
// homes the caller is an active MEMBER of (HomeServiceImpl.list — deliberately
// not tenant-wide). requireHomeAccess passes TENANT_ADMIN/SUPER_ADMIN on any
// home in scope without membership, so actions work from the console once a
// home is known; the picker simply lists member homes.
//
// Status vocabulary (OtaService + OtaRollupService, verified):
//   batch:     DRAFT → ROLLING → COMPLETED | FAILED   | ABORTED
//   approval:  PENDING | APPROVED | DECLINED | IN_PROGRESS
//              | COMPLETED | FAILED | ROLLED_BACK
//   deployment: DOWNLOADING | VERIFYING | WRITING | REBOOTING
//              | HEALTH_CHECK | COMMITTED
// =============================================================================

import { api } from './client';
import type { ApiSuccess } from '@/lib/types';

export interface HomeRef {
  id: string;
  name: string;
  address: string | null;
  latitude: number | null;
  longitude: number | null;
  owner_user_id: string;
  created_at: string;
}

/** OtaDtos.BatchResponse — exact wire shape. */
export interface OtaBatch {
  id: string;
  firmware_version: string;
  target_sku: string;
  status: 'DRAFT' | 'ROLLING' | 'COMPLETED' | 'FAILED' | 'ABORTED';
  rollout_percent: number;
  auto_approve: boolean;
  created_at: string;
  approval_count: number;
}

/** OtaDtos.ApprovalResponse — exact wire shape (progress 0-100). */
export interface OtaApproval {
  id: string;
  batch_id: string;
  node_id: string;
  status: 'PENDING' | 'APPROVED' | 'DECLINED' | 'IN_PROGRESS' | 'COMPLETED' | 'FAILED' | 'ROLLED_BACK';
  deployment_status: 'DOWNLOADING' | 'VERIFYING' | 'WRITING' | 'REBOOTING' | 'HEALTH_CHECK' | 'COMMITTED' | null;
  progress: number;
  last_error: string | null;
}

/** OtaDtos.BatchActionResponse (start/abort). */
export interface OtaBatchAction {
  id: string;
  status: string;
  affected_nodes: number;
}

/** OtaDtos.CreateBatchRequest — validation mirrors the bean constraints. */
export interface CreateBatchInput {
  firmware_version: string;   // ≤ 50 chars, required
  firmware_url: string;       // required (https URL to the signed image)
  firmware_checksum: string;  // ≤ 64 chars (sha256 hex), required
  signature_ed25519: string;  // required — the firmware's detached signature
  target_sku: string;         // ≤ 20 chars: SHE-R4 | SHE-R8 | SHE-R16 | SHE-R24
  rollout_percent?: number;   // 0-100, default 100
  auto_approve?: boolean;     // default false
}

export const otaApi = {
  homes: () =>
    api.get<ApiSuccess<HomeRef[]>>('/api/v3/homes'),

  listBatches: (homeId: string) =>
    api.get<ApiSuccess<OtaBatch[]>>(`/api/v3/homes/${homeId}/ota/batches`),

  createBatch: (homeId: string, input: CreateBatchInput) =>
    api.post<ApiSuccess<OtaBatch>>(`/api/v3/homes/${homeId}/ota/batches`, input),

  getBatch: (batchId: string) =>
    api.get<ApiSuccess<OtaBatch>>(`/api/v3/ota/batches/${batchId}`),

  listApprovals: (batchId: string) =>
    api.get<ApiSuccess<OtaApproval[]>>(`/api/v3/ota/batches/${batchId}/approvals`),

  startBatch: (batchId: string) =>
    api.post<ApiSuccess<OtaBatchAction>>(`/api/v3/ota/batches/${batchId}/start`, {}),

  abortBatch: (batchId: string) =>
    api.post<ApiSuccess<OtaBatchAction>>(`/api/v3/ota/batches/${batchId}/abort`, {}),

  approve: (approvalId: string) =>
    api.post<ApiSuccess<OtaApproval>>(`/api/v3/ota/approvals/${approvalId}/approve`, {}),

  decline: (approvalId: string) =>
    api.post<ApiSuccess<OtaApproval>>(`/api/v3/ota/approvals/${approvalId}/decline`, {}),
};

const SKU_RE = /^SHE-R(4|8|16|24)$/;
const SHA256_RE = /^[0-9a-fA-F]{64}$/;

/** Client-side mirror of CreateBatchRequest's bean validation. The backend
 *  re-validates regardless; this gives instant feedback. */
export function validateBatchInput(b: CreateBatchInput): string | null {
  if (!b.firmware_version.trim()) return 'Firmware version is required';
  if (b.firmware_version.length > 50) return 'Firmware version: max 50 characters';
  if (!b.firmware_url.trim()) return 'Firmware URL is required';
  if (!b.firmware_url.startsWith('https://')) return 'Firmware URL must be https://';
  if (!b.firmware_checksum.trim()) return 'Checksum is required';
  if (!SHA256_RE.test(b.firmware_checksum)) return 'Checksum must be 64 hex characters (sha256)';
  if (b.firmware_checksum.length > 64) return 'Checksum: max 64 characters';
  if (!b.signature_ed25519.trim()) return 'Ed25519 signature is required';
  if (!SKU_RE.test(b.target_sku)) return 'Target SKU must be SHE-R4, SHE-R8, SHE-R16 or SHE-R24';
  if (b.rollout_percent !== undefined && (b.rollout_percent < 0 || b.rollout_percent > 100)) {
    return 'Rollout percent must be 0-100';
  }
  return null;
}
