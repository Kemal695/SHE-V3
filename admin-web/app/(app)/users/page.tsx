'use client';

// =============================================================================
// SHE V3 Admin — Users (local-first kit — FULL REPLACEMENT)
// =============================================================================
// The repo page was already solid (search, roles, MFA reset, disable, delete).
// This replacement keeps all of it and adds the one missing support tool:
//
//   IMPERSONATION (V3-ADMIN-PLATFORM §4.4)
//   POST   /api/admin/impersonate/{userId}  → 15-min JWT for the target user
//   DELETE /api/admin/impersonate           → audit-log the session end
//
// Design decision: the impersonation token is shown for copy-paste into API
// tooling (curl/Postman) — it does NOT swap the admin session in this console.
// Ending impersonation requires the ORIGINAL admin JWT, and every action under
// the token is audit-logged with both admin + target IDs, so keeping the admin
// session intact is both safer and reversible.
// =============================================================================

import { useDeferredValue, useState } from 'react';
import Link from 'next/link';
import { useQuery, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  Search, UserCircle, Shield, Ban, Trash2, CheckCircle, KeyRound, VenetianMask, Copy, Layers,
} from 'lucide-react';
import { friendlyError } from '@/lib/api/errors';
import { usersApi } from '@/lib/api';
import { impersonationApi } from '@/lib/api/admin-ops';
import { useImpersonation } from '@/lib/impersonation-context';
import type { User } from '@/lib/types';
import {
  Card, Badge, Button, Input, PageHeader, Skeleton, EmptyState, ErrorState, Modal, Select,
} from '@/lib/components/ui';

const PLATFORM_ROLES = ['USER', 'PLATFORM_ADMIN', 'SUPER_ADMIN'];
const TENANT_ROLES = ['', 'TENANT_ADMIN', 'TENANT_INSTALLER', 'TENANT_VIEWER'];

export default function UsersPage() {
  const [search, setSearch] = useState('');
  const [roleTarget, setRoleTarget] = useState<User | null>(null);
  const [platformRole, setPlatformRole] = useState('USER');
  const [tenantRole, setTenantRole] = useState('');
  const [actionError, setActionError] = useState('');
  const [impersonationTarget, setImpersonationTarget] = useState<User | null>(null);
  const queryClient = useQueryClient();

  // V3.4 review H13 — search on the SERVER. The page used to load the first
  // 100 users and filter them in the browser, so user #101+ was unreachable
  // and the search box silently missed them. usersApi.search already existed;
  // it just was never wired in here.
  const deferredSearch = useDeferredValue(search);
  const { data, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['users', deferredSearch],
    queryFn: () => deferredSearch
      ? usersApi.search(deferredSearch, 100)
      : usersApi.list(0, 100),
  });

  const invalidate = () => queryClient.invalidateQueries({ queryKey: ['users'] });

  const roleMutation = useMutation({
    mutationFn: ({ id, platform, tenant }: { id: string; platform: string; tenant: string }) =>
      usersApi.updateRole(id, platform, tenant || undefined),
    onSuccess: () => { invalidate(); setRoleTarget(null); setActionError(''); },
    onError: (e) => setActionError(friendlyError(e, 'Failed to change role')),
  });

  const mfaMutation = useMutation({
    mutationFn: (id: string) => usersApi.resetMfa(id),
    onSuccess: () => { invalidate(); setActionError(''); },
    onError: (e) => setActionError(friendlyError(e, 'Failed to reset MFA')),
  });

  const statusMutation = useMutation({
    mutationFn: ({ id, disable }: { id: string; disable: boolean }) =>
      disable ? usersApi.disable(id) : usersApi.enable(id),
    onSuccess: () => { invalidate(); setActionError(''); },
    onError: (e) => setActionError(friendlyError(e, 'Failed to update account status')),
  });

  const deleteMutation = useMutation({
    mutationFn: (id: string) => usersApi.delete(id),
    onSuccess: () => { invalidate(); setActionError(''); },
    onError: (e) => setActionError(friendlyError(e, 'Failed to delete user')),
  });

  const busy = roleMutation.isPending || mfaMutation.isPending || statusMutation.isPending || deleteMutation.isPending;

  const openRoleModal = (u: User) => {
    setActionError('');
    setPlatformRole(u.platform_role);
    setTenantRole(u.tenant_role || '');
    setRoleTarget(u);
  };

  const confirmResetMfa = (u: User) => {
    if (window.confirm(`Reset MFA for ${u.email}?\n\nThey will be forced to re-enroll on next login.`)) {
      setActionError('');
      mfaMutation.mutate(u.id);
    }
  };

  const toggleStatus = (u: User) => {
    const disabled = u.deleted_at !== null;
    if (window.confirm(disabled
      ? `Re-enable ${u.email}?`
      : `Disable ${u.email}?\n\nLogin will be blocked; their devices keep working.`)) {
      setActionError('');
      statusMutation.mutate({ id: u.id, disable: !disabled });
    }
  };

  const confirmDelete = (u: User) => {
    if (window.confirm(
      `Delete ${u.email}?\n\nPersonal data (name, phone, credentials, MFA) is permanently wiped. ` +
      `Audit history is kept with the actor link removed. This cannot be undone.`)) {
      setActionError('');
      deleteMutation.mutate(u.id);
    }
  };

  const users = data?.data || [];
  const loadedCount = users.length;
  const totalUsers = data?.meta?.total ?? loadedCount;
  const truncated = totalUsers > loadedCount;

  return (
    <>
      <PageHeader title="Users" description="Manage users — search, filter, change roles, disable" />
      <div className="relative mb-4">
        <Search className="absolute left-3 top-1/2 -translate-y-1/2 w-4 h-4 text-text-secondary" />
        <Input value={search} onChange={e => setSearch(e.target.value)} placeholder="Search by email or name..." className="pl-10" />
      </div>
      {actionError && (
        <div className="mb-4 p-3 rounded-lg bg-error/10 border border-error/30 text-sm text-error">
          {actionError}
        </div>
      )}
      {isLoading ? (
        <Card><div className="p-5 space-y-3">{[1,2,3,4].map(i => <Skeleton key={i} className="h-12" />)}</div></Card>
      ) : isError ? (
        <Card><ErrorState message={friendlyError(error, 'Failed to load users')} onRetry={() => refetch()} /></Card>
      ) : users.length === 0 ? (
        <Card><EmptyState icon={UserCircle} title="No users found" description={search ? "Try a different search" : "Users will appear here once they register"} /></Card>
      ) : (
        <Card className="overflow-hidden">
          <table className="w-full">
            <thead><tr className="border-b border-white/5 text-xs text-text-secondary uppercase tracking-wider">
              <th className="text-left p-4 font-medium">User</th>
              <th className="text-left p-4 font-medium">Platform Role</th>
              <th className="text-left p-4 font-medium">Tenant Role</th>
              <th className="text-left p-4 font-medium">Status</th>
              <th className="text-left p-4 font-medium">Last Login</th>
              <th className="text-right p-4 font-medium">Actions</th>
            </tr></thead>
            <tbody>
              {users.map((u: User) => {
                // deleted_at is omitted (not null) for active users — Jackson drops null fields.
                // Loose != catches both undefined and null.
                const disabled = u.deleted_at != null;
                return (
                <tr key={u.id} className="border-b border-white/5 last:border-0 hover:bg-white/5">
                  <td className="p-4">
                    <div className="flex items-center gap-3">
                      <div className="w-8 h-8 rounded-full bg-primary/20 flex items-center justify-center">
                        <UserCircle className="w-5 h-5 text-primary" />
                      </div>
                      <div>
                        <p className="text-sm font-medium">{u.full_name || 'Unknown'}</p>
                        <p className="text-xs text-text-secondary">{u.email}</p>
                      </div>
                    </div>
                  </td>
                  <td className="p-4"><Badge variant={u.platform_role === 'SUPER_ADMIN' ? 'error' : u.platform_role === 'PLATFORM_ADMIN' ? 'warning' : 'primary'}>{u.platform_role}</Badge></td>
                  <td className="p-4 text-sm text-text-secondary">{u.tenant_role || '—'}</td>
                  <td className="p-4"><Badge variant={disabled ? 'warning' : 'success'}>{disabled ? 'Disabled' : 'Active'}</Badge></td>
                  <td className="p-4 text-sm text-text-secondary">{u.last_login_at ? new Date(u.last_login_at).toLocaleDateString() : 'Never'}</td>
                  <td className="p-4"><div className="flex justify-end gap-1">
                    <Link
                      href={`/plans?tab=access&customer=${u.id}`}
                      className="p-1.5 rounded-lg hover:bg-white/10"
                      title="Plan, benefits and support exceptions for this customer"
                    >
                      <Layers className="w-4 h-4 text-primary" />
                    </Link>
                    <button className="p-1.5 rounded-lg hover:bg-white/10" title="Impersonate (support — 15 min, audit-logged)" disabled={busy} onClick={() => { setActionError(''); setImpersonationTarget(u); }}><VenetianMask className="w-4 h-4 text-primary" /></button>
                    <button className="p-1.5 rounded-lg hover:bg-white/10" title="Change Role" disabled={busy} onClick={() => openRoleModal(u)}><Shield className="w-4 h-4 text-text-secondary" /></button>
                    <button className="p-1.5 rounded-lg hover:bg-white/10" title="Reset MFA" disabled={busy} onClick={() => confirmResetMfa(u)}><KeyRound className="w-4 h-4 text-text-secondary" /></button>
                    <button className="p-1.5 rounded-lg hover:bg-white/10" title={disabled ? 'Enable account' : 'Disable account'} disabled={busy} onClick={() => toggleStatus(u)}>
                      {disabled ? <CheckCircle className="w-4 h-4 text-success" /> : <Ban className="w-4 h-4 text-warning" />}
                    </button>
                    <button className="p-1.5 rounded-lg hover:bg-white/10" title="Delete user (anonymize)" disabled={busy} onClick={() => confirmDelete(u)}><Trash2 className="w-4 h-4 text-error" /></button>
                  </div></td>
                </tr>
                );
              })}
            </tbody>
          </table>
          <div className="px-4 py-3 border-t border-white/5 text-xs text-text-secondary">
            Showing {loadedCount} of {totalUsers} users
            {truncated && (
              <span className="text-warning"> — more users exist than are loaded; search only covers the loaded set. Ask an engineer to add pagination.</span>
            )}
          </div>
        </Card>
      )}

      {roleTarget && (
        <Modal open onClose={() => setRoleTarget(null)} title={`Change role — ${roleTarget.email}`}>
          <div className="space-y-4">
            <div>
              <label htmlFor="user-platform-role" className="block text-sm font-medium text-text-secondary mb-1.5">Platform role</label>
              <Select id="user-platform-role" className="w-full" value={platformRole} onChange={e => setPlatformRole(e.target.value)}>
                {PLATFORM_ROLES.map(r => <option key={r} value={r}>{r}</option>)}
              </Select>
              <p className="text-xs text-text-secondary mt-1">SUPER_ADMIN manages tenants + platform. PLATFORM_ADMIN is read-only.</p>
            </div>
            <div>
              <label htmlFor="user-tenant-role" className="block text-sm font-medium text-text-secondary mb-1.5">Tenant role</label>
              <Select id="user-tenant-role" className="w-full" value={tenantRole} onChange={e => setTenantRole(e.target.value)}>
                {TENANT_ROLES.map(r => <option key={r || 'none'} value={r}>{r || '— none —'}</option>)}
              </Select>
              <p className="text-xs text-text-secondary mt-1">TENANT_ADMIN manages users + billing. INSTALLER provisions devices. VIEWER is read-only.</p>
            </div>
            {roleMutation.isError && (
              <p className="text-sm text-error">{friendlyError(roleMutation.error, 'Failed to change role')}</p>
            )}
            <div className="flex gap-3 pt-2">
              <Button type="button" variant="secondary" className="flex-1" onClick={() => setRoleTarget(null)}>Cancel</Button>
              <Button type="button" className="flex-1" loading={roleMutation.isPending} onClick={() => roleMutation.mutate({ id: roleTarget.id, platform: platformRole, tenant: tenantRole })}>Save role</Button>
            </div>
          </div>
        </Modal>
      )}

      {impersonationTarget && (
        <ImpersonationModal user={impersonationTarget} onClose={() => setImpersonationTarget(null)} />
      )}
    </>
  );
}

function ImpersonationModal({ user, onClose }: { user: User; onClose: () => void }) {
  // ADM-05 — the session lives in the app-wide context now, so the shell
  // banner keeps tracking it after this modal closes; Close prompts to end
  // an active session instead of silently abandoning it.
  const { session, ended, startSession, endSession } = useImpersonation();
  const [copied, setCopied] = useState(false);
  const [ending, setEnding] = useState(false);
  const [error, setError] = useState('');

  const start = useMutation({
    mutationFn: () => impersonationApi.start(user.id),
    onSuccess: (res) => startSession(res.data),
    onError: (e) => setError(friendlyError(e, 'Failed to start impersonation')),
  });

  // ADM-05 — prompt before abandoning a LIVE session; ending is the safe default
  const requestClose = () => {
    if (session && !ended) {
      const choice = window.confirm(
        'An impersonation session is still active.\n\nOK — end it now (audit-logged).\nCancel — keep it running (the shell banner will show it).'
      );
      if (choice) void endSession();
    }
    onClose();
  };

  const copyToken = async () => {
    if (!session) return;
    try {
      await navigator.clipboard.writeText(session.access_token);
      setCopied(true);
      setTimeout(() => setCopied(false), 1500);
    } catch {}
  };

  const handleEnd = async () => {
    setEnding(true);
    await endSession();
    setEnding(false);
  };

  return (
    <Modal open onClose={requestClose} title={session ? 'Impersonation active' : `Impersonate ${user.email}`} size="lg">
      {!session ? (
        <div className="space-y-4">
          <p className="text-sm text-text-secondary">
            Issues a 15-minute JWT for <span className="text-text-primary font-medium">{user.email}</span> so you can
            reproduce their API view (their <code className="text-xs">/auth/me</code>, their nodes) with curl or Postman.
          </p>
          <ul className="text-xs text-text-secondary space-y-1 list-disc list-inside">
            <li>Every action under the token is audit-logged with your ID and theirs.</li>
            <li>Chaining is refused — end this session before starting another.</li>
            <li>SUPER_ADMIN can impersonate across tenants; TENANT_ADMIN only within their own.</li>
          </ul>
          {error && <p className="text-sm text-error">{error}</p>}
          <div className="flex gap-3">
            <Button variant="secondary" className="flex-1" onClick={requestClose}>Cancel</Button>
            <Button className="flex-1" loading={start.isPending} onClick={() => start.mutate()}>
              <VenetianMask className="w-4 h-4" /> Start 15-min session
            </Button>
          </div>
        </div>
      ) : (
        <div className="space-y-4">
          <div className="flex items-center gap-2">
            <Badge variant="success">Active</Badge>
            <span className="text-sm">as {session.impersonated_email}</span>
            <span className="text-xs text-text-secondary">· expires {new Date(session.expires_at).toLocaleTimeString()}</span>
          </div>
          <p className="text-sm text-warning">
            Copy the token now. It is NOT stored by this console, and it must not replace your admin session
            (ending impersonation requires your own JWT).
          </p>
          <div className="flex gap-2">
            <Input value={session.access_token} readOnly className="font-mono text-xs" />
            <Button variant="secondary" size="sm" onClick={copyToken}>
              {copied ? 'Copied!' : <><Copy className="w-4 h-4" /> Copy</>}
            </Button>
          </div>
          {/* ADM-05 fix — the hint used to print a build-time env var that is
              NOT the path an operator's terminal can reach. The console
              proxies /proxy-api/* to the backend (next.config.ts rewrites),
              so THAT is a URL curl can actually use — from anywhere the
              console itself is reachable. */}
          <p className="text-xs text-text-secondary font-mono break-all">
            curl -H &quot;Authorization: Bearer &lt;token&gt;&quot; {typeof window !== 'undefined' ? `${window.location.origin}/proxy-api` : 'https://<console-host>/proxy-api'}/api/v3/auth/me
          </p>
          {ended ? (
            <p className="text-sm text-success">Session marked ended in the audit log. The token still self-expires at its TTL.</p>
          ) : (
            <div className="flex gap-3">
              <Button variant="secondary" className="flex-1" onClick={requestClose}>Close</Button>
              <Button variant="danger" className="flex-1" loading={ending} onClick={handleEnd}>End impersonation</Button>
            </div>
          )}
        </div>
      )}
    </Modal>
  );
}
