// =============================================================================
// Entitlement vocabulary — human labels shared by every Plans & Benefits screen
// =============================================================================
// The catalog endpoint gives the console a key ("voice.wake_word"), a type and
// a description ("Hands-free wake word"). A raw key is not something a support
// agent can read at a glance, and the description is a sentence, not a label.
// This module is the one place that turns a key into the words the console
// shows — the same words on the customer panel, the override wizard and the
// plan editor, so the three screens never disagree about what a benefit is
// called.
//
// If the backend adds a key that is not listed here, `keyLabel` falls back to
// the last key segment, so the console still works (it just reads a little
// more technical until the label is added).
// =============================================================================

import type { CatalogKey, EntitlementScalar, OverrideOperation } from '@/lib/api/entitlements';

export const KEY_LABELS: Record<string, string> = {
  // devices
  'devices.total': 'Devices',
  'devices.per_home': 'Devices per home',
  'devices.type.light': 'Smart lights',
  'devices.type.switch': 'Smart switches',
  'devices.type.socket': 'Smart sockets',
  'devices.type.sensor': 'Sensors',
  'devices.type.lock': 'Smart locks',
  'devices.type.gate': 'Gate actuators',
  'devices.type.camera': 'Cameras',
  'devices.type.energy_meter': 'Energy meters',
  'devices.type.hvac': 'HVAC controllers',
  'devices.type.other': 'Other devices',
  // automations
  'automations.max_rules': 'Automation rules',
  'automations.advanced_conditions': 'Advanced conditions',
  'automations.and_or': 'AND/OR conditions',
  'automations.schedules': 'Schedules',
  'automations.sensor_triggers': 'Sensor triggers',
  'automations.multi_device': 'Multi-device actions',
  'automations.max_actions_per_rule': 'Actions per rule',
  // voice & Robi
  'voice.manual_control': 'Voice control (push-to-talk)',
  'voice.wake_word': 'Robi wake word',
  'voice.background_listening': 'Always-on listening',
  'voice.lockscreen': 'Lock-screen voice control',
  'voice.amharic_engine': 'Amharic speech engine',
  'voice.english_engine': 'English speech engine',
  'voice.custom_commands': 'Custom voice commands',
  'voice.max_custom_commands': 'Custom command slots',
  'voice.secret_commands': 'Secret commands',
  'voice.advanced_interpretation': 'Advanced interpretation',
  'voice.automations': 'Voice-triggered automations',
  // scenes / members / homes
  'scenes.max_scenes': 'Scenes',
  'scenes.advanced': 'Advanced scenes',
  'scenes.scheduling': 'Scheduled scenes',
  'members.max_members': 'Home members',
  'members.guests': 'Guest accounts',
  'members.temporary': 'Temporary access',
  'homes.max_homes': 'Homes',
  // energy / analytics
  'energy.basic_monitoring': 'Energy monitoring',
  'energy.history_days': 'Energy history (days)',
  'energy.etb_cost': 'ETB cost calculation',
  'energy.anomaly_detection': 'Anomaly alerts',
  'energy.predictions': 'Usage forecasts',
  'energy.exports': 'Data export',
  'analytics.advanced': 'Advanced analytics',
  // support / business
  'support.priority': 'Priority support',
  'tenants.manage': 'Sub-tenant administration',
  'branding.custom': 'Custom branding',
};

export const CATEGORY_LABELS: Record<string, string> = {
  devices: 'Devices',
  automations: 'Automations',
  voice: 'Voice & Robi',
  scenes: 'Scenes',
  members: 'Members',
  homes: 'Homes',
  energy: 'Energy',
  analytics: 'Analytics',
  support: 'Support',
  tenants: 'Tenants',
  branding: 'Branding',
};

/** "voice.wake_word" → "Robi wake word"; an unknown key degrades gracefully. */
export function keyLabel(key: string): string {
  const hit = KEY_LABELS[key];
  if (hit) return hit;
  const last = key.split('.').pop() ?? key;
  return last.replaceAll('_', ' ').replace(/^\w/, (c) => c.toUpperCase());
}

export function categoryLabel(category: string): string {
  return CATEGORY_LABELS[category] ?? category;
}

/** "on" / "off" / "unlimited" / plain number — one formatter for every screen. */
export function formatScalar(v: EntitlementScalar | null | undefined): string {
  if (v === null || v === undefined) return '—';
  if (v === true) return 'on';
  if (v === false) return 'off';
  if (v === -1) return 'unlimited';
  return String(v);
}

/** Short, imperative wording for each override operation. */
export const OPERATION_LABELS: Record<OverrideOperation, string> = {
  ENABLE: 'Turn on',
  DISABLE: 'Turn off',
  REPLACE: 'Set the limit to',
  INCREASE: 'Add to the current limit',
  DECREASE: 'Remove from the current limit',
  SET_UNLIMITED: 'Make it unlimited',
  TEMPORARY_GRANT: 'Grant temporarily',
};

/** The operations that make sense for a key of this type. */
export function operationsFor(key: Pick<CatalogKey, 'type'>): OverrideOperation[] {
  return key.type === 'BOOLEAN'
    ? ['ENABLE', 'DISABLE', 'TEMPORARY_GRANT']
    : ['REPLACE', 'INCREASE', 'DECREASE', 'SET_UNLIMITED', 'TEMPORARY_GRANT'];
}

/** Group catalog keys by category, preserving the catalog's own order. */
export function groupByCategory(catalog: CatalogKey[]): Array<[string, CatalogKey[]]> {
  const m = new Map<string, CatalogKey[]>();
  for (const k of catalog) {
    const list = m.get(k.category) ?? [];
    list.push(k);
    m.set(k.category, list);
  }
  return [...m.entries()];
}

/** Match a key against a free-text query (label, key or description). */
export function keyMatches(k: CatalogKey, query: string): boolean {
  const q = query.trim().toLowerCase();
  if (!q) return true;
  return keyLabel(k.key).toLowerCase().includes(q)
    || k.key.toLowerCase().includes(q)
    || k.description.toLowerCase().includes(q)
    || categoryLabel(k.category).toLowerCase().includes(q);
}
