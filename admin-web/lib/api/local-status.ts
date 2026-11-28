// =============================================================================
// SHE V3 Admin — Local status API (local-first kit, P2-6)
// =============================================================================
// One endpoint answers, for ONE board: is its clock trustworthy, how old is
// its certificate, when did its offline config last reach the cloud ("backup
// age"), and how healthy is its storage.
//
//   GET /api/v3/nodes/{nodeId}/local-status
//
// The backend (kit B7) JOINS three real sources — never an inference:
//   report  the board's own self-assessment (node_local_status, written from
//           the `local-status` MQTT direction, firmware kit P9)
//   cert    device certificate age (device_certs — the same row the Security
//           tab shows, with age_days/days_left computed server-side)
//   mirror  per-store "backup age" (device_local_store.reported_at)
//
// report === null means the firmware predates kit P9 — the UI must show an
// explicit "no report yet" state, never zeros.
//
// AUTH: /api/v3/** is `anyRequest().authenticated()`; a TENANT_ADMIN JWT
// reaches this endpoint and RLS scopes the rows to the caller's tenant.
// =============================================================================

import { api } from './client';
import type { ApiSuccess } from '@/lib/types';

// ---- Types -------------------------------------------------------------------

/** Clock health, as measured by the board itself.
 *  source: 'sntp' = real time · 'rtc' = battery-backed DS3231 in charge —
 *  exact, it ticked through the outage (kit pass 6) · 'restored' = coarse
 *  NVS restore in charge (stale by the power-off interval) · 'none' = still
 *  1970 — every time-gated consumer, schedules included, is paused. */
export interface LocalStatusClock {
  source: 'sntp' | 'rtc' | 'restored' | 'none';
  /** True when a DS3231 answered on the bus (kit pass 6). source 'restored'
 *  WITH rtc_present = the coin cell died and the chip honestly refused. */
  rtc_present?: boolean;
  /** Seconds since the SNTP correction (absent = never synced this boot). */
  sync_age_s?: number;
  /** How stale the NVS restore turned out to be, measured once at the SNTP
   *  correction = the power-off duration (absent = not measurable). */
  restore_drift_s?: number;
}

/** Offline store counts, straight from the board's own stores. */
export interface LocalStatusStores {
  schedules?: { count: number };
  scenes?: { count: number };
  rules?: { count: number };
}

/** The board's verbatim self-assessment payload (firmware P9). */
export interface LocalStatusReport {
  clock: LocalStatusClock;
  stores?: LocalStatusStores;
  nvs?: { free_entries: number; total_entries: number };
  uptime_s?: number;
  free_heap_bytes?: number;
  ts?: number;
}

/** Device certificate age — nullable fields mirror the backend's HashMap. */
export interface LocalStatusCert {
  cn: string | null;
  serial: string | null;
  status: string | null;
  issued_at: string | null;
  expires_at: string | null;
  age_days: number | null;
  days_left: number | null;
}

/** "Backup age" for one device-local store kind. */
export interface LocalStatusMirrorEntry {
  kind: 'schedules' | 'scenes' | 'rules';
  reported_at: string;
  age_s: number;
}

export interface LocalStatus {
  node: {
    online: boolean;
    last_seen_at: string | null;
    firmware_version: string | null;
    sku: string | null;
  };
  report: { payload: LocalStatusReport; reported_at: string } | null;
  cert: LocalStatusCert | null;
  mirror: LocalStatusMirrorEntry[];
}

// ---- Client -------------------------------------------------------------------

export const localStatusApi = {
  /** The joined local-status view for one board. */
  get: (nodeId: string) =>
    api.get<ApiSuccess<LocalStatus>>(`/api/v3/nodes/${nodeId}/local-status`),
};

// ---- Formatting helpers (pure, testable) ---------------------------------------

/** "2 h 30 m" / "3 d 4 h" from a second count — for ages the backend sends
 *  as age_s and for uptime. */
export function formatDurationSec(sec: number): string {
  if (!Number.isFinite(sec) || sec < 0) return '—';
  const s = Math.floor(sec);
  if (s < 60) return `${s} s`;
  const m = Math.floor(s / 60);
  if (m < 60) return `${m} min`;
  const h = Math.floor(m / 60);
  if (h < 48) return `${h} h ${m % 60} m`;
  const d = Math.floor(h / 24);
  return `${d} d ${h % 24} h`;
}

/** Cert-expiry tone for the UI kit's Badge variants: error when inside 30
 *  days (or past — expired means negative days_left), warning inside 90,
 *  success otherwise. Matches BadgeVariant in lib/components/ui. */
export function certTone(daysLeft: number | null): 'success' | 'warning' | 'error' | 'neutral' {
  if (daysLeft === null || !Number.isFinite(daysLeft)) return 'neutral';
  if (daysLeft < 30) return 'error';
  if (daysLeft < 90) return 'warning';
  return 'success';
}
