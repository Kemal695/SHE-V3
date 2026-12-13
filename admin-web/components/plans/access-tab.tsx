'use client';

// =============================================================================
// Plans & Benefits — Customer access
// =============================================================================
// The support question this tab answers: "What can THIS customer do right now,
// and why?" — then lets an operator change one key without touching the plan.
//
// Before this screen the entitlements page listed the first 100 customers in a
// dropdown, asked for a raw UUID to create an override, and showed every
// override in the tenant in one unfiltered table. Finding a customer beyond
// the first page was impossible, and granting a bonus felt like editing a
// database. This tab is rebuilt around the customer:
//
//   search    by name, email or phone (server-side, so all customers match)
//   read      the plan they are on, every benefit and where each value came
//             from, the bonuses on top, and the support exceptions
//   change    a guided "Add a benefit" flow: pick the benefit in plain words,
//             choose the change, see the before → after, set an expiry
//   audit     the exceptions table, filtered to this customer by default
// =============================================================================

import { useDeferredValue, useMemo, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import {
  ChevronRight, Gift, Plus, RefreshCw, Search,
  ShieldCheck, UserCog, Users as UsersIcon, X,
} from 'lucide-react';
import { usersApi } from '@/lib/api';
import { friendlyError } from '@/lib/api/errors';
import {
  entitlementsApi,
  needsApproval,
  NUMERIC_OPERATIONS,
  quotaApi,
  quotaBlocksFeature,
  VALUELESS_OPERATIONS,
  type CatalogKey,
  type CreateOverrideBody,
  type EntitlementScalar,
  type EntitlementSnapshot,
  type GrantRow,
  type LineageSource,
  type OverrideOperation,
  type OverrideRow,
  type OverrideStatus,
  type PlanSnapshot,
} from '@/lib/api/entitlements';
import {
  categoryLabel,
  formatScalar,
  groupByCategory,
  keyLabel,
  keyMatches,
  OPERATION_LABELS,
  operationsFor,
} from '@/lib/entitlement-labels';
import type { User } from '@/lib/types';
import {
  Badge, Button, Card, CardBody, CardHeader, EmptyState, ErrorState, Input,
  Modal, Select, Skeleton,
} from '@/lib/components/ui';

// ── presentation ─────────────────────────────────────────────────────────────

const SOURCE_LABEL: Record<LineageSource, string> = {
  PLAN: 'Plan',
  FREE_FALLBACK: 'Free fallback',
  OVERRIDE: 'Support exception',
  CAMPAIGN: 'Giveaway',
};

const SOURCE_VARIANT: Record<LineageSource, 'primary' | 'neutral' | 'warning' | 'success'> = {
  PLAN: 'primary',
  FREE_FALLBACK: 'neutral',
  OVERRIDE: 'warning',
  CAMPAIGN: 'success',
};

const STATUS_VARIANT: Record<string, 'success' | 'warning' | 'neutral' | 'error'> = {
  ACTIVE: 'success',
  SUPERSEDED: 'neutral',
  CANCELED: 'error',
  EXPIRED: 'warning',
};

const PLAN_STATUS_LABEL: Record<string, string> = {
  ACTIVE: 'Active',
  TRIALING: 'Trial',
  CANCELED: 'Cancelled',
  PAST_DUE: 'Payment past due',
  EXPIRED: 'Expired',
  PAUSED: 'Paused',
};

const GRANT_SOURCE_LABEL: Record<GrantRow['source'], string> = {
  OVERRIDE: 'Support bonus',
  CAMPAIGN: 'Giveaway',
};

function shortId(id: string | null | undefined): string {
  return id ? `${id.slice(0, 8)}…` : '—';
}

function formatDate(iso: string | null | undefined): string {
  if (!iso) return '—';
  const d = new Date(iso);
  return Number.isNaN(d.getTime()) ? iso : d.toLocaleDateString();
}

function toLocalInput(d: Date): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function initialOf(u: User | null): string {
  const name = u?.full_name?.trim();
  if (name) return name.slice(0, 1).toUpperCase();
  return (u?.email ?? '?').slice(0, 1).toUpperCase();
}

function planStatus(plan: PlanSnapshot | undefined): { label: string; variant: 'success' | 'warning' | 'error' | 'neutral' } {
  if (!plan) return { label: '—', variant: 'neutral' };
  if (plan.isFree && !plan.status) return { label: 'Free plan', variant: 'neutral' };
  const status = plan.status ?? '';
  const label = PLAN_STATUS_LABEL[status] ?? (status || 'Free plan');
  const variant = status === 'ACTIVE' || status === 'TRIALING' ? 'success'
    : status === 'PAST_DUE' || status === 'CANCELED' ? 'warning'
      : status === 'EXPIRED' || status === 'PAUSED' ? 'error'
        : 'neutral';
  return { label, variant };
}

/** What the change will do, in "before → after" form. */
function previewChange(
  current: EntitlementScalar | undefined,
  operation: OverrideOperation,
  value: string,
  booleanKey: boolean,
): string {
  const show = (v: EntitlementScalar | null | undefined) =>
    v === undefined || v === null ? '—' : formatScalar(v);
  switch (operation) {
    case 'ENABLE': return `${show(current)} → on`;
    case 'DISABLE': return `${show(current)} → off`;
    case 'SET_UNLIMITED': return `${show(current)} → unlimited`;
    case 'INCREASE': {
      if (typeof current !== 'number') return `${show(current)} → +${value || '?'}`;
      return `${show(current)} → ${current === -1 ? 'unlimited' : current + Number(value)}`;
    }
    case 'DECREASE': {
      if (typeof current !== 'number') return `${show(current)} → −${value || '?'}`;
      return `${show(current)} → ${current === -1 ? 'unlimited' : Math.max(0, current - Number(value))}`;
    }
    default:
      return `${show(current)} → ${booleanKey ? (value === 'true' ? 'on' : 'off') : formatScalar(Number(value))}`;
  }
}

// ── tab ──────────────────────────────────────────────────────────────────────

export function AccessTab({
  initialCustomerId,
  onCustomerChange,
}: {
  initialCustomerId: string;
  /** Keeps ?customer= in the URL so the screen is linkable and reloadable. */
  onCustomerChange: (id: string) => void;
}) {
  const [customerId, setCustomerId] = useState(initialCustomerId);
  const [showCreate, setShowCreate] = useState(false);

  const userQuery = useQuery({
    queryKey: ['user', customerId],
    queryFn: () => usersApi.get(customerId),
    enabled: customerId.length > 0,
  });
  const user = userQuery.data?.data ?? null;

  return (
    <div className="space-y-6">
      <Card>
        <CardHeader>
          <div className="flex flex-wrap items-center gap-3">
            <UserCog className="w-4 h-4 text-primary" />
            <span className="text-sm font-medium">Find a customer</span>
            <span className="text-xs text-text-secondary">
              search by name, email or phone number
            </span>
          </div>
        </CardHeader>
        <CardBody>
          <CustomerPicker
            selected={user}
            onSelect={(u) => {
              setCustomerId(u.id);
              onCustomerChange(u.id);
            }}
            onClear={() => {
              setCustomerId('');
              onCustomerChange('');
            }}
          />
        </CardBody>
      </Card>

      {!customerId ? (
        <Card>
          <CardBody>
            <EmptyState
              icon={UsersIcon}
              title="No customer selected"
              description="Search above to see the plan they are on, every benefit they hold, the bonuses on top and the support exceptions that changed it."
            />
          </CardBody>
        </Card>
      ) : (
        <CustomerPanel
          customerId={customerId}
          user={user}
          userLoading={userQuery.isLoading}
          onAddBenefit={() => setShowCreate(true)}
        />
      )}

      <OverridesCard customerId={customerId} />

      {showCreate && customerId && (
        <CreateOverrideModal
          customerId={customerId}
          customerLabel={user?.full_name?.trim() || user?.email || customerId}
          tenantId={user?.tenant_id ?? ''}
          onClose={() => setShowCreate(false)}
          onCreated={() => setShowCreate(false)}
        />
      )}
    </div>
  );
}

// ── customer search ──────────────────────────────────────────────────────────

function CustomerPicker({
  selected,
  onSelect,
  onClear,
}: {
  selected: User | null;
  onSelect: (u: User) => void;
  /** Puts the search box back so a different customer can be picked. */
  onClear: () => void;
}) {
  const [query, setQuery] = useState('');
  const deferred = useDeferredValue(query.trim());
  const [open, setOpen] = useState(false);

  const searchQuery = useQuery({
    queryKey: ['user-search', deferred],
    queryFn: () => usersApi.search(deferred, 20),
    enabled: deferred.length > 0,
  });

  const results = searchQuery.data?.data ?? [];

  if (selected) {
    return (
      <div className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-white/10 bg-white/5 px-3 py-2">
        <div className="flex items-center gap-3">
          <div className="flex h-9 w-9 items-center justify-center rounded-full bg-primary/15 text-sm font-semibold text-primary">
            {initialOf(selected)}
          </div>
          <div>
            <p className="text-sm font-medium">
              {selected.full_name?.trim() || selected.email}
            </p>
            <p className="text-xs text-text-secondary">
              {selected.full_name?.trim() ? selected.email : ''}
              {selected.phone_number ? ` · ${selected.phone_number}` : ''}
            </p>
          </div>
        </div>
        <Button
          variant="ghost"
          size="sm"
          onClick={() => {
            setQuery('');
            setOpen(true);
            onClear();
          }}
        >
          <Search className="w-3.5 h-3.5" /> Change customer
        </Button>
      </div>
    );
  }

  return (
    <div className="relative">
      <div className="relative">
        <Search className="pointer-events-none absolute left-3 top-1/2 w-4 h-4 -translate-y-1/2 text-text-secondary" />
        <Input
          value={query}
          onChange={(e) => {
            setQuery(e.target.value);
            setOpen(true);
          }}
          onFocus={() => setOpen(true)}
          onBlur={() => setTimeout(() => setOpen(false), 150)}
          onKeyDown={(e) => { if (e.key === 'Escape') setOpen(false); }}
          placeholder="Type a name, email or phone — e.g. abebe or abebe@she.et"
          className="pl-9"
          aria-label="Search customers"
          autoFocus
        />
      </div>
      {open && deferred.length > 0 && (
        <div
          className="absolute z-20 mt-1 w-full overflow-hidden rounded-lg border border-white/10 bg-surface shadow-xl"
          onMouseDown={(e) => e.preventDefault()}
        >
          {searchQuery.isLoading ? (
            <div className="p-3"><Skeleton className="h-8" /></div>
          ) : searchQuery.isError ? (
            <p className="p-3 text-xs text-error">
              {friendlyError(searchQuery.error, 'Search failed')}
            </p>
          ) : results.length === 0 ? (
            <p className="p-3 text-xs text-text-secondary">
              No customer matches “{deferred}”.
            </p>
          ) : (
            <ul role="listbox" aria-label="Customers">
              {results.map((u) => (
                <li key={u.id} role="option" aria-selected={false}>
                  <button
                    type="button"
                    className="flex w-full items-center gap-3 px-3 py-2 text-left hover:bg-white/5"
                    onClick={() => {
                      onSelect(u);
                      setQuery('');
                      setOpen(false);
                    }}
                  >
                    <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-primary/10 text-xs font-semibold text-primary">
                      {initialOf(u)}
                    </span>
                    <span className="min-w-0">
                      <span className="block truncate text-sm">
                        {u.full_name?.trim() || u.email}
                      </span>
                      <span className="block truncate text-xs text-text-secondary">
                        {u.full_name?.trim() ? u.email : ''}
                        {u.phone_number ? ` · ${u.phone_number}` : ''}
                      </span>
                    </span>
                  </button>
                </li>
              ))}
            </ul>
          )}
        </div>
      )}
    </div>
  );
}

// ── customer panel ───────────────────────────────────────────────────────────

function CustomerPanel({
  customerId,
  user,
  userLoading,
  onAddBenefit,
}: {
  customerId: string;
  user: User | null;
  userLoading: boolean;
  onAddBenefit: () => void;
}) {
  const snapshotQuery = useQuery({
    queryKey: ['entitlements', customerId],
    queryFn: () => entitlementsApi.customer(customerId),
  });
  const catalogQuery = useQuery({
    queryKey: ['entitlement-catalog'],
    queryFn: () => entitlementsApi.catalog(),
  });
  const overridesQuery = useQuery({
    queryKey: ['entitlement-overrides'],
    queryFn: () => entitlementsApi.listOverrides(),
  });

  const catalog = useMemo<CatalogKey[]>(() => catalogQuery.data?.data ?? [], [catalogQuery.data]);
  const overrides = useMemo<OverrideRow[]>(
    () => overridesQuery.data?.data ?? [],
    [overridesQuery.data],
  );

  const snapshot = snapshotQuery.data;
  const plan = snapshot?.plan;
  const status = planStatus(plan);

  if (snapshotQuery.isLoading) {
    return <Card><CardBody><Skeleton className="h-64" /></CardBody></Card>;
  }
  if (snapshotQuery.isError) {
    return (
      <Card>
        <CardBody>
          <ErrorState
            message={friendlyError(snapshotQuery.error, 'Could not load this customer')}
            onRetry={() => snapshotQuery.refetch()}
          />
        </CardBody>
      </Card>
    );
  }

  return (
    <>
      <Card>
        <CardBody>
          <div className="flex flex-wrap items-start justify-between gap-4">
            <div className="flex items-start gap-3">
              <div className="flex h-11 w-11 items-center justify-center rounded-xl bg-primary/15 text-base font-semibold text-primary">
                {initialOf(user)}
              </div>
              <div>
                <div className="flex flex-wrap items-center gap-2">
                  <h2 className="text-lg font-semibold">
                    {userLoading ? '…' : (user?.full_name?.trim() || user?.email || 'Customer')}
                  </h2>
                  {/* A paid plan shows both its name and its lifecycle; the Free
                      fallback has no lifecycle, and "Free plan · Free" says the
                      same thing twice. */}
                  {plan?.status && <Badge variant={status.variant}>{status.label}</Badge>}
                  {plan && <Badge variant="primary">{plan.name}</Badge>}
                </div>
                <p className="mt-0.5 text-xs text-text-secondary">
                  {user?.email}
                  {user?.phone_number ? ` · ${user.phone_number}` : ''}
                  {plan?.periodEnd ? ` · renews ${formatDate(plan.periodEnd)}` : ''}
                </p>
              </div>
            </div>
            <div className="flex items-center gap-2">
              <Button
                variant="ghost"
                size="sm"
                onClick={() => snapshotQuery.refetch()}
                title="Re-evaluate the entitlements from the current plan, bonuses and exceptions"
              >
                <RefreshCw className="w-3.5 h-3.5" /> Re-evaluate
              </Button>
              <Button size="sm" onClick={onAddBenefit}>
                <Plus className="w-4 h-4" /> Add a benefit
              </Button>
            </div>
          </div>
          {plan?.source && (
            <p className="mt-2 text-xs text-text-secondary">
              Plan source: <code>{plan.source}</code>
              {plan.legacyPlan ? <> · code <code>{plan.legacyPlan}</code></> : null}
              {snapshot?.warnings?.length ? (
                <span className="text-warning"> · {snapshot.warnings.length} warning(s) — see below</span>
              ) : null}
            </p>
          )}
        </CardBody>
      </Card>

      <BonusesAndExceptions
        customerId={customerId}
        grants={snapshot?.grants ?? []}
        overrides={overrides.filter((o) => o.scopeId === customerId)}
      />

      <BenefitsTable
        catalog={catalog}
        snapshot={snapshot}
        loading={catalogQuery.isLoading}
        error={catalogQuery.isError ? friendlyError(catalogQuery.error, 'Could not load the benefit catalog') : null}
        onRetry={() => catalogQuery.refetch()}
      />

      <ConformanceCard customerId={customerId} />
    </>
  );
}

// ── bonuses + exceptions ─────────────────────────────────────────────────────

function BonusesAndExceptions({
  customerId,
  grants,
  overrides,
}: {
  customerId: string;
  grants: GrantRow[];
  overrides: OverrideRow[];
}) {
  const queryClient = useQueryClient();
  const cancelMutation = useMutation({
    mutationFn: (id: string) => entitlementsApi.cancelOverride(id),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['entitlement-overrides'] });
      queryClient.invalidateQueries({ queryKey: ['entitlements', customerId] });
      queryClient.invalidateQueries({ queryKey: ['campaigns'] });
    },
  });

  return (
    <div className="grid grid-cols-1 gap-6 xl:grid-cols-2">
      <Card>
        <CardHeader>
          <div className="flex items-center gap-2">
            <Gift className="w-4 h-4 text-success" />
            <span className="text-sm font-medium">Bonuses on top of the plan</span>
            <span className="ml-auto text-xs text-text-secondary">{grants.length} active</span>
          </div>
        </CardHeader>
        <CardBody>
          {grants.length === 0 ? (
            <p className="text-xs text-text-secondary">
              Nothing extra — this customer has exactly their plan.
            </p>
          ) : (
            <ul className="space-y-2">
              {grants.map((g, i) => (
                <li
                  key={`${g.source}-${g.key}-${i}`}
                  className="rounded-lg border border-white/10 bg-white/5 px-3 py-2"
                >
                  <div className="flex flex-wrap items-center gap-2">
                    <Badge variant={g.source === 'CAMPAIGN' ? 'success' : 'warning'}>
                      {GRANT_SOURCE_LABEL[g.source]}
                    </Badge>
                    <span className="text-sm font-medium">{keyLabel(g.key)}</span>
                    <code className="text-[11px] text-text-secondary">{g.key}</code>
                  </div>
                  <p className="mt-1 text-xs text-text-secondary">
                    {g.value !== null && g.value !== undefined
                      ? `${formatScalar(g.value)}${g.operation && g.operation !== 'REPLACE' && g.operation !== 'TEMPORARY_GRANT' && g.operation !== 'ENABLE' ? ` (${OPERATION_LABELS[g.operation].toLowerCase()})` : ''}`
                      : OPERATION_LABELS[g.operation as OverrideOperation] ?? 'granted'}
                    {g.name ? ` · ${g.name}` : ''}
                    {g.reason ? ` · ${g.reason}` : ''}
                  </p>
                  <p className="text-[11px] text-text-secondary">
                    granted {formatDate(g.grantedAt)}
                    {g.expiresAt ? ` · until ${formatDate(g.expiresAt)}` : ' · no expiry'}
                  </p>
                </li>
              ))}
            </ul>
          )}
        </CardBody>
      </Card>

      <Card>
        <CardHeader>
          <div className="flex items-center gap-2">
            <ShieldCheck className="w-4 h-4 text-warning" />
            <span className="text-sm font-medium">Support exceptions</span>
            <span className="ml-auto text-xs text-text-secondary">{overrides.length} total</span>
          </div>
        </CardHeader>
        <CardBody>
          {overrides.length === 0 ? (
            <p className="text-xs text-text-secondary">
              No support override — every value comes from the plan or a giveaway.
            </p>
          ) : (
            <ul className="space-y-2">
              {overrides.map((o) => (
                <li key={o.id} className="rounded-lg border border-white/10 bg-white/5 px-3 py-2">
                  <div className="flex flex-wrap items-center gap-2">
                    <Badge variant={STATUS_VARIANT[o.status] ?? 'neutral'}>{o.status}</Badge>
                    <span className="text-sm font-medium">{keyLabel(o.entitlementKey)}</span>
                    <span className="text-xs text-text-secondary">
                      {OPERATION_LABELS[o.operation]}
                      {o.value !== null && o.value !== undefined ? ` ${formatScalar(o.value)}` : ''}
                    </span>
                  </div>
                  <p className="mt-1 text-xs text-text-secondary">
                    {o.reason || 'no reason recorded'}
                    {o.expiresAt ? ` · until ${formatDate(o.expiresAt)}` : ' · permanent'}
                  </p>
                  {o.status === 'ACTIVE' && (
                    <div className="mt-2">
                      <Button
                        variant="ghost"
                        size="sm"
                        loading={cancelMutation.isPending && cancelMutation.variables === o.id}
                        onClick={() => {
                          if (!window.confirm(
                            `Cancel this ${keyLabel(o.entitlementKey)} exception?\n\n` +
                            'The customer immediately goes back to their plan value.')) return;
                          cancelMutation.mutate(o.id);
                        }}
                      >
                        <X className="w-3.5 h-3.5" /> Cancel exception
                      </Button>
                    </div>
                  )}
                </li>
              ))}
            </ul>
          )}
        </CardBody>
      </Card>
    </div>
  );
}

// ── benefits table ───────────────────────────────────────────────────────────

function BenefitsTable({
  catalog,
  snapshot,
  loading,
  error,
  onRetry,
}: {
  catalog: CatalogKey[];
  snapshot: EntitlementSnapshot | undefined;
  loading: boolean;
  error: string | null;
  onRetry: () => void;
}) {
  const [category, setCategory] = useState('all');
  const [search, setSearch] = useState('');

  const effective = snapshot?.effective ?? {};
  const lineage = snapshot?.lineage ?? {};

  const groups = useMemo(() => {
    const filtered = catalog.filter((k) =>
      (category === 'all' || k.category === category) && keyMatches(k, search));
    return groupByCategory(filtered);
  }, [catalog, category, search]);

  const rowsCount = groups.reduce((n, [, keys]) => n + keys.length, 0);

  return (
    <Card className="overflow-hidden">
      <CardHeader>
        <div className="flex flex-wrap items-center gap-3">
          <span className="text-sm font-medium">Every benefit</span>
          <span className="text-xs text-text-secondary">
            {rowsCount} of {catalog.length} keys
          </span>
          <div className="ml-auto flex flex-wrap items-center gap-2">
            <Select
              value={category}
              onChange={(e) => setCategory(e.target.value)}
              className="w-44"
              aria-label="Category filter"
            >
              <option value="all">All categories</option>
              {[...new Set(catalog.map((k) => k.category))].map((c) => (
                <option key={c} value={c}>{categoryLabel(c)}</option>
              ))}
            </Select>
            <Input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Filter benefits…"
              className="w-48"
              aria-label="Filter benefits"
            />
          </div>
        </div>
      </CardHeader>
      {loading ? (
        <CardBody><Skeleton className="h-32" /></CardBody>
      ) : error ? (
        <CardBody><ErrorState message={error} onRetry={onRetry} /></CardBody>
      ) : (
        <div className="max-h-[30rem] overflow-y-auto">
          {groups.map(([cat, keys]) => (
            <div key={cat} className="border-b border-white/5 last:border-0">
              <p className="sticky top-0 z-10 bg-surface px-5 py-2 text-[11px] font-medium uppercase tracking-wider text-text-secondary">
                {categoryLabel(cat)}
              </p>
              <table className="w-full text-sm">
                <tbody>
                  {keys.map((k) => {
                    const value = effective[k.key] ?? (k.type === 'BOOLEAN' ? false : 0);
                    const line = lineage[k.key];
                    const missing = !(k.key in effective);
                    return (
                      <tr key={k.key} className="border-t border-white/5 first:border-0 hover:bg-white/5">
                        <td className="w-[45%] p-3 pl-5">
                          <p className="font-medium">{keyLabel(k.key)}</p>
                          <p className="text-[11px] text-text-secondary">
                            <code>{k.key}</code> · {k.description}
                          </p>
                        </td>
                        <td className="p-3 font-medium">{formatScalar(value)}</td>
                        <td className="p-3">
                          {missing ? (
                            <Badge variant="neutral">Not in plan</Badge>
                          ) : line ? (
                            <Badge variant={SOURCE_VARIANT[line.source]}>{SOURCE_LABEL[line.source]}</Badge>
                          ) : (
                            <Badge variant="neutral">—</Badge>
                          )}
                        </td>
                        <td className="p-3 text-xs text-text-secondary">
                          {line?.reason
                            ?? (line?.source === 'OVERRIDE' ? `exception ${shortId(line.sourceId)}`
                              : line?.source === 'CAMPAIGN' ? `giveaway ${shortId(line.sourceId)}` : '')}
                        </td>
                      </tr>
                    );
                  })}
                </tbody>
              </table>
            </div>
          ))}
        </div>
      )}
    </Card>
  );
}

// ── plan conformance (V53) ───────────────────────────────────────────────────

const QUOTA_STATE_VARIANT: Record<string, 'success' | 'warning' | 'error'> = {
  WITHIN: 'success',
  GRACE: 'warning',
  ENFORCED: 'error',
};

function formatDay(iso: string | null): string {
  if (!iso) return '—';
  return new Date(iso).toLocaleDateString(undefined, {
    year: 'numeric', month: 'short', day: 'numeric',
  });
}

/**
 * Does this customer's EXISTING footprint match their plan? SEC-06 blocks new
 * over-quota creates; the sweep (nightly at 03:30 UTC, or "Run sweep now")
 * pauses the excess after the grace window.
 */
function ConformanceCard({ customerId }: { customerId: string }) {
  const queryClient = useQueryClient();

  const quotaQuery = useQuery({
    queryKey: ['quota', customerId],
    queryFn: () => quotaApi.customer(customerId),
  });
  const sweepMutation = useMutation({
    mutationFn: () => quotaApi.sweep(customerId),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['quota', customerId] }),
  });
  const releaseMutation = useMutation({
    mutationFn: (key: string) => quotaApi.release(customerId, key),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['quota', customerId] }),
  });

  const quota = quotaQuery.data;
  const interesting = quota?.keys.filter((k) =>
    k.state !== 'WITHIN' || k.limit != null && k.active > 0) ?? [];

  return (
    <Card>
      <CardHeader>
        <div className="flex flex-wrap items-center gap-3">
          <ShieldCheck className="w-4 h-4 text-primary" />
          <span className="text-sm font-medium">Plan conformance</span>
          {quota && (
            <Badge variant={quota.mode === 'enforce' ? 'success' : quota.mode === 'shadow' ? 'warning' : 'neutral'}>
              sweep: {quota.mode}
            </Badge>
          )}
          {quota && <span className="text-xs text-text-secondary">grace {quota.graceDays} days</span>}
          <div className="ml-auto">
            <Button
              variant="ghost"
              size="sm"
              disabled={sweepMutation.isPending}
              onClick={() => sweepMutation.mutate()}
            >
              <RefreshCw className={`w-3.5 h-3.5 ${sweepMutation.isPending ? 'animate-spin' : ''}`} />
              Run sweep now
            </Button>
          </div>
        </div>
      </CardHeader>
      <CardBody>
        {quotaQuery.isLoading ? (
          <div className="space-y-2">{[1, 2, 3].map((i) => <Skeleton key={i} className="h-9" />)}</div>
        ) : quotaQuery.isError ? (
          <ErrorState
            message={friendlyError(quotaQuery.error, 'Could not load the conformance status')}
            onRetry={() => quotaQuery.refetch()}
          />
        ) : !quota ? null : (
          <>
            {quota.mode !== 'enforce' && (
              <p className="mb-3 text-xs text-warning">
                The sweep is in <strong>{quota.mode}</strong> mode — over-quota resources are only
                reported, nothing pauses. Set <code>ENT_CHECK_SWEEP_MODE=enforce</code> to enforce.
              </p>
            )}
            {sweepMutation.data && (
              <div className="mb-3 rounded-md border border-white/10 bg-white/5 p-2 text-xs">
                Sweep result:{' '}
                {sweepMutation.data.outcomes
                  .map((o) =>
                    `${o.key}: ${o.state}` +
                    (o.lockedNow > 0 ? ` (${o.lockedNow} paused)` : '') +
                    (o.released > 0 ? ` (${o.released} released)` : ''))
                  .join(' · ')}
              </div>
            )}
            {sweepMutation.isError && (
              <p className="mb-3 text-xs text-error">
                {friendlyError(sweepMutation.error, 'The sweep failed')}
              </p>
            )}
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="border-b border-white/5 text-xs uppercase tracking-wider text-text-secondary">
                    <th className="text-left p-3 font-medium">Resource</th>
                    <th className="text-left p-3 font-medium">Plan limit</th>
                    <th className="text-left p-3 font-medium">Active</th>
                    <th className="text-left p-3 font-medium">Paused</th>
                    <th className="text-left p-3 font-medium">State</th>
                    <th className="text-left p-3 font-medium">Window</th>
                    <th className="text-left p-3 font-medium" />
                  </tr>
                </thead>
                <tbody>
                  {(interesting.length > 0 ? interesting : quota.keys).map((k) => (
                    <tr key={k.key} className="border-b border-white/5 last:border-0 align-top">
                      <td className="p-3">
                        <div className="font-medium">{keyLabel(k.key)}</div>
                        <code className="text-[11px] text-text-secondary">{k.key}</code>
                        {k.resources.length > 0 && (
                          <details className="mt-1">
                            <summary className="cursor-pointer text-xs text-text-secondary">
                              {k.resources.length} resource{k.resources.length === 1 ? '' : 's'}
                            </summary>
                            <ul className="mt-1 space-y-1">
                              {k.resources.map((r) => (
                                <li key={r.id} className="flex flex-wrap items-center gap-2 text-xs">
                                  <span>{r.name}</span>
                                  {r.locked && <Badge variant="error">paused</Badge>}
                                  {r.keeper && <Badge variant="success">keeper</Badge>}
                                </li>
                              ))}
                            </ul>
                          </details>
                        )}
                      </td>
                      <td className="p-3">{k.limit == null ? 'Unlimited' : k.limit}</td>
                      <td className="p-3">
                        {k.active}
                        {k.limit != null && <span className="text-text-secondary"> / {k.limit}</span>}
                      </td>
                      <td className="p-3">
                        {k.locked > 0 ? <span className="text-error">{k.locked}</span> : '0'}
                      </td>
                      <td className="p-3">
                        <Badge variant={QUOTA_STATE_VARIANT[k.state]}>{k.state}</Badge>
                      </td>
                      <td className="p-3 text-xs text-text-secondary">
                        {k.state === 'GRACE'
                          ? `grace until ${formatDay(k.graceUntil)}`
                          : k.state === 'ENFORCED'
                            ? `over since ${formatDay(k.overSince)}`
                            : '—'}
                      </td>
                      <td className="p-3">
                        {k.locked > 0 && (
                          <Button
                            variant="ghost"
                            size="sm"
                            disabled={releaseMutation.isPending}
                            onClick={() => releaseMutation.mutate(k.key)}
                            title="Release the pauses for this key. If the customer is still over quota, the next sweep starts a fresh grace window."
                          >
                            Release
                          </Button>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            <p className="mt-3 text-xs text-text-secondary">
              Paused resources are never deleted — they auto-release the moment the customer is
              back within their plan (upgrade, a new giveaway, or deleting others). The customer
              chooses which resources survive from the app.
            </p>
          </>
        )}
      </CardBody>
    </Card>
  );
}

// ── all exceptions (audit view) ──────────────────────────────────────────────

function OverridesCard({ customerId }: { customerId: string }) {
  const queryClient = useQueryClient();
  const [onlyThis, setOnlyThis] = useState(true);
  const [status, setStatus] = useState<OverrideStatus | ''>('');
  const [search, setSearch] = useState('');

  const overridesQuery = useQuery({
    queryKey: ['entitlement-overrides'],
    queryFn: () => entitlementsApi.listOverrides(),
  });
  const cancelMutation = useMutation({
    mutationFn: (id: string) => entitlementsApi.cancelOverride(id),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['entitlement-overrides'] });
      queryClient.invalidateQueries({ queryKey: ['entitlements'] });
    },
  });

  const all = overridesQuery.data?.data ?? [];
  const rows = all.filter((o) => {
    if (onlyThis && customerId && o.scopeId !== customerId) return false;
    if (status && o.status !== status) return false;
    if (search && !keyLabel(o.entitlementKey).toLowerCase().includes(search.toLowerCase())
      && !o.entitlementKey.toLowerCase().includes(search.toLowerCase())) return false;
    return true;
  });

  return (
    <Card className="overflow-hidden">
      <CardHeader>
        <div className="flex flex-wrap items-center gap-3">
          <span className="text-sm font-medium">Support exceptions</span>
          <span className="text-xs text-text-secondary">{rows.length} shown</span>
          <div className="ml-auto flex flex-wrap items-center gap-2">
            <label className="flex items-center gap-2 text-xs text-text-secondary">
              <input
                type="checkbox"
                checked={onlyThis}
                onChange={(e) => setOnlyThis(e.target.checked)}
                disabled={!customerId}
              />
              Only this customer
            </label>
            <Select
              value={status}
              onChange={(e) => setStatus(e.target.value as OverrideStatus | '')}
              className="w-36"
              aria-label="Status filter"
            >
              <option value="">All statuses</option>
              <option value="ACTIVE">Active</option>
              <option value="EXPIRED">Expired</option>
              <option value="CANCELED">Cancelled</option>
              <option value="SUPERSEDED">Superseded</option>
            </Select>
            <Input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Filter by benefit…"
              className="w-48"
              aria-label="Filter exceptions"
            />
          </div>
        </div>
      </CardHeader>
      {overridesQuery.isLoading ? (
        <CardBody><Skeleton className="h-24" /></CardBody>
      ) : overridesQuery.isError ? (
        <CardBody>
          <ErrorState
            message={friendlyError(overridesQuery.error, 'Could not load exceptions')}
            onRetry={() => overridesQuery.refetch()}
          />
        </CardBody>
      ) : rows.length === 0 ? (
        <CardBody>
          <EmptyState
            icon={ShieldCheck}
            title="No exceptions"
            description="Nobody has a support override right now — every customer is on their plan plus any giveaways."
          />
        </CardBody>
      ) : (
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="border-b border-white/5 text-xs uppercase tracking-wider text-text-secondary">
                <th className="text-left p-3 font-medium">Benefit</th>
                <th className="text-left p-3 font-medium">Change</th>
                <th className="text-left p-3 font-medium">Customer</th>
                <th className="text-left p-3 font-medium">Reason</th>
                <th className="text-left p-3 font-medium">Expires</th>
                <th className="text-left p-3 font-medium">Status</th>
                <th className="text-right p-3 font-medium">Actions</th>
              </tr>
            </thead>
            <tbody>
              {rows.map((o) => (
                <tr key={o.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                  <td className="p-3">
                    <span className="font-medium">{keyLabel(o.entitlementKey)}</span>
                    <code className="ml-2 text-[11px] text-text-secondary">{o.entitlementKey}</code>
                  </td>
                  <td className="p-3 text-xs">
                    {OPERATION_LABELS[o.operation]}
                    {o.value !== null && o.value !== undefined ? ` ${formatScalar(o.value)}` : ''}
                  </td>
                  <td className="p-3 text-xs text-text-secondary">
                    {o.scopeType === 'TENANT' ? 'whole tenant' : shortId(o.scopeId)}
                  </td>
                  <td className="max-w-[18rem] truncate p-3 text-xs text-text-secondary" title={o.reason}>
                    {o.reason}
                  </td>
                  <td className="p-3 text-xs text-text-secondary">{formatDate(o.expiresAt)}</td>
                  <td className="p-3"><Badge variant={STATUS_VARIANT[o.status] ?? 'neutral'}>{o.status}</Badge></td>
                  <td className="p-3 text-right">
                    {o.status === 'ACTIVE' && (
                      <Button
                        variant="ghost"
                        size="sm"
                        loading={cancelMutation.isPending && cancelMutation.variables === o.id}
                        onClick={() => {
                          if (!window.confirm(
                            `Cancel this ${keyLabel(o.entitlementKey)} exception?\n\n` +
                            'The customer immediately goes back to their plan value.')) return;
                          cancelMutation.mutate(o.id);
                        }}
                      >
                        <X className="w-3.5 h-3.5" /> Cancel
                      </Button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      )}
    </Card>
  );
}

// ── create override (guided) ─────────────────────────────────────────────────

function CreateOverrideModal({
  customerId,
  customerLabel,
  tenantId,
  onClose,
  onCreated,
}: {
  customerId: string;
  customerLabel: string;
  tenantId: string;
  onClose: () => void;
  onCreated: () => void;
}) {
  const queryClient = useQueryClient();
  const catalogQuery = useQuery({
    queryKey: ['entitlement-catalog'],
    queryFn: () => entitlementsApi.catalog(),
  });
  const snapshotQuery = useQuery({
    queryKey: ['entitlements', customerId],
    queryFn: () => entitlementsApi.customer(customerId),
  });

  const catalog = useMemo<CatalogKey[]>(() => catalogQuery.data?.data ?? [], [catalogQuery.data]);
  const effective = snapshotQuery.data?.effective ?? {};

  const [step, setStep] = useState<'pick' | 'configure'>('pick');
  const [search, setSearch] = useState('');
  const [entitlementKey, setEntitlementKey] = useState('');
  const [operation, setOperation] = useState<OverrideOperation>('REPLACE');
  const [value, setValue] = useState('');
  const [expiresAt, setExpiresAt] = useState('');
  const [expiryDays, setExpiryDays] = useState(0);
  const [reason, setReason] = useState('');
  const [priority, setPriority] = useState('100');
  const [scopeType, setScopeType] = useState<'CUSTOMER' | 'TENANT'>('CUSTOMER');
  const [approvedBy, setApprovedBy] = useState('');
  const [advanced, setAdvanced] = useState(false);

  const selectedKey = catalog.find((k) => k.key === entitlementKey) ?? null;
  const takesValue = !VALUELESS_OPERATIONS.includes(operation);
  const numericOnly = NUMERIC_OPERATIONS.includes(operation);
  const approvalRequired = needsApproval(operation, scopeType, Number(priority) || 100);

  const mutation = useMutation({
    mutationFn: (body: CreateOverrideBody) => entitlementsApi.createOverride(body),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['entitlement-overrides'] });
      queryClient.invalidateQueries({ queryKey: ['entitlements', customerId] });
      onCreated();
    },
  });

  const groups = useMemo(() => {
    const filtered = catalog.filter((k) => keyMatches(k, search));
    return groupByCategory(filtered);
  }, [catalog, search]);

  const typeError = useMemo(() => {
    if (!selectedKey || !takesValue) return null;
    if (numericOnly && selectedKey.type !== 'NUMBER') {
      return `${OPERATION_LABELS[operation]} only works on a limit; ${keyLabel(selectedKey.key)} is an on/off benefit.`;
    }
    return null;
  }, [selectedKey, takesValue, numericOnly, operation]);

  const currentValue = selectedKey
    ? (effective[selectedKey.key] ?? (selectedKey.type === 'BOOLEAN' ? false : 0))
    : undefined;

  const granting =
    operation === 'ENABLE' ||
    ((operation === 'TEMPORARY_GRANT' || operation === 'REPLACE') && value === 'true');
  const quotaGap = granting && selectedKey
    ? quotaBlocksFeature(selectedKey.key, effective)
    : null;

  const canSubmit =
    selectedKey !== null &&
    reason.trim().length > 0 &&
    !typeError &&
    (!takesValue || value.trim().length > 0) &&
    (operation !== 'TEMPORARY_GRANT' || expiresAt.length > 0) &&
    (!approvalRequired || approvedBy.trim().length > 0) &&
    (scopeType === 'CUSTOMER' || tenantId.length > 0);

  function pick(k: CatalogKey) {
    setEntitlementKey(k.key);
    setOperation(k.type === 'BOOLEAN' ? 'ENABLE' : 'REPLACE');
    setValue(k.type === 'BOOLEAN' ? 'true' : '');
    setStep('configure');
  }

  function submit() {
    const body: CreateOverrideBody = {
      scopeType,
      scopeId: scopeType === 'CUSTOMER' ? customerId : tenantId,
      entitlementKey,
      operation,
      reason: reason.trim(),
      priority: Number(priority) || 100,
    };
    if (takesValue) {
      body.value = selectedKey?.type === 'BOOLEAN' ? value === 'true' : Number(value);
    }
    if (expiresAt) body.expiresAt = new Date(expiresAt).toISOString();
    if (approvalRequired && approvedBy.trim()) body.approvedBy = approvedBy.trim();
    mutation.mutate(body);
  }

  return (
    <Modal open onClose={onClose} size="lg" title="Add a benefit">
      {step === 'pick' ? (
        <div className="space-y-3">
          <p className="text-sm text-text-secondary">
            Choose what to change for <strong className="text-text-primary">{customerLabel}</strong>.
            The plan itself stays untouched — this adds a bonus (or a restriction) on top of it.
          </p>
          <div className="relative">
            <Search className="pointer-events-none absolute left-3 top-1/2 w-4 h-4 -translate-y-1/2 text-text-secondary" />
            <Input
              value={search}
              onChange={(e) => setSearch(e.target.value)}
              placeholder="Find a benefit — e.g. devices, wake word, energy"
              className="pl-9"
              aria-label="Find a benefit"
              autoFocus
            />
          </div>
          <div className="max-h-[26rem] overflow-y-auto rounded-lg border border-white/10">
            {catalogQuery.isLoading ? (
              <div className="p-3"><Skeleton className="h-24" /></div>
            ) : groups.length === 0 ? (
              <p className="p-3 text-xs text-text-secondary">No benefit matches “{search}”.</p>
            ) : (
              groups.map(([cat, keys]) => (
                <div key={cat} className="border-b border-white/5 last:border-0">
                  <p className="bg-white/5 px-3 py-1.5 text-[11px] uppercase tracking-wider text-text-secondary">
                    {categoryLabel(cat)}
                  </p>
                  {keys.map((k) => (
                    <button
                      key={k.key}
                      type="button"
                      onClick={() => pick(k)}
                      className="flex w-full items-center justify-between gap-3 px-3 py-2 text-left hover:bg-white/5"
                    >
                      <span className="min-w-0">
                        <span className="block text-sm font-medium">{keyLabel(k.key)}</span>
                        <span className="block truncate text-[11px] text-text-secondary">
                          {k.description}
                        </span>
                      </span>
                      <span className="flex shrink-0 items-center gap-2 text-xs text-text-secondary">
                        <span>now {formatScalar(effective[k.key] ?? (k.type === 'BOOLEAN' ? false : 0))}</span>
                        <ChevronRight className="w-4 h-4" />
                      </span>
                    </button>
                  ))}
                </div>
              ))
            )}
          </div>
          <div className="flex justify-end">
            <Button variant="ghost" onClick={onClose}>Cancel</Button>
          </div>
        </div>
      ) : (
        <div className="space-y-4">
          <button
            type="button"
            onClick={() => setStep('pick')}
            className="text-xs text-primary hover:underline"
          >
            ← Change benefit
          </button>

          <div className="rounded-lg border border-white/10 bg-white/5 px-3 py-2">
            <p className="text-sm font-medium">{keyLabel(entitlementKey)}</p>
            <p className="text-[11px] text-text-secondary">
              <code>{entitlementKey}</code> · {selectedKey?.description}
            </p>
          </div>

          <label className="block">
            <span className="text-xs text-text-secondary">What should change?</span>
            <Select
              value={operation}
              onChange={(e) => setOperation(e.target.value as OverrideOperation)}
              className="mt-1 w-full"
            >
              {operationsFor(selectedKey!).map((op) => (
                <option key={op} value={op}>{OPERATION_LABELS[op]}</option>
              ))}
            </Select>
          </label>

          {takesValue && (
            <label className="block">
              <span className="text-xs text-text-secondary">
                {selectedKey?.type === 'BOOLEAN' ? 'Value (on/off)' : 'Value (-1 = unlimited)'}
              </span>
              {selectedKey?.type === 'BOOLEAN' ? (
                <Select value={value} onChange={(e) => setValue(e.target.value)} className="mt-1 w-full">
                  <option value="true">on</option>
                  <option value="false">off</option>
                </Select>
              ) : (
                <Input
                  type="number"
                  min="-1"
                  value={value}
                  onChange={(e) => setValue(e.target.value)}
                  className="mt-1 w-full"
                  placeholder="e.g. 10"
                />
              )}
            </label>
          )}

          <div>
            <span className="text-xs text-text-secondary">
              Expires {operation === 'TEMPORARY_GRANT' ? '(required)' : '(optional — empty = permanent)'}
            </span>
            <div className="mt-1 flex flex-wrap items-center gap-2">
              {[
                { label: 'Permanent', days: 0 },
                { label: '7 days', days: 7 },
                { label: '30 days', days: 30 },
                { label: '90 days', days: 90 },
              ].map((p) => (
                <Button
                  key={p.label}
                  variant="ghost"
                  size="sm"
                  disabled={operation === 'TEMPORARY_GRANT' && p.days === 0}
                  className={expiryDays === p.days ? 'ring-1 ring-primary' : ''}
                  onClick={() => {
                    setExpiryDays(p.days);
                    setExpiresAt(p.days === 0 ? '' : toLocalInput(new Date(Date.now() + p.days * 86_400_000)));
                  }}
                >
                  {p.label}
                </Button>
              ))}
              <Input
                type="datetime-local"
                value={expiresAt}
                onChange={(e) => { setExpiresAt(e.target.value); setExpiryDays(-1); }}
                className="w-56"
              />
            </div>
          </div>

          <label className="block">
            <span className="text-xs text-text-secondary">
              Reason (required — goes into the audit log)
            </span>
            <Input
              value={reason}
              onChange={(e) => setReason(e.target.value)}
              placeholder="e.g. goodwill after the outage on 29 Nov"
              className="mt-1 w-full"
            />
          </label>

          <div className="rounded-lg border border-white/10 bg-white/5 p-3">
            <p className="text-xs">
              <strong className="text-text-primary">Result:</strong>{' '}
              {previewChange(currentValue, operation, value, selectedKey?.type === 'BOOLEAN')}
              <span className="text-text-secondary">
                {expiresAt ? ` · until ${new Date(expiresAt).toLocaleDateString()}` : ' · permanent'}
              </span>
            </p>
          </div>

          {quotaGap && (
            <div className="rounded-lg border border-warning/40 bg-warning/10 p-3">
              <p className="text-xs text-warning">
                <strong>Half a feature.</strong> <code>{entitlementKey}</code> is the
                switch; the allowance is <code>{quotaGap.quotaKey}</code>, currently{' '}
                <strong>{quotaGap.quotaValue}</strong>. Nothing reads that allowance
                yet, so it works today — it will be refused as soon as that
                enforcement point is switched on. Grant the allowance too if you want
                it to survive that.
              </p>
            </div>
          )}

          <div className="rounded-lg border border-white/10">
            <button
              type="button"
              className="flex w-full items-center justify-between px-3 py-2 text-xs text-text-secondary"
              onClick={() => setAdvanced((v) => !v)}
            >
              <span>Advanced (priority, whole-tenant scope)</span>
              <span>{advanced ? '−' : '+'}</span>
            </button>
            {advanced && (
              <div className="space-y-3 border-t border-white/10 p-3">
                <label className="block">
                  <span className="text-xs text-text-secondary">Priority (higher wins)</span>
                  <Input
                    type="number"
                    value={priority}
                    onChange={(e) => setPriority(e.target.value)}
                    className="mt-1 w-full"
                  />
                </label>
                <label className="flex items-center gap-2 text-xs">
                  <input
                    type="checkbox"
                    checked={scopeType === 'TENANT'}
                    onChange={(e) => setScopeType(e.target.checked ? 'TENANT' : 'CUSTOMER')}
                    disabled={!tenantId}
                  />
                  Apply to the whole tenant (every customer) — needs a second approver
                </label>
                {scopeType === 'TENANT' && !tenantId && (
                  <p className="text-[11px] text-warning">
                    The tenant id is not available for this customer; customer scope is the only option here.
                  </p>
                )}
              </div>
            )}
          </div>

          {approvalRequired && (
            <label className="block">
              <span className="text-xs text-text-secondary">
                Second approver id (required for unlimited, priority ≥ 500, or tenant scope)
              </span>
              <Input
                value={approvedBy}
                onChange={(e) => setApprovedBy(e.target.value)}
                placeholder="admin user uuid — must differ from you"
                className="mt-1 w-full"
              />
            </label>
          )}

          {typeError && <p className="text-xs text-error">{typeError}</p>}
          {mutation.isError && (
            <p className="text-xs text-error">{friendlyError(mutation.error, 'Could not add the benefit')}</p>
          )}

          <div className="sticky bottom-0 -mx-5 -mb-5 mt-4 flex justify-end gap-2 border-t border-white/5 bg-surface px-5 py-4">
            <Button variant="ghost" onClick={onClose}>Cancel</Button>
            <Button onClick={submit} disabled={!canSubmit} loading={mutation.isPending}>
              Add benefit
            </Button>
          </div>
        </div>
      )}
    </Modal>
  );
}
