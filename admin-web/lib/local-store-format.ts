// =============================================================================
// SHE V3 Admin — Device-local store display helpers (local-first kit)
// =============================================================================
// Pure formatting/decoding for the device_local_store mirror payloads. Kept
// separate from lib/api/local-store.ts so the transport module stays free of
// view concerns, and from lib/utils.ts so the kit adds no edit to an existing
// repo file.
//
// Every decoder here is defensive: the mirror is a passthrough JsonNode, and a
// board running pre-kit firmware (or a future firmware revision) can report a
// shape these helpers were not written for. Unknown values degrade to readable
// fallbacks, never crashes.
// =============================================================================

import type {
  LocalRuleAction,
  LocalRuleTrigger,
  LocalStoreEntry,
  LocalStoreKind,
  LocalStorePayload,
} from '@/lib/api/local-store';

// ---- Time --------------------------------------------------------------------

/** "just now" / "4 min ago" / "3 h ago" / "2 d ago" / "—". Client-only (uses
 *  Date.now), which is fine: these pages are 'use client' components. */
export function formatRelative(iso: string | null | undefined): string {
  if (!iso) return '—';
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return '—';
  const sec = Math.max(0, Math.floor((Date.now() - t) / 1000));
  if (sec < 60) return 'just now';
  const min = Math.floor(sec / 60);
  if (min < 60) return `${min} min ago`;
  const hr = Math.floor(min / 60);
  if (hr < 24) return `${hr} h ago`;
  const day = Math.floor(hr / 24);
  if (day < 30) return `${day} d ago`;
  return new Date(t).toLocaleDateString();
}

export type FreshnessTone = 'success' | 'warning' | 'neutral';

/** Fresh within 15 min (a board reporting on its 60 s heartbeat), stale within
 *  24 h, historical after that. An offline board legitimately shows a stale
 *  mirror — that is the whole local-first design, so 'neutral', not an error. */
export function freshnessTone(iso: string | null | undefined): FreshnessTone {
  if (!iso) return 'neutral';
  const t = Date.parse(iso);
  if (Number.isNaN(t)) return 'neutral';
  const hr = (Date.now() - t) / 3_600_000;
  if (hr < 0.25) return 'success';
  if (hr < 24) return 'warning';
  return 'neutral';
}

/** Tailwind text color class for a freshness tone. */
export function freshnessClass(tone: FreshnessTone): string {
  return tone === 'success'
    ? 'text-success'
    : tone === 'warning'
      ? 'text-warning'
      : 'text-text-secondary';
}

// ---- Schedules ---------------------------------------------------------------

const DAY_LABELS = ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'];

/** Decode the firmware day bitmask. bit0=Sun … bit6=Sat; 0 = one-shot (fires
 *  once, then self-disables); 0x7F = every day. Same convention as
 *  she_mqtt.c schedule_add and schedule_store.h. */
export function daysMaskLabel(mask: number): string {
  if (mask === 0) return 'One-shot';
  if (mask === 0x7f) return 'Every day';
  const days = DAY_LABELS.filter((_, bit) => (mask & (1 << bit)) !== 0);
  return days.length > 0 ? days.join(', ') : `mask 0x${mask.toString(16)}`;
}

/** "20:00" from hour/minute numbers (zero-padded, 24 h — the Ethiopian
 *  household convention the app uses). */
export function formatTime(h: number, m: number): string {
  return `${String(h).padStart(2, '0')}:${String(m).padStart(2, '0')}`;
}

// ---- Rules -------------------------------------------------------------------

/** Sensor kinds indexed exactly like the firmware's she_rule_trigger_t
 *  (local_rules.h): 1=temp C, 2=humidity %, 3=soil %, 4=CO ppm, 5=CO2 ppm. */
const SENSOR_KINDS: Record<number, string> = {
  1: 'Temperature',
  2: 'Humidity',
  3: 'Soil moisture',
  4: 'CO',
  5: 'CO2',
};

export function sensorKindName(kind: number | undefined): string {
  if (kind === undefined) return 'Sensor';
  return SENSOR_KINDS[kind] ?? `Sensor #${kind}`;
}

/** Human sentence for a rule trigger, e.g.
 *  "Wall switch / load on channel 0 turns ON"
 *  "Temperature above 30°C (±2)". */
export function describeTrigger(t: LocalRuleTrigger): string {
  if (t.type === 'input') {
    const level = t.input_level ? 'ON' : 'OFF';
    return `Wall switch / load on channel ${t.input_channel ?? '?'} turns ${level}`;
  }
  const cmp = t.comparator === 'below' ? 'below' : 'above';
  const unit = t.sensor_kind === 1 ? '°C' : t.sensor_kind === 2 || t.sensor_kind === 3 ? '%' : ' ppm';
  const hyst = t.hysteresis ? ` (±${t.hysteresis})` : '';
  return `${sensorKindName(t.sensor_kind)} ${cmp} ${t.threshold ?? '?'}${unit}${hyst}`;
}

/** Human sentence for a rule action, resolving scene slot indexes to names
 *  when the scenes payload is available. */
export function describeAction(a: LocalRuleAction, sceneNames?: Map<number, string>): string {
  if (a.type === 'scene') {
    const idx = a.scene_index ?? 0;
    const name = sceneNames?.get(idx);
    return `Apply scene ${name ? `“${name}”` : `#${idx}`}`;
  }
  return `Relay ${a.relay ?? '?'} → ${a.on ? 'ON' : 'OFF'}`;
}

// ---- Mirror rows -------------------------------------------------------------

/** How many items a mirror payload holds, by kind. */
export function countInPayload(kind: LocalStoreKind, payload: LocalStorePayload): number {
  if (kind === 'schedules') {
    const p = payload as { count?: number; entries?: unknown[] };
    return p.count ?? p.entries?.length ?? 0;
  }
  if (kind === 'scenes') {
    return (payload as { scenes?: unknown[] }).scenes?.length ?? 0;
  }
  return (payload as { rules?: unknown[] }).rules?.length ?? 0;
}

/** Convenience: find one kind's entry in a list response. */
export function findEntry(
  entries: LocalStoreEntry[] | undefined,
  kind: LocalStoreKind
): LocalStoreEntry | undefined {
  return entries?.find((e) => e.kind === kind);
}

/** Scene index → name map for describeAction(), from a mirror list. */
export function sceneNameMap(entries: LocalStoreEntry[] | undefined): Map<number, string> {
  const scenes = findEntry(entries, 'scenes')?.payload as { scenes?: Array<{ index: number; name: string }> } | undefined;
  const map = new Map<number, string>();
  scenes?.scenes?.forEach((s) => map.set(s.index, s.name));
  return map;
}
