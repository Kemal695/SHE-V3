'use client';

// =============================================================================
// Audit Log page (local-first kit — REPLACES the repo page)
// =============================================================================
// Identical to the repo page except the export. The repo did:
//     window.open(`${API_BASE}/api/admin/audit-log/export`, '_blank')
// A navigation request cannot carry the `Authorization: Bearer` header this
// backend requires (it is stateless — no cookies), so the "Export CSV" button
// opened a 401 JSON error page. The export now fetches the file with the
// client's bearer token (one refresh-retry via the shared mutex) and saves it
// as a download. Filtering, search, hash-chain note and states are unchanged.
// =============================================================================

import { useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { Download, Search, ScrollText } from 'lucide-react';
import { auditApi } from '@/lib/api';
import { friendlyError } from '@/lib/api/errors';
import { downloadWithAuth } from '@/lib/api/download';
import type { AuditLogEntry } from '@/lib/types';
import { Card, Badge, Button, Input, PageHeader, Skeleton, EmptyState, ErrorState } from '@/lib/components/ui';

export default function AuditLogPage() {
  const [search, setSearch] = useState('');
  const [actionFilter, setActionFilter] = useState('');
  const [exporting, setExporting] = useState(false);
  const [exportError, setExportError] = useState('');
  // V3.4 review M13 — page through the audit log instead of freezing at the
  // newest 50 rows; the API already supports page/actor_type.
  const [page, setPage] = useState(0);
  const { data, isLoading, isError, refetch } = useQuery({
    queryKey: ['audit-log', actionFilter, page],
    queryFn: () => auditApi.list({ page, size: 50, action: actionFilter || undefined }),
  });
  const total = data?.meta?.total ?? 0;
  const entries = (data?.data || []).filter((e: AuditLogEntry) =>
    !search || e.action.includes(search) || (e.actor_type || '').includes(search)
  );

  const handleExport = async () => {
    setExporting(true);
    setExportError('');
    try {
      await downloadWithAuth(
        '/api/admin/audit-log/export',
        `audit-log-${new Date().toISOString().slice(0, 10)}.csv`
      );
    } catch (e) {
      setExportError(friendlyError(e, 'Export failed'));
    } finally {
      setExporting(false);
    }
  };

  return (
    <>
      <PageHeader title="Audit Log" description="Tamper-evident, hash-chained — 2 year retention" actions={
        <Button variant="secondary" onClick={handleExport} loading={exporting}><Download className="w-4 h-4" /> Export CSV</Button>
      } />
      {exportError && (
        <div className="mb-4 p-3 rounded-lg bg-error/10 border border-error/30 text-sm text-error">{exportError}</div>
      )}
      <div className="flex gap-3 mb-4">
        <div className="relative flex-1">
          <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-text-secondary" />
          <Input value={search} onChange={e => setSearch(e.target.value)} placeholder="Search events, actors..." className="pl-10" />
        </div>
        <select aria-label="Filter by action" value={actionFilter} onChange={e => setActionFilter(e.target.value)} className="bg-surface border border-white/10 rounded-lg px-4 py-2.5 text-sm focus:outline-none focus:border-primary">
          <option value="">All Actions</option>
          <option value="admin.tenant.created">Tenant Created</option>
          <option value="admin.tenant.suspended">Tenant Suspended</option>
          <option value="admin.user.disabled">User Disabled</option>
          <option value="admin.impersonate.started">Impersonation Started</option>
          <option value="payment.completed">Payment Completed</option>
        </select>
      </div>
      {isLoading ? (
        <Card><div className="p-5 space-y-3">{[1, 2, 3, 4, 5].map(i => <Skeleton key={i} className="h-12" />)}</div></Card>
      ) : isError ? (
        <Card><ErrorState message="Failed to load audit log" onRetry={() => refetch()} /></Card>
      ) : entries.length === 0 ? (
        <Card><EmptyState icon={ScrollText} title="No audit events" description="Events will appear here as admin actions occur" /></Card>
      ) : (
        <Card className="overflow-hidden">
          <table className="w-full">
            <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
              <th className="text-left p-4 font-medium">Timestamp</th>
              <th className="text-left p-4 font-medium">Event</th>
              <th className="text-left p-4 font-medium">Actor Type</th>
              <th className="text-left p-4 font-medium">IP Address</th>
            </tr></thead>
            <tbody>
              {entries.map((e: AuditLogEntry) => (
                <tr key={e.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                  <td className="p-4 text-sm text-text-secondary whitespace-nowrap">{new Date(e.created_at).toLocaleString()}</td>
                  <td className="p-4"><code className="text-xs text-primary bg-primary/10 px-2 py-1 rounded">{e.action}</code></td>
                  {/* actor_type is constrained to USER|TENANT_ADMIN|PLATFORM_ADMIN|SYSTEM|DEVICE
                      (V18 CHECK), so the old 'SUPER_ADMIN' comparison could never match. */}
                  <td className="p-4"><Badge variant={e.actor_type === 'PLATFORM_ADMIN' ? 'error' : e.actor_type === 'SYSTEM' ? 'neutral' : 'primary'}>{e.actor_type}</Badge></td>
                  <td className="p-4 text-sm text-text-secondary font-mono">{e.ip_address || '—'}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </Card>
      )}
      <div className="flex items-center gap-3 mt-3">
        <p className="text-xs text-text-secondary">
          Showing {entries.length} of {total} total · Retention: 2 years · Hash-chained (P1-19)
        </p>
        {/* V3.4 review M13 — page through history instead of stopping at 50 rows */}
        <button type="button" className="text-xs text-primary hover:underline disabled:opacity-40"
                onClick={() => setPage(p => Math.max(0, p - 1))} disabled={page === 0}>
          Previous
        </button>
        <span className="text-xs text-text-secondary">Page {page + 1}</span>
        <button type="button" className="text-xs text-primary hover:underline disabled:opacity-40"
                onClick={() => setPage(p => p + 1)} disabled={entries.length < 50}>
          Next
        </button>
      </div>
    </>
  );
}
