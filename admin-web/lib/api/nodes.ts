// =============================================================================
// SHE V3 Admin — Node operations API (control, commands, telemetry, OTA, cert)
// (local-first kit)
// =============================================================================
// The device-control surface the console never had (review finding M5). All
// endpoints already exist in the backend — this module types them:
//
//   GET   /api/v3/nodes/{id}/devices                       → DeviceResponse[]
//   GET   /api/v3/nodes/{id}/devices/{deviceId}/params     → ParamResponse[]
//   PUT   /api/v3/nodes/{id}/devices/{deviceId}/params     {"Power": true}
//   POST  /api/v3/nodes/{id}/commands                      {"cmd":"ping",...}
//   GET   /api/v3/nodes/{id}/telemetry?from&to&param&bucket
//   POST  /api/v3/nodes/{id}/ota                           {"version":"x"}
//   GET   /api/admin/devices/{id}/cert                     → cert info
//
// Command semantics (NodeController + firmware she_mqtt.c):
//   ping          device republishes its status — confirms it is listening
//   sync_time     re-run SNTP now
//   reboot        drops the MQTT connection, comes back in ~30 s
//   factory_reset erases NVS (schedules/scenes/rules/relay states) — 2-step UI
// Commands are fire-and-forget: 200 means QUEUED, not done. Relay state rides
// params (reported_value is the device-reported source of truth since V38).
// =============================================================================

import { api } from './client';
import type { ApiSuccess } from '@/lib/types';

// ---- Types (mirror NodeDtos.java exactly) -------------------------------------

export interface NodeDevice {
  id: string;
  device_name: string;
  device_type: string;
  display_name: string;
  channel_index: number | null;
  attributes: Record<string, unknown>;
  is_service: boolean;
}

export interface NodeParam {
  id: string;
  param_name: string;
  param_type: string;
  data_type: 'bool' | 'int' | 'float' | 'string';
  ui_hint: 'toggle' | 'slider' | 'segmented' | 'read_only' | string;
  properties: string[];          // ["read","write","persist"]
  last_value: unknown;
  reported_value: unknown;       // device-reported — source of truth (V38)
  last_reported_at: string | null;
  min_value: number | null;
  max_value: number | null;
}

export interface ParamAck {
  last_value: unknown;
  last_reported_at: string;
}

export type NodeCommand = 'ping' | 'sync_time' | 'reboot' | 'factory_reset';

export interface TelemetryPoint {
  time: string;
  param_name: string;
  value: number;
  unit: string;
}

export interface TelemetryResponse {
  nodeId: string;
  bucket: string;
  points: TelemetryPoint[];
}

export interface DeviceCert {
  cn: string;
  serial: string;
  fingerprint: string;
  status: string;
  issued_at: string | null;
  expires_at: string | null;
  revoked_at: string | null;
}

// ---- API ----------------------------------------------------------------------

export const nodeApi = {
  devices: (nodeId: string) =>
    api.get<ApiSuccess<NodeDevice[]>>(`/api/v3/nodes/${nodeId}/devices`),

  params: (nodeId: string, deviceId: string) =>
    api.get<ApiSuccess<NodeParam[]>>(`/api/v3/nodes/${nodeId}/devices/${deviceId}/params`),

  /** Flat body per the canonical contract: {"Power": true}. Values are acked
   *  asynchronously by the device — the response is "accepted", the proof is
   *  the next reported_value (params refresh every few seconds). */
  writeParams: (nodeId: string, deviceId: string, params: Record<string, unknown>) =>
    api.put<ApiSuccess<{ nodeId: string; deviceId: string; accepted: boolean }>>(
      `/api/v3/nodes/${nodeId}/devices/${deviceId}/params`,
      params
    ),

  command: (nodeId: string, cmd: NodeCommand, reason?: string) =>
    api.post<ApiSuccess<Record<string, unknown>>>(`/api/v3/nodes/${nodeId}/commands`, {
      cmd,
      ...(reason ? { reason } : {}),
    }),

  telemetry: (nodeId: string, opts: { from?: string; to?: string; param?: string; bucket?: string } = {}) => {
    const qs = new URLSearchParams();
    if (opts.from) qs.set('from', opts.from);
    if (opts.to) qs.set('to', opts.to);
    if (opts.param) qs.set('param', opts.param);
    if (opts.bucket) qs.set('bucket', opts.bucket);
    const q = qs.toString();
    return api.get<ApiSuccess<TelemetryResponse>>(
      `/api/v3/nodes/${nodeId}/telemetry${q ? `?${q}` : ''}`
    );
  },

  triggerOta: (nodeId: string, version: string) =>
    api.post<ApiSuccess<{ nodeId: string; version: string; status: string }>>(
      `/api/v3/nodes/${nodeId}/ota`,
      { version }
    ),

  cert: (nodeId: string) =>
    api.get<ApiSuccess<DeviceCert>>(`/api/admin/devices/${nodeId}/cert`),
};

// ---- Param helpers -------------------------------------------------------------

export function isWritable(p: NodeParam): boolean {
  return p.properties?.includes('write') ?? false;
}

/** The value to RENDER: device-reported first, the commanded mirror second. */
export function paramValue(p: NodeParam): unknown {
  return p.reported_value !== undefined && p.reported_value !== null
    ? p.reported_value
    : p.last_value;
}

export function boolValue(p: NodeParam): boolean {
  const v = paramValue(p);
  return v === true || v === 1 || v === 'true' || v === '1';
}

export function numericValue(p: NodeParam): number {
  const v = paramValue(p);
  const n = typeof v === 'number' ? v : Number(v);
  return Number.isFinite(n) ? n : 0;
}

/** The set of scopes the backend documents for API keys (V3-B2B-WHITELABEL §5);
 *  used by both the tenant API-keys tab and key creation. */
export const API_KEY_SCOPES = ['devices:read', 'devices:write', 'energy:read', 'users:read'] as const;
