'use client';

// =============================================================================
// Entitlements — override manager + customer inspector (PR 2.3 / 2.4)
// =============================================================================
// Two jobs on one screen, because they answer the same support question:
//
//   left/top   WHAT does this customer have right now, and where did each value
//              come from (plan · free fallback · override · campaign)?
//   bottom     WHICH exceptions exist, and how do I grant or revoke one?
//
// The lineage column is the point. "devices.total = 5" is not an answer; "5, from
// your Free plan" and "20, from a support grant by X on 29 Nov, reason: …" are.
//
// Everything here goes through /api/admin/**, so the tenant scoping is enforced
// by RLS on the server — this page cannot see another tenant's customers even if
// it asks for them.
// =============================================================================

import { useMemo, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { ShieldCheck, Plus, X, RefreshCw, Users as UsersIcon, KeyRound, Gauge } from 'lucide-react';
import { usersApi } from '@/lib/api';
import { friendlyError } from '@/lib/api/errors';
import {
  entitlementsApi,
  needsApproval,
  NUMERIC_OPERATIONS,
  quotaApi,
  QUOTA_KEY_LABELS,
  quotaBlocksFeature,
  VALUELESS_OPERATIONS,
  type CatalogKey,
  type CreateOverrideBody,
  type LineageSource,
  type EntitlementScalar,
  type OverrideOperation,
  type OverrideRow,
  type QuotaKeyState,
} from '@/lib/api/entitlements';
import {
  Badge,
  Button,
  Card,
  CardBody,
  CardHeader,
  EmptyState,
  ErrorState,
  Input,
  Modal,
  PageHeader,
  Select,
  Skeleton,
  StatCard,
} from '@/lib/components/ui';

// ── presentation helpers ──────────────────────────────────────────────────────

const SOURCE_LABEL: Record<LineageSource, string> = {
  PLAN: 'Plan',
  FREE_FALLBACK: 'Free fallback',
  OVERRIDE: 'Override',
  CAMPAIGN: 'Campaign',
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

function formatValue(v: number | boolean | null | undefined): string {
  if (v === null || v === undefined) return '—';
  if (typeof v === 'boolean') return v ? 'yes' : 'no';
  if (v === -1) return 'unlimited';
  return String(v);
}

/** datetime-local inputs want local wall-clock, not an ISO Z string. */
function toLocalInput(d: Date): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

function shortId(id: string | null | undefined): string {
  return id ? `${id.slice(0, 8)}…` : '—';
}

// ── page ──────────────────────────────────────────────────────────────────────

export default function EntitlementsPage() {
  const queryClient = useQueryClient();

  const [customerId, setCustomerId] = useState<string>('');
  const [showCreate, setShowCreate] = useState(false);

  const usersQuery = useQuery({
    queryKey: ['users', 'entitlements-picker'],
    queryFn: () => usersApi.list(0, 100),
  });

  // Land on a customer instead of an empty panel. The screen exists to answer
  // "what does this customer have?", and "nothing selected" answers nothing —
  // which made a working page look unfinished on first load. Derived during
  // render instead of set from an effect (react-hooks/set-state-in-effect):
  // once the user picks explicitly, `customerId` wins over the auto-landing.
  const firstCustomerId = usersQuery.data?.data?.[0]?.id ?? '';
  const activeCustomerId = customerId || firstCustomerId;

  const catalogQuery = useQuery({
    queryKey: ['entitlement-catalog'],
    queryFn: () => entitlementsApi.catalog(),
  });

  const overridesQuery = useQuery({
    queryKey: ['entitlement-overrides'],
    queryFn: () => entitlementsApi.listOverrides(),
  });

  const snapshotQuery = useQuery({
    queryKey: ['entitlements', activeCustomerId],
    queryFn: () => entitlementsApi.customer(activeCustomerId),
    enabled: activeCustomerId.length > 0,
  });

  const catalog = useMemo<CatalogKey[]>(
    () => catalogQuery.data?.data ?? [],
    [catalogQuery.data],
  );
  const overrides: OverrideRow[] = overridesQuery.data?.data ?? [];
  const users = usersQuery.data?.data ?? [];

  const selectedCustomer = users.find((u) => u.id === activeCustomerId);
  const activeOverrides = overrides.filter((o) => o.status === 'ACTIVE').length;

  const catalogByKey = useMemo(
    () => new Map(catalog.map((k) => [k.key, k])),
    [catalog],
  );

  const snapshotRows = useMemo(() => {
    const snap = snapshotQuery.data;
    if (!snap) return [];
    return Object.keys(snap.effective)
      .sort()
      .map((key) => ({
        key,
        value: snap.effective[key],
        lineage: snap.lineage[key],
        meta: catalogByKey.get(key),
      }));
  }, [snapshotQuery.data, catalogByKey]);

  const cancelMutation = useMutation({
    mutationFn: (id: string) => entitlementsApi.cancelOverride(id),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['entitlement-overrides'] });
      if (activeCustomerId) queryClient.invalidateQueries({ queryKey: ['entitlements', activeCustomerId] });
    },
  });

  return (
    <>
      <PageHeader
        title="Entitlements"
        description="What each customer is allowed to do, and the exceptions that changed it"
        actions={
          <Button onClick={() => setShowCreate(true)}>
            <Plus className="w-4 h-4" /> New override
          </Button>
        }
      />

      {/* ── summary ────────────────────────────────────────────────────────── */}
      <div className="grid grid-cols-1 sm:grid-cols-3 gap-4 mb-6">
        <StatCard label="Customers" value={users.length} sub="in this tenant" icon={UsersIcon} />
        <StatCard
          label="Active overrides"
          value={activeOverrides}
          sub={`${overrides.length} total, incl. history`}
          icon={ShieldCheck}
          color="text-warning"
        />
        <StatCard label="Catalog keys" value={catalog.length} sub="typed entitlements" icon={KeyRound} />
      </div>

      {/* ── customer inspector ─────────────────────────────────────────────── */}
      <Card className="mb-6">
        <CardHeader>
          <div className="flex flex-wrap items-center gap-3">
            <ShieldCheck className="w-4 h-4 text-primary" />
            <span className="text-sm font-medium">Customer entitlements</span>
            <Select
              value={activeCustomerId}
              onChange={(e) => setCustomerId(e.target.value)}
              className="w-72"
              aria-label="Customer"
              disabled={usersQuery.isLoading}
            >
              <option value="">
                {usersQuery.isLoading ? 'Loading customers…' : 'Select a customer…'}
              </option>
              {users.map((u) => (
                <option key={u.id} value={u.id}>
                  {u.email}
                </option>
              ))}
            </Select>
            {usersQuery.isError && (
              <span className="text-xs text-error">
                Could not load customers — {friendlyError(usersQuery.error, 'please retry')}
              </span>
            )}
            {selectedCustomer && (
              <span className="text-xs text-text-secondary">
                showing <code>{selectedCustomer.email}</code>
              </span>
            )}
            {activeCustomerId && (
              <Button
                variant="ghost"
                size="sm"
                onClick={() => queryClient.invalidateQueries({ queryKey: ['entitlements', activeCustomerId] })}
              >
                <RefreshCw className="w-3.5 h-3.5" /> Re-evaluate
              </Button>
            )}
          </div>
        </CardHeader>
        <CardBody>
          {!activeCustomerId ? (
            <EmptyState
              icon={UsersIcon}
              title="No customer selected"
              description="Choose a customer above to see every entitlement they hold and which layer granted it."
            />
          ) : snapshotQuery.isLoading ? (
            <div className="space-y-2">{[1, 2, 3, 4].map((i) => <Skeleton key={i} className="h-9" />)}</div>
          ) : snapshotQuery.isError ? (
            <ErrorState
              message={friendlyError(snapshotQuery.error, 'Could not evaluate this customer')}
              onRetry={() => snapshotQuery.refetch()}
            />
          ) : (
            <>
              {(snapshotQuery.data?.grants?.length ?? 0) > 0 && (
                <div className="mb-4 flex flex-wrap gap-2">
                  {snapshotQuery.data!.grants!.map((g, i) => (
                    <span
                      key={`${g.source}-${g.key}-${i}`}
                      className="inline-flex items-center gap-1.5 rounded-full border border-primary/30 bg-primary/10 px-3 py-1 text-xs"
                      title={g.reason ?? g.name ?? ''}
                    >
                      <span className="font-medium">
                        {g.source === 'CAMPAIGN' ? `Giveaway: ${g.name ?? 'campaign'}` : `Support: ${g.operation ?? 'grant'}`}
                      </span>
                      <span className="text-text-secondary">·</span>
                      <code>{g.key}</code>
                      <span className="text-text-secondary">= {formatValue(g.value)}</span>
                      {g.expiresAt && (
                        <>
                          <span className="text-text-secondary">·</span>
                          <span className="text-text-secondary">until {new Date(g.expiresAt).toLocaleDateString()}</span>
                        </>
                      )}
                    </span>
                  ))}
                </div>
              )}
              <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="border-b border-white/5 text-xs uppercase tracking-wider text-text-secondary">
                    <th className="text-left p-3 font-medium">Key</th>
                    <th className="text-left p-3 font-medium">Value</th>
                    <th className="text-left p-3 font-medium">Source</th>
                    <th className="text-left p-3 font-medium">Why</th>
                  </tr>
                </thead>
                <tbody>
                  {snapshotRows.map((row) => (
                    <tr key={row.key} className="border-b border-white/5 last:border-0">
                      <td className="p-3">
                        <code className="text-xs">{row.key}</code>
                        {row.meta && (
                          <p className="text-[11px] text-text-secondary mt-0.5">{row.meta.description}</p>
                        )}
                      </td>
                      <td className="p-3 font-medium">{formatValue(row.value)}</td>
                      <td className="p-3">
                        {row.lineage ? (
                          <Badge variant={SOURCE_VARIANT[row.lineage.source]}>
                            {SOURCE_LABEL[row.lineage.source]}
                          </Badge>
                        ) : (
                          '—'
                        )}
                      </td>
                      <td className="p-3 text-xs text-text-secondary">
                        {row.lineage?.reason
                          ? row.lineage.reason
                          : row.lineage?.source === 'OVERRIDE'
                            ? `override ${shortId(row.lineage.sourceId)}`
                            : row.lineage?.source === 'CAMPAIGN'
                              ? `campaign ${shortId(row.lineage.sourceId)}`
                              : ''}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
            </>
          )}
        </CardBody>
      </Card>

      {/* ── plan conformance (V53) ─────────────────────────────────────────── */}
      <ConformanceCard customerId={activeCustomerId} />

      {/* ── override manager ───────────────────────────────────────────────── */}
      <Card className="overflow-hidden">
        <CardHeader>
          <div className="flex items-center justify-between">
            <span className="text-sm font-medium">Overrides</span>
            <span className="text-xs text-text-secondary">
              {overrides.filter((o) => o.status === 'ACTIVE').length} active · {overrides.length} total
            </span>
          </div>
        </CardHeader>

        {overridesQuery.isLoading ? (
          <CardBody><Skeleton className="h-24" /></CardBody>
        ) : overridesQuery.isError ? (
          <CardBody>
            <ErrorState
              message={friendlyError(overridesQuery.error, 'Could not load overrides')}
              onRetry={() => overridesQuery.refetch()}
            />
          </CardBody>
        ) : overrides.length === 0 ? (
          <CardBody>
            <EmptyState
              icon={ShieldCheck}
              title="No overrides"
              description="Nobody has an exception right now — every customer is on their plan. Grants appear here with the reason and the admin who made them."
              action={
                <Button onClick={() => setShowCreate(true)}>
                  <Plus className="w-4 h-4" /> Grant the first override
                </Button>
              }
            />
          </CardBody>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-white/5 text-xs uppercase tracking-wider text-text-secondary">
                  <th className="text-left p-3 font-medium">Key</th>
                  <th className="text-left p-3 font-medium">Operation</th>
                  <th className="text-left p-3 font-medium">Value</th>
                  <th className="text-left p-3 font-medium">Scope</th>
                  <th className="text-left p-3 font-medium">Reason</th>
                  <th className="text-left p-3 font-medium">Expires</th>
                  <th className="text-left p-3 font-medium">Status</th>
                  <th className="text-right p-3 font-medium">Actions</th>
                </tr>
              </thead>
              <tbody>
                {overrides.map((o) => (
                  <tr key={o.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                    <td className="p-3"><code className="text-xs">{o.entitlementKey}</code></td>
                    <td className="p-3 text-xs">{o.operation}</td>
                    <td className="p-3">{formatValue(o.value)}</td>
                    <td className="p-3 text-xs text-text-secondary">
                      {o.scopeType} {shortId(o.scopeId)}
                    </td>
                    <td className="p-3 text-xs text-text-secondary max-w-[18rem] truncate" title={o.reason}>
                      {o.reason}
                    </td>
                    <td className="p-3 text-xs text-text-secondary">
                      {o.expiresAt ? new Date(o.expiresAt).toLocaleDateString() : 'never'}
                    </td>
                    <td className="p-3">
                      <Badge variant={STATUS_VARIANT[o.status] ?? 'neutral'}>{o.status}</Badge>
                    </td>
                    <td className="p-3 text-right">
                      {o.status === 'ACTIVE' && (
                        <Button
                          variant="ghost"
                          size="sm"
                          loading={cancelMutation.isPending && cancelMutation.variables === o.id}
                          onClick={() => {
                            // ADM-07 — cancelling silently reverted a customer's
                            // override; confirm before the flip
                            if (!window.confirm(`Cancel this ${o.entitlementKey ?? 'entitlement'} override?\n\nThe customer immediately reverts to their plan defaults.`)) return;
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

      {showCreate && (
        <CreateOverrideModal
          catalog={catalog}
          defaultScopeId={activeCustomerId}
          effective={snapshotQuery.data?.effective ?? {}}
          onClose={() => setShowCreate(false)}
          onCreated={() => {
            setShowCreate(false);
            queryClient.invalidateQueries({ queryKey: ['entitlement-overrides'] });
            if (activeCustomerId) queryClient.invalidateQueries({ queryKey: ['entitlements', activeCustomerId] });
          }}
        />
      )}
    </>
  );
}

// ── create modal ──────────────────────────────────────────────────────────────

function CreateOverrideModal({
  catalog,
  defaultScopeId,
  effective,
  onClose,
  onCreated,
}: {
  catalog: CatalogKey[];
  defaultScopeId: string;
  /** Current evaluated values for the selected customer, for the quota warning. */
  effective: Record<string, EntitlementScalar>;
  onClose: () => void;
  onCreated: () => void;
}) {
  const [scopeType, setScopeType] = useState<'CUSTOMER' | 'TENANT'>('CUSTOMER');
  const [scopeId, setScopeId] = useState(defaultScopeId);
  const [entitlementKey, setEntitlementKey] = useState(catalog[0]?.key ?? '');
  const [operation, setOperation] = useState<OverrideOperation>('REPLACE');
  const [value, setValue] = useState('');
  const [priority, setPriority] = useState('100');
  const [expiresAt, setExpiresAt] = useState('');
  const [expiryDays, setExpiryDays] = useState(-1);
  const [reason, setReason] = useState('');
  const [approvedBy, setApprovedBy] = useState('');

  const selectedKey = catalog.find((k) => k.key === entitlementKey);
  const takesValue = !VALUELESS_OPERATIONS.includes(operation);
  const numericOnly = NUMERIC_OPERATIONS.includes(operation);
  const approvalRequired = needsApproval(operation, scopeType, Number(priority) || 100);

  const mutation = useMutation({
    mutationFn: (body: CreateOverrideBody) => entitlementsApi.createOverride(body),
    onSuccess: onCreated,
  });

  const typeError = useMemo(() => {
    if (!selectedKey || !takesValue) return null;
    if (numericOnly && selectedKey.type !== 'NUMBER') {
      return `${operation} is numeric-only; ${selectedKey.key} is a boolean key.`;
    }
    return null;
  }, [selectedKey, takesValue, numericOnly, operation]);

  /**
   * "What will this customer actually see?" — the current effective value
   * against the value after the override, with the expiry spelled out. A
   * giveaway tool that surprises the operator is how restrictions get handed
   * out by accident.
   */
  function previewText(): string {
    if (!selectedKey) return 'pick an entitlement key';
    const cur = effective[entitlementKey];
    const show = (v: number | boolean | null | undefined) =>
      v === undefined ? '—' : v === -1 ? 'unlimited' : String(v);
    const num = Number(value);
    let next: string;
    switch (operation) {
      case 'ENABLE':
        next = 'true';
        break;
      case 'DISABLE':
        next = 'false';
        break;
      case 'SET_UNLIMITED':
        next = 'unlimited';
        break;
      case 'INCREASE':
        next = Number.isNaN(num) || typeof cur !== 'number' ? '—'
            : cur === -1 ? 'unlimited' : String(cur + num);
        break;
      case 'DECREASE':
        next = Number.isNaN(num) || typeof cur !== 'number' ? '—'
            : cur === -1 ? '—' : String(Math.max(0, cur - num));
        break;
      default:
        next = show(selectedKey.type === 'BOOLEAN' ? value === 'true' : Number(value));
    }
    const until = expiresAt
      ? ` · until ${new Date(expiresAt).toLocaleDateString()}`
      : ' · permanent';
    return `${entitlementKey}: ${show(cur)} → ${next}${until}`;
  }

  // A gate without its allowance: the override succeeds, the feature does not
  // work. Warn before it is created rather than after the customer complains.
  const granting =
    operation === 'ENABLE' ||
    ((operation === 'TEMPORARY_GRANT' || operation === 'REPLACE') && value === 'true');
  const quotaGap = granting ? quotaBlocksFeature(entitlementKey, effective) : null;

  const canSubmit =
    scopeId.trim().length > 0 &&
    entitlementKey.length > 0 &&
    reason.trim().length > 0 &&
    !typeError &&
    (!takesValue || value.trim().length > 0) &&
    (operation !== 'TEMPORARY_GRANT' || expiresAt.length > 0) &&
    (!approvalRequired || approvedBy.trim().length > 0);

  function submit() {
    const body: CreateOverrideBody = {
      scopeType,
      scopeId: scopeId.trim(),
      entitlementKey,
      operation,
      reason: reason.trim(),
      priority: Number(priority) || 100,
    };
    if (takesValue) {
      body.value = selectedKey?.type === 'BOOLEAN' ? value === 'true' : Number(value);
    }
    if (expiresAt) {
      body.expiresAt = new Date(expiresAt).toISOString();
    }
    if (approvalRequired && approvedBy.trim()) {
      body.approvedBy = approvedBy.trim();
    }
    mutation.mutate(body);
  }

  return (
    <Modal open onClose={onClose} title="New entitlement override" size="lg">
      <div className="space-y-4">
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="text-xs text-text-secondary">Scope</span>
            <Select
              value={scopeType}
              onChange={(e) => setScopeType(e.target.value as 'CUSTOMER' | 'TENANT')}
              className="mt-1 w-full"
            >
              <option value="CUSTOMER">Customer</option>
              <option value="TENANT">Tenant (needs approval)</option>
            </Select>
          </label>
          <label className="block">
            <span className="text-xs text-text-secondary">
              {scopeType === 'CUSTOMER' ? 'Customer id' : 'Tenant id'}
            </span>
            <Input
              value={scopeId}
              onChange={(e) => setScopeId(e.target.value)}
              placeholder="uuid"
              className="mt-1 w-full"
            />
          </label>
        </div>

        <label className="block">
          <span className="text-xs text-text-secondary">Entitlement key</span>
          <Select
            value={entitlementKey}
            onChange={(e) => setEntitlementKey(e.target.value)}
            className="mt-1 w-full"
          >
            {catalog.map((k) => (
              <option key={k.key} value={k.key}>
                {k.key} · {k.type.toLowerCase()} · {k.category}
              </option>
            ))}
          </Select>
          {selectedKey && (
            <span className="text-[11px] text-text-secondary">{selectedKey.description}</span>
          )}
        </label>

        <div className="grid grid-cols-3 gap-3">
          <label className="block">
            <span className="text-xs text-text-secondary">Operation</span>
            <Select
              value={operation}
              onChange={(e) => setOperation(e.target.value as OverrideOperation)}
              className="mt-1 w-full"
            >
              <option value="REPLACE">Set the limit to a value</option>
              <option value="ENABLE">Turn a feature on</option>
              <option value="DISABLE">Turn a feature off</option>
              <option value="INCREASE">Add to the current limit (+N)</option>
              <option value="DECREASE">Remove from the current limit (−N)</option>
              <option value="SET_UNLIMITED">Make it unlimited</option>
              <option value="TEMPORARY_GRANT">Grant temporarily (expiry required)</option>
            </Select>
          </label>

          {takesValue && (
            <label className="block">
              <span className="text-xs text-text-secondary">
                Value {selectedKey?.type === 'BOOLEAN' ? '(true/false)' : '(number, -1 = unlimited)'}
              </span>
              {selectedKey?.type === 'BOOLEAN' ? (
                <Select value={value} onChange={(e) => setValue(e.target.value)} className="mt-1 w-full">
                  <option value="">…</option>
                  <option value="true">true</option>
                  <option value="false">false</option>
                </Select>
              ) : (
                <Input
                  type="number"
                  value={value}
                  onChange={(e) => setValue(e.target.value)}
                  className="mt-1 w-full"
                />
              )}
            </label>
          )}

          <label className="block">
            <span className="text-xs text-text-secondary">Priority</span>
            <Input
              type="number"
              value={priority}
              onChange={(e) => setPriority(e.target.value)}
              className="mt-1 w-full"
            />
          </label>
        </div>

        <div className="rounded-lg border border-white/10 bg-white/5 p-3">
          <p className="text-xs text-text-secondary">
            <strong className="text-text-primary">Result:</strong> {previewText()}
          </p>
        </div>

        <div>
          <span className="text-xs text-text-secondary">
            Expires{' '}
            {operation === 'TEMPORARY_GRANT'
              ? '(required)'
              : '(optional — leave empty to make it permanent)'}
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
          <span className="text-xs text-text-secondary">Reason (required, goes into the audit log)</span>
          <Input
            value={reason}
            onChange={(e) => setReason(e.target.value)}
            placeholder="e.g. goodwill after the outage on 29 Nov"
            className="mt-1 w-full"
          />
        </label>

        {approvalRequired && (
          <label className="block">
            <span className="text-xs text-text-secondary">
              Second approver id (required for SET_UNLIMITED, priority ≥ 500, or tenant scope)
            </span>
            <Input
              value={approvedBy}
              onChange={(e) => setApprovedBy(e.target.value)}
              placeholder="admin user uuid — must differ from you"
              className="mt-1 w-full"
            />
          </label>
        )}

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

        {typeError && <p className="text-xs text-error">{typeError}</p>}

        {mutation.isError && (
          <p className="text-xs text-error">
            {friendlyError(mutation.error, 'Could not create the override')}
          </p>
        )}

        <div className="flex justify-end gap-2 pt-2">
          <Button variant="ghost" onClick={onClose}>Cancel</Button>
          <Button onClick={submit} disabled={!canSubmit} loading={mutation.isPending}>
            Create override
          </Button>
        </div>
      </div>
    </Modal>
  );
}

// ── plan conformance card (V53) ───────────────────────────────────────────────

const QUOTA_STATE_VARIANT: Record<QuotaKeyState, 'success' | 'warning' | 'error'> = {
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
 * The reconciliation view: does this customer's EXISTING footprint match their
 * plan? SEC-06 blocks new over-quota creates; the sweep (nightly at 03:30 UTC,
 * or the "Run sweep now" button) pauses the excess after the grace window.
 *
 * Support levers here: run the sweep for this customer, and release the locks
 * for one key (which starts a FRESH grace window — never disables conformance).
 * The keeper choice is the customer's, from their app.
 */
function ConformanceCard({ customerId }: { customerId: string }) {
  const queryClient = useQueryClient();

  const quotaQuery = useQuery({
    queryKey: ['quota', customerId],
    queryFn: () => quotaApi.customer(customerId),
    enabled: customerId.length > 0,
  });

  const sweepMutation = useMutation({
    mutationFn: () => quotaApi.sweep(customerId),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['quota', customerId] }),
  });

  const releaseMutation = useMutation({
    mutationFn: (key: string) => quotaApi.release(customerId, key),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['quota', customerId] }),
  });

  if (!customerId) return null;
  const quota = quotaQuery.data;

  return (
    <Card className="mb-6">
      <CardHeader>
        <div className="flex flex-wrap items-center gap-3">
          <Gauge className="w-4 h-4 text-primary" />
          <span className="text-sm font-medium">Plan conformance</span>
          {quota && (
            <Badge variant={quota.mode === 'enforce' ? 'success' : quota.mode === 'shadow' ? 'warning' : 'neutral'}>
              sweep: {quota.mode}
            </Badge>
          )}
          {quota && (
            <span className="text-xs text-text-secondary">grace {quota.graceDays} days</span>
          )}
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
                    `${QUOTA_KEY_LABELS[o.key] ?? o.key}: ${o.state}` +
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
                  {quota.keys.map((k) => (
                    <tr key={k.key} className="border-b border-white/5 last:border-0 align-top">
                      <td className="p-3">
                        <div className="font-medium">{QUOTA_KEY_LABELS[k.key] ?? k.key}</div>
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
                        {releaseMutation.isError && releaseMutation.variables === k.key && (
                          <p className="mt-1 text-xs text-error">
                            {friendlyError(releaseMutation.error, 'Could not release')}
                          </p>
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
