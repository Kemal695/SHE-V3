'use client';

// =============================================================================
// SHE V3 Admin — Tenants (local-first kit — FULL REPLACEMENT)
// =============================================================================
// Two fixes over the repo page:
//   1. The search box was a dead input (no state, no filter) — now filters
//      client-side by name/subdomain, same pattern as the Users page.
//   2. The page header promised "create, suspend, terminate" but the only
//      action that existed was create. Suspend / Activate / Terminate now ride
//      the backend's own PUT /api/admin/tenants/{id}/status (tenantsApi
//      .updateStatus — already in lib/api/tenants.ts, previously unused).
// =============================================================================

import { useState } from 'react';
import { useRouter } from 'next/navigation';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { Plus, Search, Building2, Ban, CheckCircle, XCircle } from 'lucide-react';
import { friendlyError } from '@/lib/api/errors';
import { tenantsApi } from '@/lib/api/tenants';
import type { Tenant } from '@/lib/types';
import { Card, Badge, Button, Input, Modal, PageHeader, Skeleton, EmptyState, ErrorState } from '@/lib/components/ui';

const FORBIDDEN_HUES = ['#4F46E5', '#6366F1', '#7C3AED', '#8B5CF6', '#A855F7', '#9333EA'];

const planBadgeVariant = (plan: string) => {
  if (plan.startsWith('B2B')) return 'primary' as const;
  if (plan === 'B2C_PREMIUM' || plan === 'B2C_FAMILY') return 'success' as const;
  return 'neutral' as const;
};

const statusBadgeVariant = (status: string) => {
  if (status === 'ACTIVE') return 'success' as const;
  if (status === 'TRIAL') return 'primary' as const;
  if (status === 'SUSPENDED') return 'warning' as const;
  if (status === 'TERMINATED') return 'error' as const;
  return 'neutral' as const;
};

export default function TenantsPage() {
  const router = useRouter();
  const [showCreate, setShowCreate] = useState(false);
  const [search, setSearch] = useState('');
  const [statusTarget, setStatusTarget] = useState<Tenant | null>(null);
  const [statusAction, setStatusAction] = useState<'SUSPENDED' | 'ACTIVE' | 'TERMINATED'>('SUSPENDED');
  const [actionError, setActionError] = useState('');
  const queryClient = useQueryClient();

  const { data, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['tenants'],
    queryFn: () => tenantsApi.list(),
  });

  const tenants = (data?.data || []).filter((t: Tenant) =>
    !search ||
    t.name.toLowerCase().includes(search.toLowerCase()) ||
    t.subdomain.toLowerCase().includes(search.toLowerCase())
  );

  // V3.4 review M11 — invalidate the list (and the detail) so the row's
  // status badge and action buttons reflect the change immediately.
  const statusMutation = useMutation({
    mutationFn: ({ id, status }: { id: string; status: string }) => tenantsApi.updateStatus(id, status),
    onSuccess: (_d, vars) => {
      queryClient.invalidateQueries({ queryKey: ['tenants'] });
      queryClient.invalidateQueries({ queryKey: ['tenant', vars.id] });
      setStatusTarget(null);
      setActionError('');
    },
    onError: (e) => setActionError(friendlyError(e, 'Failed to update tenant status')),
  });

  const confirmStatus = () => {
    if (!statusTarget) return;
    if (statusAction === 'TERMINATED') {
      if (!window.confirm(
        `Terminate ${statusTarget.name}?\n\nTermination is the end state — the tenant stops serving. ` +
        `Use SUSPEND first if this is a payment dispute.`)) return;
    }
    statusMutation.mutate({ id: statusTarget.id, status: statusAction });
  };

  return (
    <>
      <PageHeader title="Tenants" description="Manage B2B tenants — create, suspend, terminate" actions={
        <Button onClick={() => setShowCreate(true)}><Plus className="w-4 h-4" /> New Tenant</Button>
      } />

      <div className="relative mb-4">
        <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-text-secondary" />
        <Input
          value={search}
          onChange={e => setSearch(e.target.value)}
          placeholder="Search by name or subdomain..."
          className="pl-10"
        />
      </div>

      {actionError && (
        <div className="mb-4 p-3 rounded-lg bg-error/10 border border-error/30 text-sm text-error">{actionError}</div>
      )}

      {isLoading ? (
        <Card><div className="p-5 space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-12" />)}</div></Card>
      ) : isError ? (
        <Card><ErrorState message={friendlyError(error, 'Failed to load tenants')} onRetry={() => refetch()} /></Card>
      ) : tenants.length === 0 ? (
        <Card><EmptyState
          icon={Building2}
          title={search ? 'No tenants match your search' : 'No tenants yet'}
          description={search ? 'Try a different name or subdomain' : 'Create your first B2B tenant to get started'}
          action={search ? undefined : <Button onClick={() => setShowCreate(true)}><Plus className="w-4 h-4" /> Create Tenant</Button>}
        /></Card>
      ) : (
        <Card className="overflow-hidden">
          <table className="w-full">
            <thead>
              <tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
                <th className="text-left p-4 font-medium">Name</th>
                <th className="text-left p-4 font-medium">Subdomain</th>
                <th className="text-left p-4 font-medium">Plan</th>
                <th className="text-left p-4 font-medium">Status</th>
                <th className="text-left p-4 font-medium">Created</th>
                <th className="text-right p-4 font-medium">Actions</th>
              </tr>
            </thead>
            <tbody>
              {tenants.map((t: Tenant) => (
                <tr key={t.id} className="border-b border-white/5 last:border-0 hover:bg-white/5 transition-colors">
                  <td className="p-4 cursor-pointer" onClick={() => router.push(`/tenants/${t.id}`)}>
                    <div className="flex items-center gap-3">
                      <div className="w-8 h-8 rounded-lg bg-primary/20 flex items-center justify-center">
                        <Building2 className="w-4 h-4 text-primary" />
                      </div>
                      <span className="font-medium text-sm">{t.name}</span>
                    </div>
                  </td>
                  <td className="p-4 text-sm text-text-secondary">{t.subdomain}</td>
                  <td className="p-4"><Badge variant={planBadgeVariant(t.plan)}>{t.plan}</Badge></td>
                  <td className="p-4"><Badge variant={statusBadgeVariant(t.status)}>{t.status}</Badge></td>
                  <td className="p-4 text-sm text-text-secondary">{new Date(t.created_at).toLocaleDateString()}</td>
                  <td className="p-4">
                    <div className="flex justify-end gap-1">
                      {t.status !== 'TERMINATED' && t.status !== 'SUSPENDED' && (
                        <button className="p-1.5 rounded-lg hover:bg-white/10" title="Suspend tenant"
                          onClick={() => { setActionError(''); setStatusTarget(t); setStatusAction('SUSPENDED'); }}>
                          <Ban className="w-4 h-4 text-warning" />
                        </button>
                      )}
                      {t.status === 'SUSPENDED' && (
                        <button className="p-1.5 rounded-lg hover:bg-white/10" title="Reactivate tenant"
                          onClick={() => { setActionError(''); setStatusTarget(t); setStatusAction('ACTIVE'); }}>
                          <CheckCircle className="w-4 h-4 text-success" />
                        </button>
                      )}
                      {t.status !== 'TERMINATED' && (
                        <button className="p-1.5 rounded-lg hover:bg-white/10" title="Terminate tenant"
                          onClick={() => { setActionError(''); setStatusTarget(t); setStatusAction('TERMINATED'); }}>
                          <XCircle className="w-4 h-4 text-error" />
                        </button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}

      {showCreate && <CreateTenantModal onClose={() => setShowCreate(false)} />}

      {statusTarget && (
        <Modal
          open
          onClose={() => setStatusTarget(null)}
          title={`${statusAction === 'ACTIVE' ? 'Reactivate' : statusAction === 'SUSPENDED' ? 'Suspend' : 'Terminate'} — ${statusTarget.name}`}
        >
          <div className="space-y-4">
            <p className="text-sm text-text-secondary">
              {statusAction === 'SUSPENDED' && 'A suspended tenant stops serving but keeps all data. Reversible at any time.'}
              {statusAction === 'ACTIVE' && 'Restores full service for the tenant and its users.'}
              {statusAction === 'TERMINATED' && 'End state — the tenant stops serving. Prefer SUSPEND for payment disputes.'}
            </p>
            <div className="flex items-center gap-2 text-sm">
              <span className="text-text-secondary">Current status:</span>
              <Badge variant={statusBadgeVariant(statusTarget.status)}>{statusTarget.status}</Badge>
              <span className="text-text-secondary">→</span>
              <Badge variant={statusBadgeVariant(statusAction)}>{statusAction}</Badge>
            </div>
            {statusMutation.isError && (
              <p className="text-sm text-error">{friendlyError(statusMutation.error, 'Failed to update status')}</p>
            )}
            <div className="flex gap-3 pt-2">
              <Button variant="secondary" className="flex-1" onClick={() => setStatusTarget(null)}>Cancel</Button>
              <Button
                className="flex-1"
                variant={statusAction === 'TERMINATED' ? 'danger' : 'primary'}
                loading={statusMutation.isPending}
                onClick={confirmStatus}
              >
                {statusAction === 'ACTIVE' ? 'Reactivate' : statusAction === 'SUSPENDED' ? 'Suspend' : 'Terminate'}
              </Button>
            </div>
          </div>
        </Modal>
      )}
    </>
  );
}

function CreateTenantModal({ onClose }: { onClose: () => void }) {
  const queryClient = useQueryClient();
  const [name, setName] = useState('');
  const [subdomain, setSubdomain] = useState('');
  const [plan, setPlan] = useState('B2B_100');
  const [color, setColor] = useState('#0066CC');
  const [error, setError] = useState('');

  const mutation = useMutation({
    mutationFn: () => tenantsApi.create({
      name, subdomain, plan,
      branding_config: { app_name: name, primary_color: color, primary_language: 'am' },
    }),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['tenants'] });
      onClose();
    },
    onError: (err) => setError(friendlyError(err, 'Failed to create tenant')),
  });

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    if (FORBIDDEN_HUES.includes(color.toUpperCase())) {
      setError('This hue is reserved for the SHE platform. Please choose a different brand color.');
      return;
    }
    mutation.mutate();
  };

  return (
    <Modal open={true} onClose={onClose} title="Create New Tenant" size="md">
      {error && <div className="bg-error/10 border border-error/30 rounded-lg p-3 text-error text-sm mb-4">{error}</div>}
      <form onSubmit={handleSubmit} className="space-y-4">
        <div>
          <label htmlFor="tenant-name" className="block text-sm text-text-secondary mb-1">Tenant Name</label>
          <Input id="tenant-name" value={name} onChange={e => setName(e.target.value)} placeholder="Ethio Telecom Smart Home" required />
        </div>
        <div>
          <label htmlFor="tenant-subdomain" className="block text-sm text-text-secondary mb-1">Subdomain</label>
          <Input id="tenant-subdomain" value={subdomain} onChange={e => setSubdomain(e.target.value.toLowerCase().replace(/[^a-z0-9-]/g, ''))} placeholder="ethiotelecom" required />
          <p className="text-xs text-text-secondary mt-1">Will be accessible at: {subdomain || 'subdomain'}.she.et</p>
        </div>
        <div>
          <label htmlFor="tenant-plan" className="block text-sm text-text-secondary mb-1">Plan</label>
          <select id="tenant-plan" value={plan} onChange={e => setPlan(e.target.value)} className="w-full bg-background border border-white/10 rounded-lg px-4 py-2.5 text-sm focus:outline-none focus:border-primary">
            <option value="B2B_100">B2B-100 (≤100 devices, $100/mo)</option>
            <option value="B2B_1000">B2B-1000 (≤1000 devices, $800/mo)</option>
            <option value="B2B_UNLIMITED">B2B-Unlimited ($2000+/mo)</option>
          </select>
        </div>
        <div>
          <label htmlFor="tenant-color" className="block text-sm text-text-secondary mb-1">Primary Color</label>
          <div className="flex gap-2">
            <input type="color" aria-label="Primary color picker" value={color} onChange={e => setColor(e.target.value)} className="w-12 h-10 rounded-lg bg-transparent border border-white/10 cursor-pointer" />
            <Input id="tenant-color" value={color} onChange={e => setColor(e.target.value)} className="font-mono" />
          </div>
        </div>
        <div className="flex gap-3 pt-2">
          <Button type="button" variant="secondary" onClick={onClose} className="flex-1">Cancel</Button>
          <Button type="submit" loading={mutation.isPending} className="flex-1">Create Tenant</Button>
        </div>
      </form>
    </Modal>
  );
}
