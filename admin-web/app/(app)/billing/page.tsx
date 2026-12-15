'use client';

// =============================================================================
// Billing page (local-first kit — REPLACES the repo page)
// =============================================================================
// The repo page rendered the overview KPIs and a read-only invoice table, but:
//   * `POST /api/admin/billing/invoices/{id}/mark-paid` existed in the API
//     client AND the backend with no button anywhere (SUPER_ADMIN only).
//   * `GET  /api/admin/billing/invoices/{id}` (chapa_ref, checkout_url) had
//     no caller either — no way to reconcile a Chapa payment.
//   * B2C admins got "0 ETB" KPIs: the overview endpoint answers
//     {message: "B2C user — no billing overview"} for them, which the page
//     treated as numbers.
//   * The PDF button temptation is resisted: the backend's /pdf route answers
//     501 NOT_IMPLEMENTED, and this console ships no dead buttons.
// Everything the repo page did correctly (KPIs, table, empty/error states)
// is kept unchanged.
// =============================================================================

import { useState } from 'react';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import { DollarSign, FileText, Calendar, Receipt, CheckCircle2 } from 'lucide-react';
import { billingApi } from '@/lib/api';
import { friendlyError } from '@/lib/api/errors';
import { accountApi } from '@/lib/api/account';
import { sanitizeExternalUrl } from '@/lib/safe-url';
import type { Payment } from '@/lib/types';
import { Card, CardHeader, CardBody, Badge, Button, Select, Modal, StatCard, PageHeader, Skeleton, EmptyState, ErrorState } from '@/lib/components/ui';

/** The detail endpoint's exact response shape (AdminBillingController:133). */
interface InvoiceDetail {
  id: string;
  amount_etb: string;
  plan: string;
  status: string;
  created_at: string;
  paid_at: string;
  chapa_ref: string;
  checkout_url: string;
}

const MANUAL_METHODS = ['manual-cash', 'manual-bank-transfer', 'manual-cheque'];

/** `paid_at`/`chapa_ref` arrive as "" (never null) from this controller. */
const fmt = (s?: string | null): string =>
  s && !Number.isNaN(Date.parse(s)) ? new Date(s).toLocaleString() : '—';

export default function BillingPage() {
  const queryClient = useQueryClient();
  const [detailId, setDetailId] = useState<string | null>(null);
  const [markPaidId, setMarkPaidId] = useState<string | null>(null);
  const [method, setMethod] = useState(MANUAL_METHODS[0]);
  const [actionError, setActionError] = useState('');

  const { data: overviewData, isLoading: overviewLoading, isError: overviewError, refetch } = useQuery({
    queryKey: ['billing-overview'],
    queryFn: () => billingApi.overview(),
  });
  const { data: invoicesData, isLoading: invoicesLoading } = useQuery({
    queryKey: ['invoices'],
    queryFn: () => billingApi.invoices(),
  });

  // Role gate for mark-paid. Shares the ['me'] cache with Settings.
  const { data: meData } = useQuery({
    queryKey: ['me'],
    queryFn: () => accountApi.me(),
  });
  const isSuperAdmin = meData?.data?.user?.platform_role === 'SUPER_ADMIN';

  const overview = overviewData?.data;
  const invoices: Payment[] = invoicesData?.data || [];

  // B2C/platform admins get {message: ...} — no mrr_etb. Show an honest '—'
  // instead of the repo page's misleading "0 ETB".
  const hasBilling = !!overview && 'mrr_etb' in overview;

  const kpis = [
    {
      label: 'Current MRR',
      value: hasBilling ? `${overview!.mrr_etb} ETB` : '—',
      sub: hasBilling ? undefined : 'B2C account — tenant billing only',
      icon: DollarSign, color: 'text-success',
    },
    {
      label: 'Outstanding',
      value: hasBilling ? `${overview!.outstanding_etb} ETB` : '—',
      sub: hasBilling && overview!.total_payments > 0 ? `${overview!.total_payments} payments recorded` : undefined,
      icon: FileText, color: 'text-error',
    },
    {
      label: 'Next Invoice',
      value: hasBilling && overview!.next_invoice_date
        ? new Date(overview!.next_invoice_date).toLocaleDateString()
        : '—',
      sub: hasBilling && overview!.active_subscription
        ? `Active plan: ${overview!.active_subscription.plan}`
        : undefined,
      icon: Calendar, color: 'text-primary',
    },
  ];

  const statusVariant = (status: string) => {
    if (status === 'PAID') return 'success' as const;
    if (status === 'PENDING') return 'warning' as const;
    if (status === 'FAILED') return 'error' as const;
    return 'neutral' as const;
  };

  const markPaidMutation = useMutation({
    mutationFn: (id: string) => billingApi.markPaid(id, method),
    onSuccess: () => {
      queryClient.invalidateQueries({ queryKey: ['invoices'] });
      queryClient.invalidateQueries({ queryKey: ['billing-overview'] });
      setMarkPaidId(null);
      setActionError('');
    },
    onError: (e) => {
      setActionError(friendlyError(e, 'Failed to mark invoice paid'));
    },
  });

  const markPaidTarget = invoices.find(i => i.id === markPaidId) || null;

  return (
    <>
      <PageHeader title="Billing" description="Invoices, payments, MRR summary" />
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4 mb-6">
        {overviewLoading ? (
          [1, 2, 3].map(i => <Skeleton key={i} className="h-28" />)
        ) : kpis.map(kpi => {
          const Icon = kpi.icon;
          return <StatCard key={kpi.label} label={kpi.label} value={kpi.value} sub={kpi.sub} icon={Icon} color={kpi.color} />;
        })}
      </div>

      {overviewError && <Card className="mb-6"><ErrorState message="Failed to load billing overview" onRetry={() => refetch()} /></Card>}
      {actionError && (
        <div className="mb-4 p-3 rounded-lg bg-error/10 border border-error/30 text-sm text-error">{actionError}</div>
      )}

      <Card>
        <CardHeader><h2 className="font-semibold">Invoices</h2></CardHeader>
        {invoicesLoading ? (
          <CardBody><div className="space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-12" />)}</div></CardBody>
        ) : invoices.length === 0 ? (
          <CardBody><EmptyState icon={FileText} title="No invoices yet" description="B2B invoices auto-generate on the 25th of each month" /></CardBody>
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
              {invoices.map((inv) => (
                <tr key={inv.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                  <td className="p-4 text-sm">{new Date(inv.created_at).toLocaleDateString()}</td>
                  <td className="p-4 text-sm font-medium">{inv.amount_etb} ETB</td>
                  <td className="p-4"><Badge variant="primary">{inv.plan}</Badge></td>
                  <td className="p-4"><Badge variant={statusVariant(inv.status)}>{inv.status}</Badge></td>
                  <td className="p-4 text-sm text-text-secondary">{inv.paid_at ? new Date(inv.paid_at).toLocaleDateString() : '—'}</td>
                  <td className="p-4">
                    <div className="flex justify-end gap-2">
                      <Button variant="secondary" size="sm" onClick={() => { setActionError(''); setDetailId(inv.id); }}>
                        <Receipt className="w-3.5 h-3.5" /> Details
                      </Button>
                      {isSuperAdmin && inv.status === 'PENDING' && (
                        <Button variant="primary" size="sm" onClick={() => { setActionError(''); setMethod(MANUAL_METHODS[0]); setMarkPaidId(inv.id); }}>
                          <CheckCircle2 className="w-3.5 h-3.5" /> Mark Paid
                        </Button>
                      )}
                    </div>
                  </td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
      </Card>

      {/* ---- Invoice detail (chapa_ref / checkout_url reconciliation) ---- */}
      {detailId && <InvoiceDetailModal id={detailId} onClose={() => setDetailId(null)} />}

      {/* ---- Manual mark-paid (SUPER_ADMIN; backend enforces the same rule) ---- */}
      {markPaidTarget && (
        <Modal open onClose={() => setMarkPaidId(null)} title={`Mark paid — ${markPaidTarget.plan} · ${markPaidTarget.amount_etb} ETB`}>
          <div className="space-y-4">
            <p className="text-sm text-text-secondary">
              Records a manual settlement. The invoice is stamped PAID now and its reference becomes
              {' '}<code className="text-primary">manual:&lt;method&gt;</code> so Chapa-reconciled rows stay distinguishable.
            </p>
            <div>
              <label htmlFor="markpaid-method" className="block text-sm font-medium text-text-secondary mb-1.5">Payment method</label>
              <Select id="markpaid-method" className="w-full" value={method} onChange={e => setMethod(e.target.value)}>
                {MANUAL_METHODS.map(m => <option key={m} value={m}>{m}</option>)}
              </Select>
            </div>
            {markPaidMutation.isError && (
              <p className="text-sm text-error">{friendlyError(markPaidMutation.error, 'Failed to mark invoice paid')}</p>
            )}
            <div className="flex gap-3 pt-2">
              <Button type="button" variant="secondary" className="flex-1" onClick={() => setMarkPaidId(null)}>Cancel</Button>
              <Button type="button" className="flex-1" loading={markPaidMutation.isPending} onClick={() => markPaidMutation.mutate(markPaidTarget.id)}>Confirm paid</Button>
            </div>
          </div>
        </Modal>
      )}
    </>
  );
}

function InvoiceDetailModal({ id, onClose }: { id: string; onClose: () => void }) {
  const { data, isLoading, isError, refetch } = useQuery({
    queryKey: ['invoice', id],
    queryFn: () => billingApi.getInvoice(id),
  });
  const inv = data?.data as InvoiceDetail | undefined;

  // ADM-13 — checkout_url is API data; only a sanitized absolute http(s) URL
  // may become an href (same allow-list idea as the ADM-04 redirect fix).
  // Anything else renders as inert text so reconciliation info stays visible.
  const checkoutUrl = inv ? sanitizeExternalUrl(inv.checkout_url) : null;

  const rows: [string, React.ReactNode][] = inv ? [
    ['Amount', `${inv.amount_etb} ETB`],
    ['Plan', <Badge key="plan" variant="primary">{inv.plan}</Badge>],
    ['Status', <Badge key="status" variant={inv.status === 'PAID' ? 'success' : inv.status === 'PENDING' ? 'warning' : 'error'}>{inv.status}</Badge>],
    ['Created', fmt(inv.created_at)],
    ['Paid at', fmt(inv.paid_at)],
    ['Chapa reference', inv.chapa_ref ? <code className="text-xs text-primary">{inv.chapa_ref}</code> : '—'],
    ['Checkout URL', inv.checkout_url
      ? (checkoutUrl
          ? <a href={checkoutUrl} target="_blank" rel="noopener noreferrer" className="text-primary underline break-all text-xs">{checkoutUrl}</a>
          : <span title="Not a valid http(s) link — shown as text" className="break-all text-xs">{inv.checkout_url}</span>)
      : '—'],
  ] : [];

  return (
    <Modal open onClose={onClose} title="Invoice details" size="lg">
      {isLoading ? (
        <div className="space-y-3">{[1, 2, 3].map(i => <Skeleton key={i} className="h-8" />)}</div>
      ) : isError || !inv ? (
        <ErrorState message="Failed to load invoice" onRetry={() => refetch()} />
      ) : (
        <div className="space-y-1">
          {rows.map(([label, value]) => (
            <div key={label} className="flex items-start justify-between gap-4 py-2.5 border-b border-white/5 last:border-0">
              <span className="text-sm text-text-secondary">{label}</span>
              <span className="text-sm text-right">{value}</span>
            </div>
          ))}
          <p className="text-xs text-text-secondary pt-3">
            PDF export is not offered because the backend&apos;s <code>/invoices/&#123;id&#125;/pdf</code> route
            answers 501 (Apache PDFBox is Phase 3 work).
          </p>
        </div>
      )}
    </Modal>
  );
}
