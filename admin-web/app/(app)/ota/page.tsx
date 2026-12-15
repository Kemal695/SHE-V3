'use client';

// =============================================================================
// OTA — firmware rollout console (local-first kit — NEW route)
// =============================================================================
// Why this page exists: the backend's entire §9 OTA workflow (batches,
// per-node approvals, start/abort, approve/decline) had UI only in the mobile
// app, and the mobile OTA screen's failure copy literally tells the admin to
// "start a new rollout from the admin console" — a console that had no OTA
// surface at all (finding W-P).
//
// Access model (verified against HomeServiceImpl.getAuthorizedHomeOrThrow):
//   * Home discovery is membership-scoped: GET /api/v3/homes returns homes the
//     caller is an active member of. That is the repo's own security decision
//     (deliberately NOT tenant-wide), so the picker mirrors it.
//   * Once a home is selected, TENANT_ADMIN/SUPER_ADMIN pass requireHomeAccess
//     on any home in scope without membership — batch create/start/abort work.
//     Non-admin console sessions get the backend's 403, surfaced on the page.
// =============================================================================

import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { Package, Home as HomeIcon, Play, Square, Check, X, Plus, RefreshCw } from 'lucide-react';
import { friendlyError } from '@/lib/api/errors';
import { otaApi, validateBatchInput, type OtaBatch, type CreateBatchInput } from '@/lib/api/ota';
import { Card, CardHeader, Badge, Button, Input, Select, Modal, PageHeader, Skeleton, EmptyState, ErrorState } from '@/lib/components/ui';

const SKUS = ['SHE-R4', 'SHE-R8', 'SHE-R16', 'SHE-R24'];

const batchStatusVariant = (s: OtaBatch['status']) => {
  switch (s) {
    case 'ROLLING': return 'primary' as const;
    case 'COMPLETED': return 'success' as const;
    case 'FAILED': return 'error' as const;
    case 'ABORTED': return 'warning' as const;
    default: return 'neutral' as const; // DRAFT
  }
};

const approvalStatusVariant = (s: string) => {
  switch (s) {
    case 'APPROVED': return 'primary' as const;
    case 'IN_PROGRESS': return 'warning' as const;
    case 'COMPLETED': return 'success' as const;
    case 'FAILED': return 'error' as const;
    case 'ROLLED_BACK': return 'warning' as const;
    case 'DECLINED': return 'neutral' as const;
    default: return 'neutral' as const; // PENDING
  }
};

export default function OtaPage() {
  const queryClient = useQueryClient();
  const [homeId, setHomeId] = useState<string>('');
  const [showCreate, setShowCreate] = useState(false);
  const [detailId, setDetailId] = useState<string | null>(null);
  const [actionError, setActionError] = useState('');

  // Home discovery: member homes (repo's own model — see header comment).
  const { data: homesData, isLoading: homesLoading, isError: homesError, refetch: refetchHomes } = useQuery({
    queryKey: ['ota-homes'],
    queryFn: () => otaApi.homes(),
  });
  const homes = homesData?.data || [];
  const activeHomeId = homeId || homes[0]?.id || '';

  const { data: batchesData, isLoading: batchesLoading, isError: batchesError, refetch: refetchBatches } = useQuery({
    queryKey: ['ota-batches', activeHomeId],
    queryFn: () => otaApi.listBatches(activeHomeId),
    enabled: !!activeHomeId,
  });
  const batches: OtaBatch[] = batchesData?.data || [];

  const invalidate = () => queryClient.invalidateQueries({ queryKey: ['ota-batches', activeHomeId] });

  const startMutation = useMutation({
    mutationFn: (id: string) => otaApi.startBatch(id),
    onSuccess: () => { invalidate(); setActionError(''); },
    onError: (e) => setActionError(friendlyError(e, 'Failed to start rollout')),
  });

  const abortMutation = useMutation({
    mutationFn: (id: string) => otaApi.abortBatch(id),
    onSuccess: () => { invalidate(); setActionError(''); },
    onError: (e) => setActionError(friendlyError(e, 'Failed to abort rollout')),
  });

  const confirmStart = (b: OtaBatch) => {
    if (window.confirm(
      `Start rollout of ${b.firmware_version} to ${b.target_sku} boards (${b.rollout_percent}% of fleet)?\n\n` +
      `Every matching board will receive the ota/url MQTT push and begin the update.`)) {
      startMutation.mutate(b.id);
    }
  };

  const confirmAbort = (b: OtaBatch) => {
    if (window.confirm(
      `Abort rollout of ${b.firmware_version}?\n\n` +
      `In-flight and approved nodes are marked FAILED. Boards that already committed stay on the new firmware.`)) {
      abortMutation.mutate(b.id);
    }
  };

  return (
    <>
      <PageHeader title="OTA Rollouts" description="Firmware batches, per-node approvals, rollout control (§9)" actions={
        <Button onClick={() => { setActionError(''); setShowCreate(true); }} disabled={!activeHomeId}>
          <Plus className="w-4 h-4" /> New Batch
        </Button>
      } />

      {/* Home picker — membership-scoped by design (header comment) */}
      <div className="flex items-center gap-3 mb-4">
        <HomeIcon className="w-4 h-4 text-text-secondary" />
        <Select
          className="max-w-xs"
          value={activeHomeId}
          onChange={e => { setActionError(''); setHomeId(e.target.value); }}
          aria-label="Home"
        >
          {homes.map(h => <option key={h.id} value={h.id}>{h.name}</option>)}
        </Select>
        <span className="text-xs text-text-secondary">
          Homes you are a member of — the API&apos;s own discovery scope
        </span>
      </div>

      {actionError && (
        <div className="mb-4 p-3 rounded-lg bg-error/10 border border-error/30 text-sm text-error">{actionError}</div>
      )}

      {homesLoading ? (
        <Card><div className="p-5 space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-12" />)}</div></Card>
      ) : homesError ? (
        <Card><ErrorState message="Failed to load homes" onRetry={() => refetchHomes()} /></Card>
      ) : homes.length === 0 ? (
        <Card><EmptyState
          icon={HomeIcon}
          title="No homes to manage"
          description="OTA batches live inside a home. You are not a member of any home yet — membership is how the API scopes home discovery, so join a home (or manage rollouts from its owner's mobile app)."
        /></Card>
      ) : batchesLoading ? (
        <Card><div className="p-5 space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-12" />)}</div></Card>
      ) : batchesError ? (
        <Card><ErrorState message="Failed to load batches" onRetry={() => refetchBatches()} /></Card>
      ) : batches.length === 0 ? (
        <Card><EmptyState
          icon={Package}
          title="No firmware batches yet"
          description="Create a batch, then start it to push a signed image to matching boards"
        /></Card>
      ) : (
        <Card className="overflow-hidden">
          <table className="w-full">
            <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
              <th className="text-left p-4 font-medium">Version</th>
              <th className="text-left p-4 font-medium">Target SKU</th>
              <th className="text-left p-4 font-medium">Status</th>
              <th className="text-left p-4 font-medium">Rollout</th>
              <th className="text-left p-4 font-medium">Auto-approve</th>
              <th className="text-left p-4 font-medium">Nodes</th>
              <th className="text-left p-4 font-medium">Created</th>
              <th className="text-right p-4 font-medium">Actions</th>
            </tr></thead>
            <tbody>
              {batches.map(b => (
                <tr key={b.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                  <td className="p-4"><code className="text-sm text-primary">{b.firmware_version}</code></td>
                  <td className="p-4 text-sm">{b.target_sku}</td>
                  <td className="p-4"><Badge variant={batchStatusVariant(b.status)}>{b.status}</Badge></td>
                  <td className="p-4 text-sm text-text-secondary">{b.rollout_percent}%</td>
                  <td className="p-4 text-sm text-text-secondary">{b.auto_approve ? 'Yes' : 'No'}</td>
                  <td className="p-4 text-sm text-text-secondary">{b.approval_count}</td>
                  <td className="p-4 text-sm text-text-secondary">{new Date(b.created_at).toLocaleDateString()}</td>
                  <td className="p-4">
                    <div className="flex justify-end gap-2">
                      <Button variant="secondary" size="sm" onClick={() => { setActionError(''); setDetailId(b.id); }}>
                        <RefreshCw className="w-3.5 h-3.5" /> Details
                      </Button>
                      {b.status === 'DRAFT' && (
                        <Button variant="primary" size="sm" loading={startMutation.isPending && startMutation.variables === b.id} onClick={() => confirmStart(b)}>
                          <Play className="w-3.5 h-3.5" /> Start
                        </Button>
                      )}
                      {b.status === 'ROLLING' && (
                        <Button variant="danger" size="sm" loading={abortMutation.isPending && abortMutation.variables === b.id} onClick={() => confirmAbort(b)}>
                          <Square className="w-3.5 h-3.5" /> Abort
                        </Button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}

      {showCreate && activeHomeId && (
        <CreateBatchModal
          homeId={activeHomeId}
          onClose={() => setShowCreate(false)}
          onCreated={() => { invalidate(); setShowCreate(false); }}
        />
      )}
      {detailId && (
        <BatchDetailModal
          batchId={detailId}
          onClose={() => setDetailId(null)}
          onChanged={() => invalidate()}
        />
      )}
    </>
  );
}

// ─── Create batch ───────────────────────────────────────────────────────────

function CreateBatchModal({ homeId, onClose, onCreated }: {
  homeId: string;
  onClose: () => void;
  onCreated: () => void;
}) {
  const [form, setForm] = useState<CreateBatchInput>({
    firmware_version: '',
    firmware_url: '',
    firmware_checksum: '',
    signature_ed25519: '',
    target_sku: 'SHE-R8',
    rollout_percent: 100,
    auto_approve: false,
  });
  const [error, setError] = useState('');

  const mutation = useMutation({
    mutationFn: () => otaApi.createBatch(homeId, form),
    onSuccess: onCreated,
    onError: (e) => setError(friendlyError(e, 'Failed to create batch')),
  });

  const set = <K extends keyof CreateBatchInput>(k: K, v: CreateBatchInput[K]) =>
    setForm(f => ({ ...f, [k]: v }));

  const handleSubmit = (e: React.FormEvent) => {
    e.preventDefault();
    const v = validateBatchInput(form);
    if (v) { setError(v); return; }
    mutation.mutate();
  };

  return (
    <Modal open onClose={onClose} title="New firmware batch" size="lg">
      {error && <div className="mb-4 p-3 rounded-lg bg-error/10 border border-error/30 text-sm text-error">{error}</div>}
      <form onSubmit={handleSubmit} className="space-y-4">
        <div className="grid grid-cols-2 gap-4">
          <div>
            <label htmlFor="ota-firmware-version" className="block text-sm font-medium text-text-secondary mb-1">Firmware version</label>
            <Input id="ota-firmware-version" value={form.firmware_version} onChange={e => set('firmware_version', e.target.value)} placeholder="1.4.2" required />
          </div>
          <div>
            <label htmlFor="ota-target-sku" className="block text-sm font-medium text-text-secondary mb-1">Target SKU</label>
            <Select id="ota-target-sku" value={form.target_sku} onChange={e => set('target_sku', e.target.value)}>
              {SKUS.map(s => <option key={s} value={s}>{s}</option>)}
            </Select>
          </div>
        </div>
        <div>
          <label htmlFor="ota-firmware-url" className="block text-sm font-medium text-text-secondary mb-1">Firmware URL (https)</label>
          <Input id="ota-firmware-url" type="url" value={form.firmware_url} onChange={e => set('firmware_url', e.target.value)} placeholder="https://ota.she.et/firmware/she-r8-1.4.2.bin" required />
        </div>
        <div className="grid grid-cols-2 gap-4">
          <div>
            <label htmlFor="ota-checksum" className="block text-sm font-medium text-text-secondary mb-1">sha256 checksum</label>
            <Input id="ota-checksum" value={form.firmware_checksum} onChange={e => set('firmware_checksum', e.target.value)} placeholder="64 hex chars" className="font-mono text-xs" required />
          </div>
          <div>
            <label htmlFor="ota-signature" className="block text-sm font-medium text-text-secondary mb-1">Ed25519 signature</label>
            <Input id="ota-signature" value={form.signature_ed25519} onChange={e => set('signature_ed25519', e.target.value)} placeholder="base64 signature" className="font-mono text-xs" required />
          </div>
        </div>
        <div className="grid grid-cols-2 gap-4">
          <div>
            <label htmlFor="ota-rollout-percent" className="block text-sm font-medium text-text-secondary mb-1">Rollout percent</label>
            <Input
              id="ota-rollout-percent"
              type="number" min={0} max={100}
              value={form.rollout_percent ?? 100}
              onChange={e => set('rollout_percent', Math.max(0, Math.min(100, Math.round(Number(e.target.value)) || 0)))}
            />
            <p className="text-xs text-text-secondary mt-1">Deterministic per-node selection — 100% hits every matching board.</p>
          </div>
          <div>
            <label htmlFor="ota-auto-approve" className="block text-sm font-medium text-text-secondary mb-1">Auto-approve nodes</label>
            <Select id="ota-auto-approve" value={form.auto_approve ? 'yes' : 'no'} onChange={e => set('auto_approve', e.target.value === 'yes')}>
              <option value="no">No — each node needs an approval</option>
              <option value="yes">Yes — skip the approval step</option>
            </Select>
          </div>
        </div>
        <p className="text-xs text-text-secondary">
          The batch is created in DRAFT — nothing is pushed until you press Start. The firmware image
          must already be signed; the board verifies the signature before writing.
        </p>
        <div className="flex gap-3 pt-2">
          <Button type="button" variant="secondary" className="flex-1" onClick={onClose}>Cancel</Button>
          <Button type="submit" className="flex-1" loading={mutation.isPending}>Create batch</Button>
        </div>
      </form>
    </Modal>
  );
}

// ─── Batch detail: per-node approvals ───────────────────────────────────────

function BatchDetailModal({ batchId, onClose, onChanged }: {
  batchId: string;
  onClose: () => void;
  onChanged: () => void;
}) {
  const queryClient = useQueryClient();
  const [actionError, setActionError] = useState('');

  const { data: batchData, isLoading: batchLoading } = useQuery({
    queryKey: ['ota-batch', batchId],
    queryFn: () => otaApi.getBatch(batchId),
  });
  const batch = batchData?.data;

  const { data: approvalsData, isLoading: approvalsLoading, isError: approvalsError, refetch: refetchApprovals } = useQuery({
    queryKey: ['ota-approvals', batchId],
    queryFn: () => otaApi.listApprovals(batchId),
    // Live-follow an active rollout; static otherwise.
    refetchInterval: batch?.status === 'ROLLING' ? 10_000 : false,
  });
  const approvals = approvalsData?.data || [];

  const decisionMutation = useMutation({
    mutationFn: ({ id, approve }: { id: string; approve: boolean }) =>
      approve ? otaApi.approve(id) : otaApi.decline(id),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['ota-approvals', batchId] });
      queryClient.invalidateQueries({ queryKey: ['ota-batch', batchId] });
      onChanged();
      setActionError('');
    },
    onError: (e) => setActionError(friendlyError(e, 'Failed to record decision')),
  });

  return (
    <Modal open onClose={onClose} title={batch ? `Rollout ${batch.firmware_version} → ${batch.target_sku}` : 'Rollout'} size="lg">
      {batchLoading ? (
        <div className="space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-8" />)}</div>
      ) : batch ? (
        <div className="space-y-4">
          <div className="grid grid-cols-4 gap-3 text-sm">
            <div>
              <p className="text-text-secondary text-xs uppercase tracking-wider mb-1">Status</p>
              <Badge variant={batchStatusVariant(batch.status)}>{batch.status}</Badge>
            </div>
            <div>
              <p className="text-text-secondary text-xs uppercase tracking-wider mb-1">Rollout</p>
              <p>{batch.rollout_percent}%</p>
            </div>
            <div>
              <p className="text-text-secondary text-xs uppercase tracking-wider mb-1">Auto-approve</p>
              <p>{batch.auto_approve ? 'Yes' : 'No'}</p>
            </div>
            <div>
              <p className="text-text-secondary text-xs uppercase tracking-wider mb-1">Created</p>
              <p>{new Date(batch.created_at).toLocaleString()}</p>
            </div>
          </div>

          {actionError && (
            <div className="p-3 rounded-lg bg-error/10 border border-error/30 text-sm text-error">{actionError}</div>
          )}

          <CardHeader className="p-0 border-b-0 pb-0">
            <h3 className="font-semibold text-sm">Per-node approvals ({approvals.length})</h3>
          </CardHeader>

          {approvalsLoading ? (
            <div className="space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-8" />)}</div>
          ) : approvalsError ? (
            <ErrorState message="Failed to load approvals" onRetry={() => refetchApprovals()} />
          ) : approvals.length === 0 ? (
            <p className="text-sm text-text-secondary py-6 text-center">
              No approval rows yet — they are created when the batch is started.
            </p>
          ) : (
            <div className="max-h-96 overflow-y-auto -mx-1 px-1">
              <table className="w-full">
                <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
                  <th className="text-left py-2 font-medium">Node</th>
                  <th className="text-left py-2 font-medium">Approval</th>
                  <th className="text-left py-2 font-medium">Deployment</th>
                  <th className="text-left py-2 font-medium w-32">Progress</th>
                  <th className="text-right py-2 font-medium">Decision</th>
                </tr></thead>
                <tbody>
                  {approvals.map(a => (
                    <tr key={a.id} className="border-b border-white/5 last:border-0">
                      <td className="py-2.5"><code className="text-xs text-primary">{a.node_id.slice(0, 8)}</code></td>
                      <td className="py-2.5"><Badge variant={approvalStatusVariant(a.status)}>{a.status}</Badge></td>
                      <td className="py-2.5 text-xs text-text-secondary">{a.deployment_status || '—'}</td>
                      <td className="py-2.5">
                        <div className="flex items-center gap-2">
                          <div className="flex-1 h-1.5 rounded-full bg-white/10 overflow-hidden">
                            <div
                              className={`h-full rounded-full ${a.status === 'FAILED' ? 'bg-error' : 'bg-success'}`}
                              style={{ width: `${Math.max(0, Math.min(100, a.progress))}%` }}
                            />
                          </div>
                          <span className="text-xs text-text-secondary w-8 text-right">{a.progress}%</span>
                        </div>
                        {a.last_error && <p className="text-xs text-error mt-1">{a.last_error}</p>}
                      </td>
                      <td className="py-2.5">
                        {a.status === 'PENDING' ? (
                          <div className="flex justify-end gap-1">
                            <button
                              className="p-1.5 rounded-lg hover:bg-white/10 disabled:opacity-50"
                              title="Approve update for this node"
                              disabled={decisionMutation.isPending}
                              onClick={() => {
                                // ADM-07 — approving pushes firmware to a physical
                                // board; one icon-click is too easy a trigger
                                if (!window.confirm(`Approve the OTA update for node ${a.node_id}?\n\nThe board downloads, verifies the signature and reboots into it.`)) return;
                                decisionMutation.mutate({ id: a.id, approve: true });
                              }}
                            ><Check className="w-4 h-4 text-success" /></button>
                            <button
                              className="p-1.5 rounded-lg hover:bg-white/10 disabled:opacity-50"
                              title="Decline update for this node"
                              disabled={decisionMutation.isPending}
                              onClick={() => {
                                if (!window.confirm('Decline this OTA update? The node stays on its current firmware.')) return;
                                decisionMutation.mutate({ id: a.id, approve: false });
                              }}
                            ><X className="w-4 h-4 text-error" /></button>
                          </div>
                        ) : (
                          <span className="text-xs text-text-secondary">—</span>
                        )}
                      </td>
                    </tr>
                  ))}
                </tbody>
              </table>
            </div>
          )}
          {batch.status === 'ROLLING' && (
            <p className="text-xs text-text-secondary">Live view — refreshing every 10 s while the rollout is active.</p>
          )}
        </div>
      ) : (
        <ErrorState message="Batch not found" onRetry={onClose} />
      )}
    </Modal>
  );
}
