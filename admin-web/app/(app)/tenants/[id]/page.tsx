'use client';

// =============================================================================
// SHE V3 Admin — Tenant detail (local-first kit — FULL REPLACEMENT)
// =============================================================================
// The repo page had one working tab (Branding) and three hardcoded lies:
// "No audit events for this tenant yet", "No invoices yet", "No API keys yet".
// This replacement wires them all:
//
//   Audit    → GET /api/admin/tenants/{id}/audit-log (repo endpoint, unused)
//   Billing  → GET /api/admin/tenants/{id}/billing (kit backend B5) + mark-paid
//              via the repo's /api/admin/billing/invoices/{id}/mark-paid
//   API Keys → GET/POST/DELETE /api/admin/tenants/{id}/api-keys (kit backend B5)
//   Status   → PUT /api/admin/tenants/{id}/status — suspend/activate/terminate
//              finally has UI (it is also on the list page now)
//
// The billing and API-keys tabs need backend kit B5+B6 deployed. Until then
// they degrade to an explicit "not deployed" state — never fake data.
// =============================================================================

import { useState } from 'react';
import { useParams } from 'next/navigation';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  Palette, Key, ScrollText, CreditCard, Save, Ban, CheckCircle, XCircle, Plus, Trash2, Copy,
} from 'lucide-react';
import { friendlyError } from '@/lib/api/errors';
import { billingApi } from '@/lib/api';
import { tenantsApi } from '@/lib/api/tenants';
import { ApiError } from '@/lib/api/client';
import { tenantAdminApi, type CreateApiKeyInput } from '@/lib/api/admin-ops';
import { API_KEY_SCOPES } from '@/lib/api/nodes';
import { formatRelative } from '@/lib/local-store-format';
import type { BrandingConfig, Tenant, AuditLogEntry, ApiKey, ApiKeyWithSecret } from '@/lib/types';
import {
  Card, CardBody, Badge, Button, Input, Skeleton, Modal, EmptyState, ErrorState,
} from '@/lib/components/ui';

const FORBIDDEN_HUES = ['#4F46E5', '#6366F1', '#7C3AED', '#8B5CF6', '#A855F7', '#9333EA'];

/** A 404 means "backend kit B6 not deployed" — render a hint instead of a
 *  scary error. Anything else is a real failure. */
function isNotDeployed(e: unknown): boolean {
  return e instanceof ApiError && e.statusCode === 404;
}

export default function TenantDetailPage() {
  const params = useParams<{ id: string }>();
  // Next 16: useParams() is nullable
  const id = params?.id ?? '';
  const [activeTab, setActiveTab] = useState('branding');
  const tabs = [
    { id: 'branding', label: 'Branding', icon: Palette },
    { id: 'apikeys', label: 'API Keys', icon: Key },
    { id: 'audit', label: 'Audit Log', icon: ScrollText },
    { id: 'billing', label: 'Billing', icon: CreditCard },
  ];

  const { data: tenantData, isLoading } = useQuery({
    queryKey: ['tenant', id],
    queryFn: () => tenantsApi.get(id),
    enabled: id !== '',
  });
  const tenant = tenantData?.data;

  if (isLoading) return <div className="space-y-4">{[1, 2, 3].map(i => <Skeleton key={i} className="h-24" />)}</div>;
  if (!tenant) return <p className="text-text-secondary">Tenant not found</p>;

  return (
    <>
      <div className="flex flex-wrap items-start justify-between gap-4 mb-6">
        <div>
          <h1 className="text-2xl font-semibold">{tenant.name}</h1>
          <p className="text-sm text-text-secondary mt-1">
            {tenant.subdomain}.she.et · {tenant.plan} · <StatusBadge status={tenant.status} />
          </p>
        </div>
        <StatusActions tenant={tenant} />
      </div>

      <div className="flex gap-1 bg-surface rounded-lg p-1 mb-6 overflow-x-auto">
        {tabs.map((tab) => {
          const Icon = tab.icon;
          return (
            <button key={tab.id} onClick={() => setActiveTab(tab.id)}
              className={`flex items-center gap-2 px-4 py-2 rounded-lg text-sm font-medium transition-colors whitespace-nowrap ${activeTab === tab.id ? 'bg-primary text-white' : 'text-text-secondary hover:text-text-primary'}`}>
              <Icon className="w-4 h-4" />{tab.label}
            </button>
          );
        })}
      </div>

      {activeTab === 'branding' && <BrandingTab tenantId={id} branding={tenant.branding_config} />}
      {activeTab === 'apikeys' && <ApiKeysTab tenantId={id} />}
      {activeTab === 'audit' && <AuditTab tenantId={id} />}
      {activeTab === 'billing' && <BillingTab tenantId={id} />}
    </>
  );
}

// ---- Status ----------------------------------------------------------------

function StatusBadge({ status }: { status: string }) {
  const variant = status === 'ACTIVE' ? 'success' : status === 'SUSPENDED' ? 'warning' : status === 'TERMINATED' ? 'error' : status === 'TRIAL' ? 'primary' : 'neutral';
  return <Badge variant={variant as 'success' | 'warning' | 'error' | 'primary' | 'neutral'}>{status}</Badge>;
}

function StatusActions({ tenant }: { tenant: Tenant }) {
  const queryClient = useQueryClient();
  const [error, setError] = useState('');

  const mutation = useMutation({
    mutationFn: (status: string) => tenantsApi.updateStatus(tenant.id, status),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['tenant', tenant.id] });
      queryClient.invalidateQueries({ queryKey: ['tenants'] });
      setError('');
    },
    onError: (e) => setError(friendlyError(e, 'Failed to update status')),
  });

  const act = (status: string, label: string, confirmText?: string) => {
    if (confirmText && !window.confirm(confirmText)) return;
    mutation.mutate(status);
  };

  return (
    <div className="flex items-center gap-2">
      {error && <span className="text-sm text-error">{error}</span>}
      {tenant.status !== 'TERMINATED' && tenant.status !== 'SUSPENDED' && (
        <Button variant="secondary" size="sm" loading={mutation.isPending}
          onClick={() => act('SUSPENDED', 'Suspend',
            `Suspend ${tenant.name}?\n\nThe tenant's users stop being able to sign in and devices stop being served until reactivated. Use Suspend (not Terminate) for payment disputes.`)}>
          <Ban className="w-4 h-4" /> Suspend
        </Button>
      )}
      {tenant.status === 'SUSPENDED' && (
        <Button variant="secondary" size="sm" loading={mutation.isPending}
          onClick={() => act('ACTIVE', 'Reactivate')}>
          <CheckCircle className="w-4 h-4" /> Reactivate
        </Button>
      )}
      {tenant.status !== 'TERMINATED' && (
        <Button variant="danger" size="sm" loading={mutation.isPending}
          onClick={() => act('TERMINATED', 'Terminate',
            `Terminate ${tenant.name}?\n\nEnd state — the tenant stops serving. Prefer Suspend for payment disputes.`)}>
          <XCircle className="w-4 h-4" /> Terminate
        </Button>
      )}
    </div>
  );
}

// ---- Branding (unchanged from the repo page, incl. its BUG-09 fix) -----------

function BrandingTab({ tenantId, branding }: { tenantId: string; branding: BrandingConfig | null }) {
  const queryClient = useQueryClient();
  const [appName, setAppName] = useState(branding?.app_name || '');
  const [color, setColor] = useState(branding?.primary_color || '#0066CC');
  const [supportEmail, setSupportEmail] = useState(branding?.support_email || '');
  const [supportPhone, setSupportPhone] = useState(branding?.support_phone || '');
  const [saved, setSaved] = useState(false);

  // BUG-09 fix: sync local state when the branding prop changes (after a
  // mutation invalidates + refetches). Done as adjust-state-during-render with
  // a previous-value guard — the React-recommended replacement for the old
  // setState-in-effect sync (react-hooks/set-state-in-effect): React discards
  // the intermediate render and re-renders with the new fields immediately.
  const [syncedBranding, setSyncedBranding] = useState(branding);
  if (branding !== syncedBranding) {
    setSyncedBranding(branding);
    if (branding) {
      setAppName(branding.app_name || '');
      setColor(branding.primary_color || '#0066CC');
      setSupportEmail(branding.support_email || '');
      setSupportPhone(branding.support_phone || '');
    }
  }

  const mutation = useMutation({
    mutationFn: () => tenantsApi.updateBranding(tenantId, {
      app_name: appName, primary_color: color,
      support_email: supportEmail, support_phone: supportPhone,
      primary_language: branding?.primary_language || 'am',
    }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['tenant', tenantId] });
      setSaved(true);
      setTimeout(() => setSaved(false), 2000);
    },
  });

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (FORBIDDEN_HUES.includes(color.toUpperCase())) {
      alert('This hue is reserved for the SHE platform. Please choose a different brand color.');
      return;
    }
    mutation.mutate();
  };

  return (
    <Card><CardBody>
      <form onSubmit={handleSubmit} className="space-y-4 max-w-2xl">
        <div className="grid grid-cols-2 gap-4">
          <div>
            <label htmlFor="brand-app-name" className="block text-sm text-text-secondary mb-1">App Name</label>
            <Input id="brand-app-name" value={appName} onChange={e => setAppName(e.target.value)} placeholder="Ethio Telecom Smart Home" />
          </div>
          <div>
            <label htmlFor="brand-color" className="block text-sm text-text-secondary mb-1">Primary Color</label>
            <div className="flex gap-2">
              <input type="color" aria-label="Primary color picker" value={color} onChange={e => setColor(e.target.value)} className="w-12 h-10 rounded-lg bg-transparent border border-white/10 cursor-pointer" />
              <Input id="brand-color" value={color} onChange={e => setColor(e.target.value)} className="font-mono" />
            </div>
          </div>
          <div>
            <label htmlFor="brand-support-email" className="block text-sm text-text-secondary mb-1">Support Email</label>
            <Input id="brand-support-email" type="email" value={supportEmail} onChange={e => setSupportEmail(e.target.value)} placeholder="support@tenant.she.et" />
          </div>
          <div>
            <label htmlFor="brand-support-phone" className="block text-sm text-text-secondary mb-1">Support Phone</label>
            <Input id="brand-support-phone" value={supportPhone} onChange={e => setSupportPhone(e.target.value)} placeholder="+251911234567" />
          </div>
        </div>
        <Button type="submit" loading={mutation.isPending}>
          <Save className="w-4 h-4" /> {saved ? 'Saved!' : 'Save Branding'}
        </Button>
      </form>
    </CardBody></Card>
  );
}

// ---- Audit (was: hardcoded "No audit events") --------------------------------

function AuditTab({ tenantId }: { tenantId: string }) {
  const { data, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['tenant-audit', tenantId],
    queryFn: () => tenantAdminApi.auditLog(tenantId, 0, 50),
  });
  const entries: AuditLogEntry[] = data?.data ?? [];

  if (isLoading) return <Card><CardBody><div className="space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-12" />)}</div></CardBody></Card>;
  if (isError) {
    return <Card><CardBody><ErrorState message={friendlyError(error, 'Failed to load audit log')} onRetry={() => refetch()} /></CardBody></Card>;
  }
  if (entries.length === 0) {
    return <EmptyState icon={ScrollText} title="No audit events for this tenant yet" description="Admin actions, device events and payment events for this tenant will appear here" />;
  }

  return (
    <Card className="overflow-hidden">
      <table className="w-full">
        <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
          <th className="text-left p-4 font-medium">Timestamp</th>
          <th className="text-left p-4 font-medium">Event</th>
          <th className="text-left p-4 font-medium">Actor</th>
          <th className="text-left p-4 font-medium">IP</th>
        </tr></thead>
        <tbody>
          {entries.map(e => (
            <tr key={e.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
              <td className="p-4 text-sm text-text-secondary whitespace-nowrap">{new Date(e.created_at).toLocaleString()}</td>
              <td className="p-4"><code className="text-xs text-primary bg-primary/10 px-2 py-1 rounded">{e.action}</code></td>
              <td className="p-4"><Badge variant={e.actor_type === 'PLATFORM_ADMIN' ? 'error' : e.actor_type === 'SYSTEM' ? 'neutral' : 'primary'}>{e.actor_type}</Badge></td>
              <td className="p-4 text-sm text-text-secondary font-mono">{e.ip_address || '—'}</td>
            </tr>
          ))}
        </tbody>
      </table>
      <div className="px-4 py-3 border-t border-white/5 text-xs text-text-secondary">
        Showing {entries.length}{data?.meta?.total !== undefined ? ` of ${data.meta.total}` : ''} events
      </div>
    </Card>
  );
}

// ---- Billing (was: hardcoded "No invoices yet") -------------------------------

function BillingTab({ tenantId }: { tenantId: string }) {
  const { data, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['tenant-billing', tenantId],
    queryFn: () => tenantAdminApi.billing(tenantId),
    retry: false,
  });
  const billing = data?.data;

  const queryClient = useQueryClient();
  const markPaid = useMutation({
    mutationFn: (invoiceId: string) => billingApi.markPaid(invoiceId, 'manual'),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['tenant-billing', tenantId] }),
  });

  if (isLoading) return <div className="grid grid-cols-1 md:grid-cols-3 gap-4 mb-6">{[1, 2, 3].map(i => <Skeleton key={i} className="h-28" />)}</div>;
  if (isError) {
    if (isNotDeployed(error)) {
      return <EmptyState icon={CreditCard} title="Per-tenant billing needs backend kit B6"
        description="Deploy backend/TenantScopedAdminController.java (kit B5+B6) to expose GET /api/admin/tenants/{id}/billing. The repo's /api/admin/billing endpoints are caller-tenant scoped and cannot show another tenant's invoices." />;
    }
    return <Card><CardBody><ErrorState message={friendlyError(error, 'Failed to load billing')} onRetry={() => refetch()} /></CardBody></Card>;
  }
  if (!billing) return null;

  const statusVariant = (s: string) =>
    s === 'PAID' ? 'success' : s === 'PENDING' ? 'warning' : s === 'FAILED' ? 'error' : 'neutral';

  return (
    <>
      <div className="grid grid-cols-1 md:grid-cols-4 gap-4 mb-6">
        <MiniStat label="MRR" value={`${billing.mrr_etb} ETB`} />
        <MiniStat label="Outstanding" value={`${billing.outstanding_etb} ETB`} tone="error" />
        <MiniStat label="Payments" value={billing.total_payments} />
        <Card className="p-5">
          <p className="text-sm text-text-secondary mb-2">Active subscription</p>
          {billing.active_subscription ? (
            <>
              <p className="text-lg font-bold">{billing.active_subscription.plan}</p>
              <p className="text-xs text-text-secondary mt-1">
                expires {billing.active_subscription.expires_at
                  ? new Date(billing.active_subscription.expires_at).toLocaleDateString()
                  : '—'}
              </p>
            </>
          ) : (
            <p className="text-lg font-bold text-text-secondary">—</p>
          )}
        </Card>
      </div>

      <Card className="overflow-hidden">
        <div className="p-5 border-b border-white/5 font-semibold">Invoices</div>
        {billing.payments.length === 0 ? (
          <EmptyState icon={CreditCard} title="No invoices yet" description="B2B invoices auto-generate on the 25th of each month" />
        ) : (
          <table className="w-full">
            <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
              <th className="text-left p-4 font-medium">Date</th>
              <th className="text-left p-4 font-medium">Amount</th>
              <th className="text-left p-4 font-medium">Plan</th>
              <th className="text-left p-4 font-medium">Status</th>
              <th className="text-left p-4 font-medium">Paid At</th>
              <th className="text-right p-4 font-medium">Actions</th>
            </tr></thead>
            <tbody>
              {billing.payments.map(inv => (
                <tr key={inv.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                  <td className="p-4 text-sm">{new Date(inv.created_at).toLocaleDateString()}</td>
                  <td className="p-4 text-sm font-medium">{inv.amount_etb} ETB</td>
                  <td className="p-4"><Badge variant="primary">{inv.plan}</Badge></td>
                  <td className="p-4"><Badge variant={statusVariant(inv.status)}>{inv.status}</Badge></td>
                  <td className="p-4 text-sm text-text-secondary">{inv.paid_at ? new Date(inv.paid_at).toLocaleDateString() : '—'}</td>
                  <td className="p-4 text-right">
                    {inv.status === 'PENDING' && (
                      <Button size="sm" variant="secondary" loading={markPaid.isPending}
                        onClick={() => { if (window.confirm('Mark this invoice as paid (manual bank transfer)?')) markPaid.mutate(inv.id); }}>
                        Mark paid
                      </Button>
                    )}
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>
    </>
  );
}

function MiniStat({ label, value, tone }: { label: string; value: string | number; tone?: 'error' }) {
  return (
    <Card className="p-5">
      <p className="text-sm text-text-secondary mb-2">{label}</p>
      <p className={`text-2xl font-bold ${tone === 'error' ? 'text-error' : ''}`}>{value}</p>
    </Card>
  );
}

// ---- API Keys (was: hardcoded "No API keys yet" + dead Generate button) ------

function ApiKeysTab({ tenantId }: { tenantId: string }) {
  const queryClient = useQueryClient();
  const [createOpen, setCreateOpen] = useState(false);
  const [created, setCreated] = useState<ApiKeyWithSecret | null>(null);
  const [copied, setCopied] = useState(false);

  const { data, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['tenant-api-keys', tenantId],
    queryFn: () => tenantAdminApi.apiKeys(tenantId),
    retry: false,
  });
  const keys: ApiKey[] = data?.data ?? [];

  const revoke = useMutation({
    mutationFn: (keyId: string) => tenantAdminApi.revokeApiKey(tenantId, keyId),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: ['tenant-api-keys', tenantId] }),
  });

  const copyKey = async () => {
    if (!created) return;
    try {
      await navigator.clipboard.writeText(created.api_key);
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {}
  };

  if (isLoading) return <Card><CardBody><div className="space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-12" />)}</div></CardBody></Card>;
  if (isError) {
    if (isNotDeployed(error)) {
      return <EmptyState icon={Key} title="Per-tenant API keys need backend kit B6"
        description="Deploy backend/TenantScopedAdminController.java (kit B5+B6) to expose /api/admin/tenants/{id}/api-keys. The repo's /api/v3/tenant/api-keys lists the CALLER's tenant keys, not this tenant's." />;
    }
    return <Card><CardBody><ErrorState message={friendlyError(error, 'Failed to load API keys')} onRetry={() => refetch()} /></CardBody></Card>;
  }

  return (
    <Card>
      <CardBody>
        <div className="flex justify-between items-center mb-4">
          <div>
            <h3 className="font-semibold">API Keys</h3>
            <p className="text-xs text-text-secondary mt-0.5">For B2B-1000+ tenants integrating with the SHE API</p>
          </div>
          <Button size="sm" onClick={() => setCreateOpen(true)}><Plus className="w-4 h-4" /> Generate Key</Button>
        </div>

        {keys.length === 0 ? (
          <p className="text-sm text-text-secondary text-center py-8">No API keys yet for this tenant.</p>
        ) : (
          <table className="w-full">
            <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
              <th className="text-left p-3 font-medium">Name</th>
              <th className="text-left p-3 font-medium">Prefix</th>
              <th className="text-left p-3 font-medium">Scopes</th>
              <th className="text-left p-3 font-medium">Last Used</th>
              <th className="text-left p-3 font-medium">Expires</th>
              <th className="text-right p-3 font-medium"></th>
            </tr></thead>
            <tbody>
              {keys.map(k => (
                <tr key={k.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                  <td className="p-3 text-sm font-medium">{k.name}</td>
                  <td className="p-3 text-sm font-mono text-text-secondary">{k.key_prefix}…</td>
                  <td className="p-3">
                    <div className="flex flex-wrap gap-1">
                      {(k.scopes ?? []).map(s => <Badge key={s} variant="neutral">{s}</Badge>)}
                    </div>
                  </td>
                  <td className="p-3 text-sm text-text-secondary">{k.last_used_at ? formatRelative(k.last_used_at) : 'Never'}</td>
                  <td className="p-3 text-sm text-text-secondary">{k.expires_at ? new Date(k.expires_at).toLocaleDateString() : 'Never'}</td>
                  <td className="p-3 text-right">
                    <Button size="sm" variant="danger" loading={revoke.isPending}
                      onClick={() => { if (window.confirm(`Revoke "${k.name}"? Applications using it stop working immediately.`)) revoke.mutate(k.id); }}>
                      <Trash2 className="w-4 h-4" /> Revoke
                    </Button>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </CardBody>

      {createOpen && (
        <CreateKeyModal
          tenantId={tenantId}
          onClose={() => setCreateOpen(false)}
          onCreated={(k) => { setCreateOpen(false); setCreated(k); setCopied(false); }}
        />
      )}
      {created && (
        <Modal open onClose={() => setCreated(null)} title="API key created" size="lg">
          <div className="space-y-4">
            <p className="text-sm text-warning font-medium">
              Copy this key now — it is shown only once. The stored row keeps only a hash.
            </p>
            <div className="flex gap-2">
              <Input value={created.api_key} readOnly className="font-mono text-xs" />
              <Button variant="secondary" size="sm" onClick={copyKey}>
                {copied ? 'Copied!' : <><Copy className="w-4 h-4" /> Copy</>}
              </Button>
            </div>
            <p className="text-xs text-text-secondary">
              Prefix {created.key_prefix}… · scopes: {(created.scopes ?? []).join(', ') || 'devices:read'}
            </p>
            <Button onClick={() => setCreated(null)}>Done — I saved it</Button>
          </div>
        </Modal>
      )}
    </Card>
  );
}

function CreateKeyModal({ tenantId, onClose, onCreated }: {
  tenantId: string;
  onClose: () => void;
  onCreated: (key: ApiKeyWithSecret) => void;
}) {
  const [name, setName] = useState('');
  const [scopes, setScopes] = useState<string[]>(['devices:read']);
  const [expiresAt, setExpiresAt] = useState('');
  const [error, setError] = useState('');

  const mutation = useMutation({
    mutationFn: (input: CreateApiKeyInput) => tenantAdminApi.createApiKey(tenantId, input),
    onSuccess: (res) => onCreated(res.data),
    onError: (e) => setError(friendlyError(e, 'Failed to create API key')),
  });

  const toggleScope = (s: string) => {
    setScopes(prev => prev.includes(s) ? prev.filter(x => x !== s) : [...prev, s]);
  };

  return (
    <Modal open onClose={onClose} title="Generate API Key">
      <form onSubmit={e => { e.preventDefault(); mutation.mutate({ name, scopes, expires_at: expiresAt || undefined }); }}
        className="space-y-4">
        <div>
          <label htmlFor="apikey-name" className="block text-sm text-text-secondary mb-1">Key name</label>
          <Input id="apikey-name" value={name} onChange={e => setName(e.target.value)} placeholder="Integration server" required />
        </div>
        <div>
          <span id="apikey-scopes-label" className="block text-sm text-text-secondary mb-1">Scopes</span>
          <div className="space-y-1.5" role="group" aria-labelledby="apikey-scopes-label">
            {API_KEY_SCOPES.map(s => (
              <label key={s} className="flex items-center gap-2 text-sm cursor-pointer">
                <input type="checkbox" checked={scopes.includes(s)} onChange={() => toggleScope(s)}
                  className="rounded bg-background border-white/20" />
                <code className="text-xs">{s}</code>
              </label>
            ))}
          </div>
        </div>
        <div>
          <label htmlFor="apikey-expires" className="block text-sm text-text-secondary mb-1">Expires (optional)</label>
          <Input id="apikey-expires" type="date" value={expiresAt} onChange={e => setExpiresAt(e.target.value)} />
        </div>
        {error && <p className="text-sm text-error">{error}</p>}
        <div className="flex gap-3 pt-2">
          <Button type="button" variant="secondary" className="flex-1" onClick={onClose}>Cancel</Button>
          <Button type="submit" className="flex-1" loading={mutation.isPending} disabled={!name || scopes.length === 0}>
            Generate
          </Button>
        </div>
      </form>
    </Modal>
  );
}
