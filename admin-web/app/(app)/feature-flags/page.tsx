'use client';

// =============================================================================
// Feature Flags page — technical switches and gradual rollout ONLY
// =============================================================================
// Follow-up to the Plans & Benefits unification (0002). Deciding which
// COMMERCIAL features a customer gets now has exactly one home: Plans &
// Benefits (/plans) — the plan baseline (Offerings tab), temporary bonuses
// (Giveaways tab) and per-customer / whole-tenant exceptions (Customer
// access tab). Per the V3.3 decision, flags keep technical-switch duty:
// kill switches (ent_enforce_*) and rollout %.
//
// Before this change this page offered a second, weaker place to switch a
// commercial feature on and off — a per-tenant boolean with no value, no
// expiry, no audit trail and no customer scope, exactly the E-3 gap the
// entitlement engine was built to close. A flag whose key matches an
// entitlement catalog key (separators ignored: voice_enabled and
// voice.enabled are the same key) is therefore rendered READ-ONLY here,
// with a link to Plans & Benefits; its enable toggle and rollout editor
// are removed from this page. Everything else keeps the optimistic enable
// toggle exactly as-is (including its BUG-08 undefined-cache guard and the
// ADM-06 full-rollout confirmation) and the inline rollout editor (W-O).
//
// If the catalog cannot be loaded (older backend / endpoint down), no flag
// matches and the page falls back to full controls on every row — the
// dedup never takes a kill switch away.
// =============================================================================

import { useMemo, useState } from 'react';
import Link from 'next/link';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { Flag, Save } from 'lucide-react';
import { featureFlagsApi } from '@/lib/api';
import { entitlementsApi } from '@/lib/api/entitlements';
import { friendlyError } from '@/lib/api/errors';
import type { FeatureFlag } from '@/lib/types';
import { Badge, Card, Button, Toggle, PageHeader, Skeleton, EmptyState, Modal } from '@/lib/components/ui';

/**
 * A flag and a catalog key name the same commercial right when they match
 * modulo case and separators: `voice_enabled` = `voice.enabled` =
 * `VOICE.ENABLED`. Nothing else is inferred — a flag that matches no
 * catalog key is treated as technical and keeps full control.
 */
const normalizeKey = (k: string) => k.toLowerCase().replace(/[^a-z0-9]/g, '');

export default function FeatureFlagsPage() {
  const queryClient = useQueryClient();
  // rollout edits in flight: flag_key -> typed value. Cleared per-flag on save.
  const [edits, setEdits] = useState<Record<string, number>>({});

  const { data, isLoading } = useQuery({
    queryKey: ['feature-flags'],
    queryFn: () => featureFlagsApi.list(),
  });
  const flags: FeatureFlag[] = data?.data || [];

  // The entitlement catalog is the list of commercial rights Plans & Benefits
  // governs. Same queryKey as the offerings tab, so the cache is shared and
  // this adds no extra request while the operator has /plans open.
  const catalogQuery = useQuery({
    queryKey: ['entitlement-catalog'],
    queryFn: () => entitlementsApi.catalog(),
  });
  // normalized catalog key -> catalog key (e.g. voicewakeword -> voice.wake_word)
  const commercialKeys = useMemo(() => {
    const m = new Map<string, string>();
    for (const k of catalogQuery.data?.data ?? []) m.set(normalizeKey(k.key), k.key);
    return m;
  }, [catalogQuery.data]);

  const mutation = useMutation({
    mutationFn: ({ key, enabled }: { key: string; enabled: boolean }) =>
      featureFlagsApi.update(key, { enabled }),
    onMutate: async ({ key, enabled }) => {
      await queryClient.cancelQueries({ queryKey: ['feature-flags'] });
      const prev = queryClient.getQueryData<{ data: FeatureFlag[] }>(['feature-flags']);
      // Guard against undefined cache (BUG-08 fix)
      if (!prev) return { prev };
      queryClient.setQueryData<{ data: FeatureFlag[] }>(['feature-flags'], {
        ...prev,
        data: prev.data.map(f => f.flag_key === key ? { ...f, enabled } : f),
      });
      return { prev };
    },
    onError: (_err, _vars, ctx) => {
      if (ctx?.prev) queryClient.setQueryData(['feature-flags'], ctx.prev);
    },
    onSettled: () => queryClient.invalidateQueries({ queryKey: ['feature-flags'] }),
  });

  // ADM-06 fix — the enable/disable mutation used to swallow its error: the
  // optimistic update rolled back silently and the row just looked unchanged.
  // The failing flag key is tracked and rendered inline next to the toggle.
  const [toggleError, setToggleError] = useState<{ key: string; message: string } | null>(null);
  const toggle = (key: string, enabled: boolean) => {
    setToggleError(null);
    mutation.mutate({ key, enabled }, {
      onError: (e) =>
        setToggleError({ key, message: friendlyError(e, 'Server rejected the change') }),
    });
  };

  // ADM-06 fix — enabling a flag whose rollout is 100% flips it for EVERY
  // tenant in one click; require an explicit confirmation for that case.
  const [confirmFullRollout, setConfirmFullRollout] = useState<FeatureFlag | null>(null);

  const rolloutMutation = useMutation({
    mutationFn: ({ key, percent }: { key: string; percent: number }) =>
      featureFlagsApi.update(key, { rollout_percent: percent }),
    onSuccess: (_data, vars) => {
      setEdits(prev => {
        const next = { ...prev };
        delete next[vars.key];
        return next;
      });
      queryClient.invalidateQueries({ queryKey: ['feature-flags'] });
    },
    // No optimistic update on purpose: the server is the authority on the
    // stored percentage, and a reverted number input is confusing to retype.
  });

  const setEdit = (key: string, value: string) => {
    const n = Math.max(0, Math.min(100, Math.round(Number(value))));
    if (Number.isNaN(n)) return;
    setEdits(prev => ({ ...prev, [key]: n }));
  };

  return (
    <>
      <PageHeader title="Feature Flags" description="Technical switches and gradual rollout — commercial features are managed in Plans & Benefits" />
      {isLoading ? (
        <Card><div className="p-5 space-y-3">{[1, 2, 3, 4, 5].map(i => <Skeleton key={i} className="h-16" />)}</div></Card>
      ) : flags.length === 0 ? (
        <Card><EmptyState icon={Flag} title="No feature flags configured" description="Feature flag toggles will appear here" /></Card>
      ) : (
        <Card className="overflow-hidden">
          <table className="w-full">
            <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
              <th className="text-left p-4 font-medium">Flag</th>
              <th className="text-left p-4 font-medium">Rollout</th>
              <th className="text-left p-4 font-medium">Last Updated</th>
              <th className="text-right p-4 font-medium">State</th>
            </tr></thead>
            <tbody>
              {flags.map((f) => {
                // A flag that mirrors a catalog key is a commercial right:
                // Plans & Benefits is its one home, so the controls are
                // removed here and the row links there instead (E-3).
                const managedKey = commercialKeys.get(normalizeKey(f.flag_key));
                if (managedKey) {
                  return (
                    <tr key={f.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                      <td className="p-4">
                        <div className="flex items-center gap-2">
                          <Flag className="w-4 h-4 text-text-secondary" />
                          <code className="text-sm text-text-secondary">{f.flag_key}</code>
                        </div>
                        <p className="text-xs text-text-secondary mt-1">
                          Commercial benefit <code>{managedKey}</code> — managed in{' '}
                          <Link href="/plans" className="text-primary hover:underline">Plans &amp; Benefits</Link>
                        </p>
                      </td>
                      <td className="p-4 text-sm text-text-secondary">{f.rollout_percent}%</td>
                      <td className="p-4 text-sm text-text-secondary">{new Date(f.updated_at).toLocaleDateString()}</td>
                      <td className="p-4 text-right">
                        <Badge variant={f.enabled ? 'success' : 'neutral'}>{f.enabled ? 'enabled' : 'off'}</Badge>
                      </td>
                    </tr>
                  );
                }
                const edit = edits[f.flag_key];
                const dirty = edit !== undefined && edit !== f.rollout_percent;
                const savingThis = rolloutMutation.isPending && rolloutMutation.variables?.key === f.flag_key;
                const failedThis = rolloutMutation.isError && rolloutMutation.variables?.key === f.flag_key;
                return (
                  <tr key={f.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                    <td className="p-4">
                      <div className="flex items-center gap-2">
                        <Flag className={`w-4 h-4 ${f.enabled ? 'text-primary' : 'text-text-secondary'}`} />
                        <code className={`text-sm ${f.enabled ? 'text-primary' : 'text-text-secondary'}`}>{f.flag_key}</code>
                      </div>
                      {failedThis && (
                        <p className="text-xs text-error mt-1">
                          {friendlyError(rolloutMutation.error, 'Failed to save rollout')}
                        </p>
                      )}
                    </td>
                    <td className="p-4">
                      <div className="flex items-center gap-2">
                        <input
                          type="number"
                          min={0}
                          max={100}
                          value={edit !== undefined ? edit : f.rollout_percent}
                          onChange={e => setEdit(f.flag_key, e.target.value)}
                          aria-label={`Rollout percent for ${f.flag_key}`}
                          className="w-20 bg-background border border-white/10 rounded-lg px-2.5 py-1.5 text-sm focus:outline-none focus:border-primary"
                        />
                        <span className="text-sm text-text-secondary">%</span>
                        {dirty && (
                          <Button
                            variant="secondary"
                            size="sm"
                            loading={savingThis}
                            onClick={() => rolloutMutation.mutate({ key: f.flag_key, percent: edit! })}
                          >
                            <Save className="w-3.5 h-3.5" /> Save
                          </Button>
                        )}
                      </div>
                    </td>
                    <td className="p-4 text-sm text-text-secondary">{new Date(f.updated_at).toLocaleDateString()}</td>
                    <td className="p-4 text-right">
                      <Toggle
                        checked={f.enabled}
                        label={`${f.enabled ? 'Disable' : 'Enable'} flag ${f.flag_key}`}
                        onChange={(v) => {
                          // ADM-06: enabling at 100% rollout affects every tenant — confirm first
                          if (v && !f.enabled && f.rollout_percent === 100) {
                            setConfirmFullRollout(f);
                            return;
                          }
                          toggle(f.flag_key, v);
                        }}
                      />
                      {toggleError?.key === f.flag_key && (
                        <p className="text-xs text-error mt-1" role="alert">
                          {toggleError.message}
                        </p>
                      )}
                    </td>
                  </tr>
                );
              })}
            </tbody>
          </table>
        </Card>
      )}
      <p className="text-xs text-text-secondary mt-3">
        Enable/disable is applied immediately via optimistic UI update (reverts if the server rejects).
        Rollout percentage is saved explicitly — 100% means every tenant, 0% means none.
        Rows that mirror a Plans &amp; Benefits entitlement are read-only here: change the plan,
        a giveaway or a support exception on that screen instead.
      </p>

      {/* ADM-06: confirmation before enabling a 100%-rollout flag */}
      {confirmFullRollout && (
        <Modal
          open
          onClose={() => setConfirmFullRollout(null)}
          title="Enable for every tenant?"
        >
          <div className="space-y-4">
            <p className="text-sm text-text-secondary">
              <code className="text-text-primary">{confirmFullRollout.flag_key}</code> has a rollout of{' '}
              <span className="text-warning font-medium">100%</span>. Enabling it now turns the flag on for{' '}
              <span className="text-text-primary font-medium">every tenant</span> simultaneously.
            </p>
            <p className="text-xs text-text-secondary">
              To stage the change instead: cancel, lower the rollout percentage first, then enable.
            </p>
            <div className="flex gap-3">
              <Button variant="secondary" className="flex-1" onClick={() => setConfirmFullRollout(null)}>
                Cancel
              </Button>
              <Button
                variant="primary"
                className="flex-1"
                loading={mutation.isPending}
                onClick={() => {
                  toggle(confirmFullRollout.flag_key, true);
                  setConfirmFullRollout(null);
                }}
              >
                Enable for all tenants
              </Button>
            </div>
          </div>
        </Modal>
      )}
    </>
  );
}
