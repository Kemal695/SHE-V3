'use client';

// =============================================================================
// Giveaways — promotion campaigns (the giveaway layer of dynamic entitlements)
// =============================================================================
// A campaign hands a package of benefits to a plan segment for a limited time,
// WITHOUT touching anyone's plan: the engine layers enrollments on top of the
// plan baseline and always lets a support override win (V46 D-06/D-14).
//
//   list      every campaign with its package, window and status
//   create    name · type · target plans · benefit package · duration · window
//   lifecycle activate → end → cancel (cancel also revokes the gifts)
//   enroll    hand the campaign to one customer — idempotent, so a double click
//             or a retry never double-grants
// =============================================================================

import { useMemo, useState } from 'react';
import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { Gift, Plus, X, RefreshCw, Users as UsersIcon } from 'lucide-react';
import { usersApi } from '@/lib/api';
import { friendlyError } from '@/lib/api/errors';
import {
  campaignsApi,
  entitlementsApi,
  type Campaign,
  type CampaignStatus,
  type CampaignType,
  type CatalogKey,
  type EntitlementScalar,
} from '@/lib/api/entitlements';
import {
  Badge,
  Button,
  Card,
  CardBody,
  EmptyState,
  ErrorState,
  Input,
  Modal,
  PageHeader,
  Select,
  Skeleton,
  StatCard,
} from '@/lib/components/ui';

const STATUS_VARIANT: Record<CampaignStatus, 'success' | 'warning' | 'neutral' | 'error'> = {
  ACTIVE: 'success',
  DRAFT: 'warning',
  ENDED: 'neutral',
  CANCELED: 'error',
};

const TYPE_LABEL: Record<CampaignType, string> = {
  HOLIDAY: 'Holiday',
  BIRTHDAY: 'Birthday',
  SIGNUP: 'Sign-up',
  REFERRAL: 'Referral',
  LOYALTY: 'Loyalty',
  COMPENSATION: 'Compensation',
  BETA: 'Beta',
  TENANT_EXCLUSIVE: 'Tenant exclusive',
};

const PLAN_OPTIONS = [
  'B2C_FREE',
  'B2C_BASIC',
  'B2C_PREMIUM',
  'B2C_FAMILY',
  'B2B_100',
  'B2B_1000',
  'B2B_UNLIMITED',
];

function formatScalar(v: EntitlementScalar | null | undefined): string {
  if (v === null || v === undefined) return '—';
  if (v === true) return 'on';
  if (v === false) return 'off';
  if (v === -1) return 'unlimited';
  return String(v);
}

function toDateInput(d: Date): string {
  const pad = (n: number) => String(n).padStart(2, '0');
  return `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}T${pad(d.getHours())}:${pad(d.getMinutes())}`;
}

export default function PromotionsPage() {
  const queryClient = useQueryClient();
  const [statusFilter, setStatusFilter] = useState<CampaignStatus | ''>('');
  const [showCreate, setShowCreate] = useState(false);
  const [enrollFor, setEnrollFor] = useState<Campaign | null>(null);

  const campaignsQuery = useQuery({
    queryKey: ['campaigns', statusFilter],
    queryFn: () => campaignsApi.list(statusFilter),
  });

  const campaigns = useMemo<Campaign[]>(() => campaignsQuery.data?.data ?? [], [campaignsQuery.data]);
  const active = campaigns.filter((c) => c.status === 'ACTIVE').length;
  const drafts = campaigns.filter((c) => c.status === 'DRAFT').length;

  const invalidate = () => {
    queryClient.invalidateQueries({ queryKey: ['campaigns'] });
    queryClient.invalidateQueries({ queryKey: ['entitlements'] });
    queryClient.invalidateQueries({ queryKey: ['entitlement-overrides'] });
  };

  const lifecycle = useMutation({
    mutationFn: ({ id, action }: { id: string; action: 'activate' | 'end' | 'cancel' }) =>
      action === 'activate' ? campaignsApi.activate(id)
        : action === 'end' ? campaignsApi.end(id)
        : campaignsApi.cancel(id),
    onSuccess: invalidate,
  });

  return (
    <>
      <PageHeader
        title="Giveaways"
        description="Hand customers benefits without touching their plan — holiday bundles, apologies, loyalty gifts"
        actions={
          <Button onClick={() => setShowCreate(true)}>
            <Plus className="w-4 h-4" /> New campaign
          </Button>
        }
      />

      <div className="grid grid-cols-1 sm:grid-cols-3 gap-4 mb-6">
        <StatCard label="Active campaigns" value={active} sub="gifting right now" icon={Gift} />
        <StatCard label="Drafts" value={drafts} sub="not yet handing out" icon={Gift} color="text-warning" />
        <StatCard label="All campaigns" value={campaigns.length} sub="incl. ended and canceled" icon={UsersIcon} />
      </div>

      <div className="flex items-center justify-between mb-3">
        <Select
          value={statusFilter}
          onChange={(e) => setStatusFilter(e.target.value as CampaignStatus | '')}
          className="w-48"
          aria-label="Status filter"
        >
          <option value="">All statuses</option>
          <option value="ACTIVE">Active</option>
          <option value="DRAFT">Draft</option>
          <option value="ENDED">Ended</option>
          <option value="CANCELED">Canceled</option>
        </Select>
        <Button variant="ghost" size="sm" onClick={() => campaignsQuery.refetch()}>
          <RefreshCw className="w-3.5 h-3.5" /> Refresh
        </Button>
      </div>

      <Card className="overflow-hidden">
        {campaignsQuery.isLoading ? (
          <CardBody><Skeleton className="h-24" /></CardBody>
        ) : campaignsQuery.isError ? (
          <CardBody>
            <ErrorState
              message={friendlyError(campaignsQuery.error, 'Could not load campaigns')}
              onRetry={() => campaignsQuery.refetch()}
            />
          </CardBody>
        ) : campaigns.length === 0 ? (
          <CardBody>
            <EmptyState
              icon={Gift}
              title="No campaigns yet"
              description="A campaign bundles benefits — extra devices, energy monitoring, schedules — and hands them to a plan segment for a limited time. The customer's plan itself never changes."
              action={
                <Button onClick={() => setShowCreate(true)}>
                  <Plus className="w-4 h-4" /> Create the first campaign
                </Button>
              }
            />
          </CardBody>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-white/5 text-xs uppercase tracking-wider text-text-secondary">
                  <th className="text-left p-3 font-medium">Campaign</th>
                  <th className="text-left p-3 font-medium">Benefits</th>
                  <th className="text-left p-3 font-medium">Target plans</th>
                  <th className="text-left p-3 font-medium">Window</th>
                  <th className="text-left p-3 font-medium">Status</th>
                  <th className="text-right p-3 font-medium">Actions</th>
                </tr>
              </thead>
              <tbody>
                {campaigns.map((c) => (
                  <tr key={c.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                    <td className="p-3">
                      <p className="font-medium">{c.name}</p>
                      <p className="text-[11px] text-text-secondary mt-0.5">
                        {TYPE_LABEL[c.type]} · {c.durationDays} days per customer
                        {c.exclusive ? ' · exclusive' : ''}
                      </p>
                    </td>
                    <td className="p-3">
                      <div className="flex flex-wrap gap-1">
                        {Object.entries(c.entitlementPackage).map(([k, v]) => (
                          <span key={k} className="rounded bg-white/5 px-2 py-0.5 text-[11px]">
                            <code>{k}</code> = {formatScalar(v)}
                          </span>
                        ))}
                      </div>
                    </td>
                    <td className="p-3 text-xs text-text-secondary">{c.segmentPlans.join(', ')}</td>
                    <td className="p-3 text-xs text-text-secondary">
                      {new Date(c.startsAt).toLocaleDateString()} → {new Date(c.endsAt).toLocaleDateString()}
                    </td>
                    <td className="p-3">
                      <Badge variant={STATUS_VARIANT[c.status]}>{c.status}</Badge>
                    </td>
                    <td className="p-3 text-right whitespace-nowrap">
                      <Button variant="ghost" size="sm" onClick={() => setEnrollFor(c)}>
                        <UsersIcon className="w-3.5 h-3.5" /> Enrollments
                      </Button>
                      {c.status === 'DRAFT' && (
                        <Button
                          variant="ghost"
                          size="sm"
                          loading={lifecycle.isPending && lifecycle.variables?.action === 'activate'}
                          onClick={() => lifecycle.mutate({ id: c.id, action: 'activate' })}
                        >
                          Activate
                        </Button>
                      )}
                      {c.status === 'ACTIVE' && (
                        <>
                          <Button
                            variant="ghost"
                            size="sm"
                            loading={lifecycle.isPending && lifecycle.variables?.action === 'end'}
                            onClick={() => lifecycle.mutate({ id: c.id, action: 'end' })}
                          >
                            End
                          </Button>
                          <Button
                            variant="ghost"
                            size="sm"
                            loading={lifecycle.isPending && lifecycle.variables?.action === 'cancel'}
                            onClick={() => {
                              if (!window.confirm(`Cancel "${c.name}"?\n\nEvery active gift from this campaign is revoked immediately.`)) return;
                              lifecycle.mutate({ id: c.id, action: 'cancel' });
                            }}
                          >
                            <X className="w-3.5 h-3.5" /> Cancel
                          </Button>
                        </>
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
        <CreateCampaignModal
          onClose={() => setShowCreate(false)}
          onCreated={() => {
            setShowCreate(false);
            invalidate();
          }}
        />
      )}

      {enrollFor && (
        <EnrollmentsModal
          campaign={enrollFor}
          onClose={() => setEnrollFor(null)}
          onChanged={invalidate}
        />
      )}
    </>
  );
}

// ── create modal ───────────────────────────────────────────────────────────────

function CreateCampaignModal({
  onClose,
  onCreated,
}: {
  onClose: () => void;
  onCreated: () => void;
}) {
  const [name, setName] = useState('');
  const [type, setType] = useState<CampaignType>('HOLIDAY');
  const [segmentPlans, setSegmentPlans] = useState<string[]>(['B2C_FREE']);
  const [durationDays, setDurationDays] = useState('30');
  const [startsAt, setStartsAt] = useState(() => toDateInput(new Date()));
  const [endsAt, setEndsAt] = useState(() =>
    toDateInput(new Date(Date.now() + 60 * 86_400_000)));
  const [exclusive, setExclusive] = useState(false);
  const [status, setStatus] = useState<'DRAFT' | 'ACTIVE'>('DRAFT');

  // package editor rows
  const [pkg, setPkg] = useState<Record<string, EntitlementScalar>>({});
  const [rowKey, setRowKey] = useState('');
  const [rowValue, setRowValue] = useState('');

  const catalogQuery = useQuery({
    queryKey: ['entitlement-catalog'],
    queryFn: () => entitlementsApi.catalog(),
  });
  const catalog = useMemo<CatalogKey[]>(() => catalogQuery.data?.data ?? [], [catalogQuery.data]);
  const effectiveRowKey = rowKey || catalog[0]?.key || '';
  const rowMeta = catalog.find((k) => k.key === effectiveRowKey);

  const mutation = useMutation({
    mutationFn: campaignsApi.create,
    onSuccess: onCreated,
  });

  function addRow() {
    if (!effectiveRowKey) return;
    const parsed: EntitlementScalar | null =
      rowMeta?.type === 'BOOLEAN' ? rowValue === 'true' : Number(rowValue);
    if (rowMeta?.type === 'NUMBER' && (Number.isNaN(parsed) || (parsed as number) < -1)) return;
    setPkg((p) => ({ ...p, [effectiveRowKey]: parsed as EntitlementScalar }));
    setRowValue('');
    setRowKey('');
  }

  const canSubmit =
    name.trim().length > 0 &&
    segmentPlans.length > 0 &&
    Object.keys(pkg).length > 0 &&
    Number(durationDays) >= 1 &&
    Number(durationDays) <= 365 &&
    startsAt.length > 0 &&
    endsAt.length > 0 &&
    new Date(endsAt) > new Date(startsAt);

  function submit() {
    mutation.mutate({
      name: name.trim(),
      type,
      segmentPlans,
      entitlementPackage: pkg,
      durationDays: Number(durationDays),
      startsAt: new Date(startsAt).toISOString(),
      endsAt: new Date(endsAt).toISOString(),
      exclusive,
      status,
    });
  }

  return (
    <Modal open onClose={onClose} title="New giveaway campaign" size="lg">
      <div className="space-y-4">
        <div className="grid grid-cols-2 gap-3">
          <label className="block">
            <span className="text-xs text-text-secondary">Name</span>
            <Input
              value={name}
              onChange={(e) => setName(e.target.value)}
              placeholder="e.g. Holiday bundle 2026"
              className="mt-1 w-full"
            />
          </label>
          <label className="block">
            <span className="text-xs text-text-secondary">Type</span>
            <Select
              value={type}
              onChange={(e) => setType(e.target.value as CampaignType)}
              className="mt-1 w-full"
            >
              {(Object.keys(TYPE_LABEL) as CampaignType[]).map((t) => (
                <option key={t} value={t}>{TYPE_LABEL[t]}</option>
              ))}
            </Select>
          </label>
        </div>

        <div>
          <span className="text-xs text-text-secondary">Target plans</span>
          <div className="mt-1 flex flex-wrap gap-2">
            {PLAN_OPTIONS.map((p) => (
              <label key={p} className="inline-flex items-center gap-1.5 text-xs">
                <input
                  type="checkbox"
                  checked={segmentPlans.includes(p)}
                  onChange={(e) =>
                    setSegmentPlans((cur) =>
                      e.target.checked ? [...cur, p] : cur.filter((x) => x !== p))
                  }
                />
                {p}
              </label>
            ))}
          </div>
        </div>

        <div>
          <span className="text-xs text-text-secondary">Benefits (absolute values — what the customer gets)</span>
          <div className="mt-1 flex flex-wrap items-center gap-2">
            <Select
              value={effectiveRowKey}
              onChange={(e) => setRowKey(e.target.value)}
              className="w-72"
              aria-label="Benefit key"
            >
              {catalog.map((k) => (
                <option key={k.key} value={k.key}>
                  {k.key} · {k.type.toLowerCase()}
                </option>
              ))}
            </Select>
            {rowMeta?.type === 'BOOLEAN' ? (
              <Select value={rowValue} onChange={(e) => setRowValue(e.target.value)} className="w-28">
                <option value="">…</option>
                <option value="true">on</option>
                <option value="false">off</option>
              </Select>
            ) : (
              <Input
                type="number"
                value={rowValue}
                onChange={(e) => setRowValue(e.target.value)}
                placeholder="-1 = unlimited"
                className="w-32"
              />
            )}
            <Button variant="ghost" size="sm" onClick={addRow} disabled={!effectiveRowKey || rowValue === ''}>
              <Plus className="w-3.5 h-3.5" /> Add
            </Button>
          </div>
          {Object.keys(pkg).length > 0 && (
            <div className="mt-2 flex flex-wrap gap-1.5">
              {Object.entries(pkg).map(([k, v]) => (
                <span
                  key={k}
                  className="inline-flex items-center gap-1.5 rounded-full border border-primary/30 bg-primary/10 px-2.5 py-0.5 text-xs"
                >
                  <code>{k}</code> = {formatScalar(v)}
                  <button
                    type="button"
                    aria-label={`Remove ${k}`}
                    onClick={() => setPkg((cur) => {
                      const next = { ...cur };
                      delete next[k];
                      return next;
                    })}
                  >
                    <X className="w-3 h-3" />
                  </button>
                </span>
              ))}
            </div>
          )}
        </div>

        <div className="grid grid-cols-3 gap-3">
          <label className="block">
            <span className="text-xs text-text-secondary">Duration per customer (days)</span>
            <Input
              type="number"
              value={durationDays}
              onChange={(e) => setDurationDays(e.target.value)}
              className="mt-1 w-full"
            />
          </label>
          <label className="block">
            <span className="text-xs text-text-secondary">Window starts</span>
            <Input
              type="datetime-local"
              value={startsAt}
              onChange={(e) => setStartsAt(e.target.value)}
              className="mt-1 w-full"
            />
          </label>
          <label className="block">
            <span className="text-xs text-text-secondary">Window ends</span>
            <Input
              type="datetime-local"
              value={endsAt}
              onChange={(e) => setEndsAt(e.target.value)}
              className="mt-1 w-full"
            />
          </label>
        </div>

        <div className="flex flex-wrap items-center gap-4">
          <label className="inline-flex items-center gap-1.5 text-xs">
            <input
              type="checkbox"
              checked={exclusive}
              onChange={(e) => setExclusive(e.target.checked)}
            />
            Exclusive — enrolling replaces this customer&apos;s other active gifts
          </label>
          <label className="inline-flex items-center gap-1.5 text-xs">
            <span className="text-text-secondary">Start as:</span>
            <Select
              value={status}
              onChange={(e) => setStatus(e.target.value as 'DRAFT' | 'ACTIVE')}
              className="w-28"
            >
              <option value="DRAFT">Draft</option>
              <option value="ACTIVE">Active</option>
            </Select>
          </label>
        </div>

        {mutation.isError && (
          <p className="text-xs text-error">{friendlyError(mutation.error, 'Could not create the campaign')}</p>
        )}

        <div className="flex justify-end gap-2 pt-2">
          <Button variant="ghost" onClick={onClose}>Cancel</Button>
          <Button onClick={submit} disabled={!canSubmit} loading={mutation.isPending}>
            Create campaign
          </Button>
        </div>
      </div>
    </Modal>
  );
}

// ── enrollments modal ──────────────────────────────────────────────────────────

function EnrollmentsModal({
  campaign,
  onClose,
  onChanged,
}: {
  campaign: Campaign;
  onClose: () => void;
  onChanged: () => void;
}) {
  const [customerId, setCustomerId] = useState('');

  const usersQuery = useQuery({
    queryKey: ['users', 'campaign-enroll-picker'],
    queryFn: () => usersApi.list(0, 100),
  });
  const enrollmentsQuery = useQuery({
    queryKey: ['campaign-enrollments', campaign.id],
    queryFn: () => campaignsApi.enrollments(campaign.id),
  });

  const enroll = useMutation({
    mutationFn: (uid: string) => campaignsApi.enroll(campaign.id, uid),
    onSuccess: () => {
      setCustomerId('');
      enrollmentsQuery.refetch();
      onChanged();
    },
  });
  const unenroll = useMutation({
    mutationFn: (uid: string) => campaignsApi.cancelEnrollment(campaign.id, uid),
    onSuccess: () => {
      enrollmentsQuery.refetch();
      onChanged();
    },
  });

  const users = usersQuery.data?.data ?? [];
  const emailOf = (uid: string) => users.find((u) => u.id === uid)?.email ?? uid.slice(0, 8);
  const enrollments = enrollmentsQuery.data?.data ?? [];

  return (
    <Modal open onClose={onClose} title={`Enrollments — ${campaign.name}`} size="lg">
      <div className="space-y-4">
        {campaign.status === 'ACTIVE' ? (
          <div className="flex flex-wrap items-center gap-2">
            <Select
              value={customerId}
              onChange={(e) => setCustomerId(e.target.value)}
              className="w-72"
              aria-label="Customer to enroll"
            >
              <option value="">Select a customer…</option>
              {users.map((u) => (
                <option key={u.id} value={u.id}>{u.email}</option>
              ))}
            </Select>
            <Button
              size="sm"
              disabled={!customerId}
              loading={enroll.isPending}
              onClick={() => enroll.mutate(customerId)}
            >
              <Plus className="w-3.5 h-3.5" /> Gift this campaign
            </Button>
          </div>
        ) : (
          <p className="text-xs text-text-secondary">
            Only an ACTIVE campaign can be gifted. Current status: {campaign.status}.
          </p>
        )}
        {enroll.isError && (
          <p className="text-xs text-error">{friendlyError(enroll.error, 'Could not enroll')}</p>
        )}

        {enrollmentsQuery.isLoading ? (
          <Skeleton className="h-20" />
        ) : enrollmentsQuery.isError ? (
          <ErrorState
            message={friendlyError(enrollmentsQuery.error, 'Could not load enrollments')}
            onRetry={() => enrollmentsQuery.refetch()}
          />
        ) : enrollments.length === 0 ? (
          <p className="text-xs text-text-secondary">Nobody has received this campaign yet.</p>
        ) : (
          <div className="overflow-x-auto">
            <table className="w-full text-sm">
              <thead>
                <tr className="border-b border-white/5 text-xs uppercase tracking-wider text-text-secondary">
                  <th className="text-left p-2 font-medium">Customer</th>
                  <th className="text-left p-2 font-medium">Granted</th>
                  <th className="text-left p-2 font-medium">Expires</th>
                  <th className="text-left p-2 font-medium">Status</th>
                  <th className="text-right p-2 font-medium">Actions</th>
                </tr>
              </thead>
              <tbody>
                {enrollments.map((e) => (
                  <tr key={e.id} className="border-b border-white/5 last:border-0">
                    <td className="p-2 text-xs">{emailOf(e.customerUserId)}</td>
                    <td className="p-2 text-xs text-text-secondary">{new Date(e.grantedAt).toLocaleDateString()}</td>
                    <td className="p-2 text-xs text-text-secondary">{new Date(e.expiresAt).toLocaleDateString()}</td>
                    <td className="p-2"><Badge variant={e.status === 'ACTIVE' ? 'success' : 'neutral'}>{e.status}</Badge></td>
                    <td className="p-2 text-right">
                      {e.status === 'ACTIVE' && (
                        <Button
                          variant="ghost"
                          size="sm"
                          loading={unenroll.isPending && unenroll.variables === e.customerUserId}
                          onClick={() => unenroll.mutate(e.customerUserId)}
                        >
                          <X className="w-3.5 h-3.5" /> Revoke
                        </Button>
                      )}
                    </td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </div>
    </Modal>
  );
}
