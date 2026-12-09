'use client';

// =============================================================================
// Plans — the offering itself: version, edit, publish, apply, deprecate
// =============================================================================
// This is the only place the plan BASELINE changes. Until 2026-12-10 the only
// way to change what a plan includes was a hand-written SQL migration; the
// flow here is the one the schema was built for (append-only, D-05/D-06):
//
//   1. New version   — clones the newest version so the operator edits a diff
//   2. Edit draft    — full entitlement editor driven by the catalog; a
//                      "reduces" warning fires before publishing anything that
//                      takes a benefit away
//   3. Publish       — new customers + renewals get it immediately; existing
//                      subscribers stay on their pinned version
//   4. Apply         — (optional) move existing subscribers forward; a BREAKING
//                      version asks for an explicit confirmation
//   5. Deprecate     — stop selling; existing subscribers keep their entitlements
//
// Giveaways live on the Giveaways page: a campaign is a per-key bonus on top
// of the plan, never a second plan. Nothing here can create one.
// =============================================================================

import { useMemo, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import {
  Layers, RefreshCw, Plus, Pencil, Trash2, Rocket, ArrowUpCircle,
  AlertTriangle, PackageX, RotateCcw,
} from 'lucide-react';
import { friendlyError } from '@/lib/api/errors';
import {
  plansApi,
  reducesAnything,
  type ChangeType,
  type PlanVersionDetail,
  type PlanVersionRow,
} from '@/lib/api/plans';
import {
  entitlementsApi,
  type CatalogKey,
  type EntitlementScalar,
} from '@/lib/api/entitlements';
import { useSession } from '@/lib/hooks/use-session';
import {
  Badge, Button, Card, CardBody, EmptyState, ErrorState, Input,
  Modal, PageHeader, Select, Skeleton,
} from '@/lib/components/ui';

const CHANGE_TYPE_LABEL: Record<ChangeType, string> = {
  ADDITIVE: 'Additive',
  BREAKING: 'Breaking',
};

const STATUS_VARIANT: Record<string, 'success' | 'warning' | 'neutral' | 'error'> = {
  ACTIVE: 'success',
  DRAFT: 'warning',
  DEPRECATED: 'neutral',
};

function formatEtb(v: number | null): string {
  if (v === null || v === undefined) return '—';
  return `${v.toLocaleString()} ETB`;
}

function formatScalar(v: EntitlementScalar | null | undefined): string {
  if (v === null || v === undefined) return '—';
  if (v === true) return 'on';
  if (v === false) return 'off';
  if (v === -1) return 'unlimited';
  return String(v);
}

/** One plan card = plan row + its full version history (newest first). */
interface PlanGroup {
  plan: PlanVersionRow;          // newest version's row carries plan-level fields
  versions: PlanVersionRow[];
  latestPublished: PlanVersionRow | null;
  openDraft: PlanVersionRow | null;
}

function groupVersions(rows: PlanVersionRow[]): PlanGroup[] {
  const byPlan = new Map<string, PlanVersionRow[]>();
  for (const r of rows) {
    const list = byPlan.get(r.id) ?? [];
    list.push(r);
    byPlan.set(r.id, list);
  }
  const groups: PlanGroup[] = [];
  for (const versions of byPlan.values()) {
    const sorted = [...versions].sort((a, b) => b.version - a.version);
    groups.push({
      plan: sorted[0],
      versions: sorted,
      latestPublished: sorted.find((v) => v.published) ?? null,
      openDraft: sorted.find((v) => !v.published) ?? null,
    });
  }
  return groups;
}

export default function PlansPage() {
  const queryClient = useQueryClient();
  const { user } = useSession();
  const canWrite = user?.platform_role === 'SUPER_ADMIN' || user?.platform_role === 'PLATFORM_ADMIN';
  const [editor, setEditor] = useState<
    { plan: PlanGroup; mode: 'create'; baseline: PlanVersionDetail | null }
    | { plan: PlanGroup; mode: 'edit'; draft: PlanVersionDetail }
    | null>(null);
  const [applyFor, setApplyFor] = useState<{ plan: PlanGroup; version: PlanVersionRow } | null>(null);

  const plansQuery = useQuery({ queryKey: ['plans'], queryFn: plansApi.list });
  const groups = useMemo(
    () => groupVersions(plansQuery.data?.data ?? []),
    [plansQuery.data],
  );

  const invalidate = () => {
    queryClient.invalidateQueries({ queryKey: ['plans'] });
    queryClient.invalidateQueries({ queryKey: ['plan-subscribers'] });
    queryClient.invalidateQueries({ queryKey: ['plan-version'] });
  };

  const deprecateMutation = useMutation({
    mutationFn: plansApi.deprecate,
    onSuccess: invalidate,
  });
  const restoreMutation = useMutation({
    mutationFn: plansApi.restore,
    onSuccess: invalidate,
  });
  const publishMutation = useMutation({
    mutationFn: ({ planId, version, priceEtb, priceEtbAnnual }:
      { planId: string; version: number; priceEtb: number | null; priceEtbAnnual: number | null }) =>
      plansApi.publishVersion(planId, version, { priceEtb, priceEtbAnnual }),
    onSuccess: invalidate,
  });
  const deleteDraftMutation = useMutation({
    mutationFn: ({ planId, version }: { planId: string; version: number }) =>
      plansApi.deleteVersion(planId, version),
    onSuccess: invalidate,
  });

  function askPublish(plan: PlanGroup, version: PlanVersionRow) {
    if (version.priceEtb === null && !plan.plan.customPricing) {
      window.alert(
        `Version ${version.version} has no price yet.\n\n` +
        'Open "Edit draft" and set a monthly price first — a plan cannot go on sale without one.');
      return;
    }
    const ok = window.confirm(
      `Publish version ${version.version} of "${plan.plan.name}"?\n\n` +
      `Price: ${formatEtb(version.priceEtb)}${version.priceEtbAnnual ? ` / ${formatEtb(version.priceEtbAnnual)} annual` : ''}\n` +
      `${version.changeType === 'BREAKING' ? 'BREAKING: it removes or reduces a benefit. ' : ''}` +
      'New customers and renewals get it immediately; existing subscribers stay on their current version until you apply it.');
    if (!ok) return;
    publishMutation.mutate({
      planId: plan.plan.id,
      version: version.version,
      priceEtb: version.priceEtb,
      priceEtbAnnual: version.priceEtbAnnual,
    });
  }

  return (
    <>
      <PageHeader
        title="Plans"
        description="What each tier includes. Versions are append-only: edit a draft, publish it, then choose who moves onto it."
        actions={
          <Button variant="ghost" size="sm" onClick={() => plansQuery.refetch()}>
            <RefreshCw className="w-3.5 h-3.5" /> Refresh
          </Button>
        }
      />

      {(deprecateMutation.isError || restoreMutation.isError || publishMutation.isError
        || deleteDraftMutation.isError) && (
        <p className="text-xs text-error mb-4">
          {friendlyError(
            deprecateMutation.error ?? restoreMutation.error ?? publishMutation.error
              ?? deleteDraftMutation.error,
            'The operation failed')}
        </p>
      )}

      {plansQuery.isLoading ? (
        <Card><CardBody><Skeleton className="h-24" /></CardBody></Card>
      ) : plansQuery.isError ? (
        <Card><CardBody>
          <ErrorState
            message={friendlyError(plansQuery.error, 'Could not load plans')}
            onRetry={() => plansQuery.refetch()}
          />
        </CardBody></Card>
      ) : groups.length === 0 ? (
        <Card><CardBody>
          <EmptyState
            icon={Layers}
            title="No plans"
            description="The plan catalogue is seeded by the backend migrations. If it is empty here, the migration did not run."
          />
        </CardBody></Card>
      ) : (
        <div className="space-y-6">
          {groups.map((g) => (
            <PlanCard
              key={g.plan.id}
              group={g}
              canWrite={canWrite}
              onNewVersion={() => setEditor({ plan: g, mode: 'create', baseline: null })}
              onEditDraft={(draft) => setEditor({ plan: g, mode: 'edit', draft })}
              onPublish={() => {
                if (g.openDraft) askPublish(g, g.openDraft);
              }}
              onDeleteDraft={() => {
                if (!g.openDraft) return;
                if (window.confirm(`Delete draft version ${g.openDraft.version} of "${g.plan.name}"?`)) {
                  deleteDraftMutation.mutate({
                    planId: g.plan.id, version: g.openDraft.version,
                  });
                }
              }}
              onApply={(version) => setApplyFor({ plan: g, version })}
              onDeprecate={() => {
                if (window.confirm(
                  `Stop selling "${g.plan.name}"?\n\n` +
                  'Existing subscribers keep everything their version grants — this only removes the plan from checkout.')) {
                  deprecateMutation.mutate(g.plan.id);
                }
              }}
              onRestore={() => restoreMutation.mutate(g.plan.id)}
            />
          ))}
        </div>
      )}

      {editor && (
        <VersionEditorModal
          key={editor.mode === 'edit' ? `edit-${editor.plan.plan.id}-${editor.draft.version}` : `create-${editor.plan.plan.id}`}
          state={editor}
          onClose={() => setEditor(null)}
          onSaved={() => {
            setEditor(null);
            invalidate();
          }}
        />
      )}

      {applyFor && (
        <ApplyModal
          plan={applyFor.plan}
          version={applyFor.version}
          onClose={() => setApplyFor(null)}
          onApplied={invalidate}
        />
      )}
    </>
  );
}

// ── plan card + version history ────────────────────────────────────────────────

function PlanCard({
  group, canWrite,
  onNewVersion, onEditDraft, onPublish, onDeleteDraft, onApply, onDeprecate, onRestore,
}: {
  group: PlanGroup;
  canWrite: boolean;
  onNewVersion: () => void;
  onEditDraft: (draft: PlanVersionDetail) => void;
  onPublish: () => void;
  onDeleteDraft: () => void;
  onApply: (version: PlanVersionRow) => void;
  onDeprecate: () => void;
  onRestore: () => void;
}) {
  const { plan, versions, latestPublished, openDraft } = group;
  const isFree = plan.tier === 'FREE';

  // Per-version subscriber counts — the apply-impact preview.
  const subsQuery = useQuery({
    queryKey: ['plan-subscribers', plan.id],
    queryFn: () => plansApi.subscribers(plan.id),
  });
  const byVersion = new Map<number, number>();
  for (const r of subsQuery.data?.data?.byVersion ?? []) {
    byVersion.set(r.version, (byVersion.get(r.version) ?? 0) + r.count);
  }

  // Draft detail feeds the Edit button (one fetch, reused by the editor).
  const draftDetailQuery = useQuery({
    queryKey: ['plan-version', plan.id, openDraft?.version],
    queryFn: () => plansApi.version(plan.id, openDraft!.version),
    enabled: canWrite && openDraft !== null,
  });

  return (
    <Card className="overflow-hidden">
      <CardBody className="border-b border-white/5">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div>
            <div className="flex items-center gap-2">
              <h2 className="text-lg font-semibold">{plan.name}</h2>
              <Badge variant={STATUS_VARIANT[plan.status] ?? 'neutral'}>{plan.status}</Badge>
              {openDraft && <Badge variant="warning">Draft v{openDraft.version}</Badge>}
            </div>
            <p className="text-xs text-text-secondary mt-1">
              {plan.tier} · code <code>{plan.legacyPlan ?? '—'}</code>
              {' · '}{plan.subscribers} subscriber{plan.subscribers === 1 ? '' : 's'}
              {latestPublished && ` · selling v${latestPublished.version}`}
            </p>
          </div>
          <div className="flex items-center gap-2">
            {canWrite && !openDraft && (
              <Button size="sm" onClick={onNewVersion}>
                <Plus className="w-4 h-4" /> New version
              </Button>
            )}
            {canWrite && !isFree && (
              plan.status === 'DEPRECATED'
                ? <Button variant="ghost" size="sm" onClick={onRestore}>
                    <RotateCcw className="w-3.5 h-3.5" /> Restore
                  </Button>
                : <Button variant="ghost" size="sm" onClick={onDeprecate}>
                    <PackageX className="w-3.5 h-3.5" /> Deprecate
                  </Button>
            )}
          </div>
        </div>
        <div className="mt-3 flex flex-wrap gap-x-6 gap-y-1 text-sm">
          <span>
            <span className="text-text-secondary text-xs uppercase tracking-wide">Monthly</span>{' '}
            {plan.customPricing ? 'custom pricing' : formatEtb(plan.priceEtb)}
          </span>
          <span>
            <span className="text-text-secondary text-xs uppercase tracking-wide">Annual</span>{' '}
            {plan.customPricing ? '—' : formatEtb(plan.priceEtbAnnual)}
          </span>
          <span>
            <span className="text-text-secondary text-xs uppercase tracking-wide">Latest grant</span>{' '}
            {latestPublished ? `${latestPublished.entitlementCount} benefits` : 'never published'}
          </span>
        </div>
      </CardBody>

      <div className="overflow-x-auto">
        <table className="w-full text-sm">
          <thead>
            <tr className="border-b border-white/5 text-xs uppercase tracking-wider text-text-secondary">
              <th className="text-left p-3 font-medium">Version</th>
              <th className="text-left p-3 font-medium">Change</th>
              <th className="text-left p-3 font-medium">State</th>
              <th className="text-left p-3 font-medium">Price</th>
              <th className="text-left p-3 font-medium">Published</th>
              <th className="text-left p-3 font-medium">Subscribers</th>
              <th className="text-right p-3 font-medium">Actions</th>
            </tr>
          </thead>
          <tbody>
            {versions.map((v) => (
              <tr
                key={v.version}
                className={`border-b border-white/5 last:border-0 hover:bg-white/5 ${!v.published ? 'bg-warning/5' : ''}`}
              >
                <td className="p-3 font-medium">v{v.version}</td>
                <td className="p-3">
                  <Badge variant={v.changeType === 'BREAKING' ? 'error' : 'success'}>
                    {CHANGE_TYPE_LABEL[v.changeType]}
                  </Badge>
                </td>
                <td className="p-3 text-xs text-text-secondary">
                  {v.published ? 'published' : 'work in progress'}
                </td>
                <td className="p-3 text-xs">
                  {plan.customPricing ? 'custom' : formatEtb(v.priceEtb)}
                </td>
                <td className="p-3 text-xs text-text-secondary">
                  {v.publishedAt ? new Date(v.publishedAt).toLocaleDateString() : '—'}
                </td>
                <td className="p-3 text-xs">{byVersion.get(v.version) ?? 0}</td>
                <td className="p-3 text-right whitespace-nowrap">
                  {!v.published && canWrite && (
                    <>
                      <Button
                        variant="ghost" size="sm"
                        onClick={() => {
                          const detail = draftDetailQuery.data?.data;
                          if (detail && detail.version === v.version) onEditDraft(detail);
                        }}
                      >
                        <Pencil className="w-3.5 h-3.5" /> Edit
                      </Button>
                      <Button variant="ghost" size="sm" onClick={onPublish}>
                        <Rocket className="w-3.5 h-3.5" /> Publish
                      </Button>
                      <Button variant="ghost" size="sm" onClick={onDeleteDraft}>
                        <Trash2 className="w-3.5 h-3.5" /> Delete
                      </Button>
                    </>
                  )}
                  {v.published && canWrite && latestPublished && v.version > 1 && (
                    <Button variant="ghost" size="sm" onClick={() => onApply(v)}>
                      <ArrowUpCircle className="w-3.5 h-3.5" /> Apply to subscribers
                    </Button>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </table>
      </div>
    </Card>
  );
}

// ── version editor (create + edit share one form) ─────────────────────────────

function VersionEditorModal({
  state, onClose, onSaved,
}: {
  state:
    | { plan: PlanGroup; mode: 'create'; baseline: PlanVersionDetail | null }
    | { plan: PlanGroup; mode: 'edit'; draft: PlanVersionDetail };
  onClose: () => void;
  onSaved: () => void;
}) {
  const planId = state.plan.plan.id;

  // For "create": the baseline (clone source) is the newest version's detail.
  const baselineQuery = useQuery({
    queryKey: ['plan-version', planId, state.plan.plan.version],
    queryFn: () => plansApi.version(planId, state.plan.plan.version),
    enabled: state.mode === 'create',
    staleTime: 0,
  });
  const baseline: PlanVersionDetail | null =
    state.mode === 'edit' ? state.draft : baselineQuery.data?.data ?? null;

  const catalogQuery = useQuery({
    queryKey: ['entitlement-catalog'],
    queryFn: () => entitlementsApi.catalog(),
  });
  const catalog = useMemo<CatalogKey[]>(
    () => catalogQuery.data?.data ?? [], [catalogQuery.data]);

  // form state — initialised from the draft itself (edit) or seeded from the
  // clone source once it arrives (create)
  const [changeType, setChangeType] = useState<ChangeType>(
    state.mode === 'edit' ? state.draft.changeType : 'ADDITIVE');
  const [changelog, setChangelog] = useState(
    state.mode === 'edit' ? state.draft.changelog : '');
  const [priceEtb, setPriceEtb] = useState(
    state.mode === 'edit' && state.draft.priceEtb !== null
      ? String(state.draft.priceEtb) : '');
  const [priceEtbAnnual, setPriceEtbAnnual] = useState(
    state.mode === 'edit' && state.draft.priceEtbAnnual !== null
      ? String(state.draft.priceEtbAnnual) : '');
  const [ents, setEnts] = useState<Record<string, EntitlementScalar>>(() =>
    state.mode === 'edit' ? { ...state.draft.entitlements } : {});

  const baselineLoaded =
    state.mode === 'edit' || (state.mode === 'create' && baseline !== null);

  // seed the create form from the clone source exactly once
  const [seeded, setSeeded] = useState(state.mode === 'edit');
  if (state.mode === 'create' && baseline && !seeded) {
    setEnts({ ...baseline.entitlements });
    setChangelog(`Prepared from v${baseline.version}`);
    setPriceEtb(baseline.priceEtb !== null ? String(baseline.priceEtb) : '');
    setPriceEtbAnnual(baseline.priceEtbAnnual !== null ? String(baseline.priceEtbAnnual) : '');
    setSeeded(true);
  }

  const customPricing = state.plan.plan.customPricing;
  const reduced = baseline ? reducesAnything(baseline.entitlements, ents) : [];
  const changedCount = baseline
    ? Object.keys(ents).filter((k) => ents[k] !== baseline.entitlements[k]).length
      + Object.keys(baseline.entitlements).filter((k) => !(k in ents)).length
    : 0;

  const mutation = useMutation({
    mutationFn: () => {
      const body = {
        changeType,
        changelog: changelog.trim(),
        entitlements: ents,
        priceEtb: priceEtb === '' ? null : Number(priceEtb),
        priceEtbAnnual: priceEtbAnnual === '' ? null : Number(priceEtbAnnual),
      };
      return state.mode === 'create'
        ? plansApi.createVersion(planId, body)
        : plansApi.updateVersion(planId, state.draft.version, body);
    },
    onSuccess: onSaved,
  });

  const canSubmit =
    baselineLoaded &&
    changelog.trim().length > 0 &&
    Object.keys(ents).length > 0 &&
    (customPricing || priceEtb === ''
      || (!Number.isNaN(Number(priceEtb)) && Number(priceEtb) >= 0));

  const categories = useMemo(() => {
    const m = new Map<string, CatalogKey[]>();
    for (const k of catalog) {
      const list = m.get(k.category) ?? [];
      list.push(k);
      m.set(k.category, list);
    }
    return [...m.entries()];
  }, [catalog]);

  return (
    <Modal
      open
      onClose={onClose}
      size="lg"
      title={state.mode === 'create'
        ? `New version of ${state.plan.plan.name}`
        : `Edit draft v${state.draft.version} of ${state.plan.plan.name}`}
    >
      <div className="space-y-4">
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="text-xs text-text-secondary">Change type</span>
            <Select
              value={changeType}
              onChange={(e) => setChangeType(e.target.value as ChangeType)}
              className="mt-1 w-full"
            >
              <option value="ADDITIVE">Additive — only adds / improves</option>
              <option value="BREAKING">Breaking — removes / reduces</option>
            </Select>
            <span className="text-[11px] text-text-secondary block mt-1">
              {changeType === 'ADDITIVE'
                ? 'Safe for everyone.'
                : 'Existing subscribers are grandfathered; applying it later needs a confirmation.'}
            </span>
          </label>
          <label className="block">
            <span className="text-xs text-text-secondary">Changelog</span>
            <Input
              value={changelog}
              onChange={(e) => setChangelog(e.target.value)}
              placeholder="What changed and why"
              className="mt-1 w-full"
            />
          </label>
        </div>

        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="text-xs text-text-secondary">
              Monthly price (ETB){customPricing ? ' — custom pricing, optional' : ''}
            </span>
            <Input
              type="number" min="0" step="0.01"
              value={priceEtb}
              onChange={(e) => setPriceEtb(e.target.value)}
              placeholder="required to publish"
              className="mt-1 w-full"
            />
          </label>
          <label className="block">
            <span className="text-xs text-text-secondary">Annual price (ETB, optional)</span>
            <Input
              type="number" min="0" step="0.01"
              value={priceEtbAnnual}
              onChange={(e) => setPriceEtbAnnual(e.target.value)}
              className="mt-1 w-full"
            />
          </label>
        </div>

        <div>
          <div className="flex items-center justify-between mb-1">
            <span className="text-xs text-text-secondary">
              Benefits ({changedCount} changed{baseline ? ` vs v${baseline.version}` : ''})
            </span>
            {reduced.length > 0 && (
              <span className="inline-flex items-center gap-1 text-[11px] text-warning">
                <AlertTriangle className="w-3 h-3" />
                takes away: {reduced.slice(0, 3).join(', ')}
                {reduced.length > 3 ? ` +${reduced.length - 3} more` : ''}
              </span>
            )}
          </div>
          <div className="border border-white/10 rounded-md max-h-72 overflow-y-auto">
            {catalogQuery.isLoading || !baselineLoaded ? (
              <div className="p-3"><Skeleton className="h-20" /></div>
            ) : (
              categories.map(([category, keys]) => (
                <div key={category} className="border-b border-white/5 last:border-0">
                  <p className="px-3 pt-2 pb-1 text-[11px] uppercase tracking-wider text-text-secondary">
                    {category}
                  </p>
                  {keys.map((k) => (
                    <div
                      key={k.key}
                      className={`flex items-center justify-between gap-3 px-3 py-1.5 ${
                        ents[k.key] !== undefined
                        && baseline?.entitlements[k.key] !== ents[k.key]
                          ? 'bg-primary/5' : ''
                      }`}
                    >
                      <div className="min-w-0">
                        <p className="text-xs font-medium truncate">
                          <code>{k.key}</code>
                          {baseline?.entitlements[k.key] !== undefined
                            && baseline?.entitlements[k.key] !== ents[k.key] && (
                            <span className="text-text-secondary">
                              {' '}(was {formatScalar(baseline.entitlements[k.key])})
                            </span>
                          )}
                        </p>
                        <p className="text-[11px] text-text-secondary truncate">{k.description}</p>
                      </div>
                      {k.type === 'BOOLEAN' ? (
                        <Select
                          value={ents[k.key] === undefined ? '' : ents[k.key] ? 'true' : 'false'}
                          onChange={(e) => {
                            const v = e.target.value;
                            setEnts((cur) => {
                              const next = { ...cur };
                              if (v === '') delete next[k.key];
                              else next[k.key] = v === 'true';
                              return next;
                            });
                          }}
                          className="w-24 shrink-0"
                          aria-label={k.key}
                        >
                          <option value="">unset</option>
                          <option value="true">on</option>
                          <option value="false">off</option>
                        </Select>
                      ) : (
                        <Input
                          type="number" min="-1"
                          value={ents[k.key] === undefined ? '' : String(ents[k.key])}
                          onChange={(e) => {
                            const raw = e.target.value;
                            setEnts((cur) => {
                              const next = { ...cur };
                              if (raw === '') delete next[k.key];
                              else next[k.key] = Number(raw);
                              return next;
                            });
                          }}
                          placeholder="unset"
                          className="w-24 shrink-0"
                          aria-label={k.key}
                        />
                      )}
                    </div>
                  ))}
                </div>
              ))
            )}
          </div>
          <p className="text-[11px] text-text-secondary mt-1">
            <code>-1</code> = unlimited. A key left unset behaves as if the plan never granted it.
          </p>
        </div>

        {mutation.isError && (
          <p className="text-xs text-error">
            {friendlyError(mutation.error, 'Could not save the version')}
          </p>
        )}

        <div className="flex justify-end gap-2">
          <Button variant="ghost" onClick={onClose}>Cancel</Button>
          <Button
            onClick={() => mutation.mutate()}
            loading={mutation.isPending}
            disabled={!canSubmit}
          >
            {state.mode === 'create' ? 'Create draft' : 'Save draft'}
          </Button>
        </div>
      </div>
    </Modal>
  );
}

// ── apply (migrate subscribers) ────────────────────────────────────────────────

function ApplyModal({
  plan, version, onClose, onApplied,
}: {
  plan: PlanGroup;
  version: PlanVersionRow;
  onClose: () => void;
  onApplied: () => void;
}) {
  const subsQuery = useQuery({
    queryKey: ['plan-subscribers', plan.plan.id],
    queryFn: () => plansApi.subscribers(plan.plan.id),
  });
  const byVersion = new Map<number, { total: number; statuses: string[] }>();
  for (const r of subsQuery.data?.data?.byVersion ?? []) {
    const cur = byVersion.get(r.version) ?? { total: 0, statuses: [] };
    cur.total += r.count;
    cur.statuses.push(`${r.count} ${r.status.toLowerCase()}`);
    byVersion.set(r.version, cur);
  }
  const older = [...byVersion.entries()]
    .filter(([v]) => v < version.version)
    .sort((a, b) => b[0] - a[0]);
  const toMigrate = older.reduce((sum, [, r]) => sum + r.total, 0);
  const isBreaking = version.changeType === 'BREAKING';
  const [confirmBreaking, setConfirmBreaking] = useState(false);

  const mutation = useMutation({
    mutationFn: () => plansApi.applyVersion(plan.plan.id, version.version, isBreaking),
    onSuccess: onApplied,
  });

  return (
    <Modal
      open
      onClose={onClose}
      title={`Move subscribers onto v${version.version} of ${plan.plan.name}`}
    >
      <div className="space-y-4">
        <p className="text-sm text-text-secondary">
          Publishing did not touch existing subscribers — each stays on the version
          they signed up on until renewal. This moves everyone pinned to an older
          version of this plan onto v{version.version} now.
        </p>

        <div className="border border-white/10 rounded-md divide-y divide-white/5">
          {subsQuery.isLoading ? (
            <div className="p-3"><Skeleton className="h-8" /></div>
          ) : older.length === 0 ? (
            <p className="p-3 text-xs text-text-secondary">
              Nobody is pinned to an older version — there is nothing to migrate.
            </p>
          ) : (
            older.map(([v, r]) => (
              <div key={v} className="flex items-center justify-between px-3 py-2 text-sm">
                <span>v{v}</span>
                <span className="text-xs text-text-secondary">{r.statuses.join(' · ')}</span>
                <span className="font-medium">{r.total}</span>
              </div>
            ))
          )}
        </div>

        {isBreaking && (
          <label className="flex items-start gap-2 text-sm">
            <input
              type="checkbox"
              checked={confirmBreaking}
              onChange={(e) => setConfirmBreaking(e.target.checked)}
              className="mt-1"
            />
            <span>
              v{version.version} is <strong>breaking</strong> — it removes or reduces a
              benefit. I want every subscriber above moved onto it anyway.
            </span>
          </label>
        )}

        {mutation.isError && (
          <p className="text-xs text-error">
            {friendlyError(mutation.error, 'Could not move subscribers')}
          </p>
        )}
        {mutation.isSuccess && (
          <p className="text-xs text-success">
            Moved {mutation.data.data.migrated} subscriber
            {mutation.data.data.migrated === 1 ? '' : 's'} onto v{version.version}.
          </p>
        )}

        <div className="flex justify-end gap-2">
          <Button variant="ghost" onClick={onClose}>
            {mutation.isSuccess ? 'Close' : 'Cancel'}
          </Button>
          {!mutation.isSuccess && (
            <Button
              onClick={() => mutation.mutate()}
              loading={mutation.isPending}
              disabled={toMigrate === 0 || (isBreaking && !confirmBreaking)}
            >
              Move {toMigrate} subscriber{toMigrate === 1 ? '' : 's'}
            </Button>
          )}
        </div>
      </div>
    </Modal>
  );
}
