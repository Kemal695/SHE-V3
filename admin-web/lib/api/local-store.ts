// =============================================================================
// SHE V3 Admin — Device-local store API (local-first kit)
// =============================================================================
// The cloud MIRROR of what each board runs OFFLINE: its own schedules, scenes
// and automation rules (device_local_store, written by the MQTT ingestion path
// the backend kit adds; see backend/DeviceLocalStoreController.java).
//
//   GET /api/v3/nodes/{nodeId}/local-store           → all kinds
//   GET /api/v3/nodes/{nodeId}/local-store/{kind}    → one kind
//   PUT /api/v3/nodes/{nodeId}/local-store/{kind}    → reconcile after LAN edits
//
// kind ∈ {schedules, scenes, rules}.
//
// PAYLOAD SHAPES (exactly what the firmware reports — do not "fix" field names):
//   schedules  {"count":N,"entries":[{"i","h","m","mask","relay","act","lf"?}]}
//              Short keys are the repo's own mqtt_publish_schedules() contract
//              (she_mqtt.c:1111-1123); the app's reconcile PUT uses the same
//              shape, so both writers produce identical rows.
//   scenes     {"scenes":[{"index","name","actions":[{"relay","on"}]}]}
//   rules      {"rules":[{"index","name","trigger":{…},"action":{…}}]}
//
// AUTH: /api/v3/** is `anyRequest().authenticated()` in SecurityConfig — a
// TENANT_ADMIN JWT reaches these endpoints, and RLS scopes rows to the admin's
// own tenant (same isolation as the app users).
//
// The pages built on this module are READ-ONLY on purpose: the device is the
// source of truth for its local stores. `put` exists because it is the same
// endpoint the app's reconcile path (mobile/local_store_sync.dart) calls —
// useful for support tooling — but the admin UI never writes here.
// =============================================================================

import { api } from './client';
import type { ApiSuccess } from '@/lib/types';

// ---- Types -------------------------------------------------------------------

export type LocalStoreKind = 'schedules' | 'scenes' | 'rules';

/** One device-local schedule slot, as reported by the board.
 *  Short keys match the firmware contract (i=slot, h/m=time, mask=day bitmask
 *  bit0=Sun…bit6=Sat, 0=one-shot, 127=every day; act 1=on 0=off; lf = the
 *  board's internal last-fired minute key — opaque to the cloud). */
export interface LocalScheduleEntry {
  i: number;
  h: number;
  m: number;
  mask: number;
  relay: number;
  act: number;
  lf?: number;
}

export interface LocalSchedulesPayload {
  count: number;
  entries: LocalScheduleEntry[];
}

export interface LocalSceneAction {
  relay: number;
  on: boolean;
}

export interface LocalScene {
  index: number;
  name: string;
  actions: LocalSceneAction[];
}

export interface LocalScenesPayload {
  scenes: LocalScene[];
}

/** Rule trigger. `type: 'input'` watches an AC-feedback line (a wall switch or
 *  the load itself) on the given relay CHANNEL; `type: 'sensor'` compares a
 *  reading (sensor_kind: 1=temp °C, 2=humidity %, 3=soil %, 4=CO ppm, 5=CO2
 *  ppm) against a threshold with a hysteresis dead-band. */
export interface LocalRuleTrigger {
  type: 'input' | 'sensor';
  input_channel?: number;
  input_level?: boolean;
  sensor_kind?: number;
  comparator?: 'above' | 'below';
  threshold?: number;
  hysteresis?: number;
}

/** Rule action: drive one relay channel to an absolute state, or apply a
 *  stored device-local scene by slot index. */
export interface LocalRuleAction {
  type: 'relay' | 'scene';
  relay?: number;
  on?: boolean;
  scene_index?: number;
}

export interface LocalRule {
  index: number;
  name: string;
  trigger: LocalRuleTrigger;
  action: LocalRuleAction;
}

export interface LocalRulesPayload {
  rules: LocalRule[];
}

export type LocalStorePayload =
  | LocalSchedulesPayload
  | LocalScenesPayload
  | LocalRulesPayload;

/** One mirror row: what the board holds for `kind`, and when the cloud last
 *  heard it (device MQTT report on change + reconnect, or the app's reconcile
 *  PUT — either way the board is the authority). */
export interface LocalStoreEntry {
  kind: LocalStoreKind;
  payload: LocalStorePayload;
  reported_at: string;
}

// ---- API ---------------------------------------------------------------------

export const localStoreApi = {
  /** All kinds the board has ever reported. Rows appear only after the first
   *  report — an empty array is normal for a fresh board or pre-kit firmware. */
  list: (nodeId: string) =>
    api.get<ApiSuccess<LocalStoreEntry[]>>(`/api/v3/nodes/${nodeId}/local-store`),

  /** One kind. 404s when that kind was never reported — prefer list(). */
  get: (nodeId: string, kind: LocalStoreKind) =>
    api.get<ApiSuccess<LocalStoreEntry>>(`/api/v3/nodes/${nodeId}/local-store/${kind}`),

  /** Forward a board-confirmed state to the mirror (support tooling only —
   *  the admin UI does not use this; see file header). */
  put: (nodeId: string, kind: LocalStoreKind, payload: unknown) =>
    api.put<ApiSuccess<{ kind: string; stored: boolean }>>(
      `/api/v3/nodes/${nodeId}/local-store/${kind}`,
      payload
    ),
};

/** Type guard: is this mirror row the schedules shape? */
export function isSchedulesPayload(p: LocalStorePayload): p is LocalSchedulesPayload {
  return (p as LocalSchedulesPayload).entries !== undefined;
}

/** Type guard: is this mirror row the scenes shape? */
export function isScenesPayload(p: LocalStorePayload): p is LocalScenesPayload {
  return (p as LocalScenesPayload).scenes !== undefined;
}

/** Type guard: is this mirror row the rules shape? */
export function isRulesPayload(p: LocalStorePayload): p is LocalRulesPayload {
  return (p as LocalRulesPayload).rules !== undefined;
}
