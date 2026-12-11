'use client';

// =============================================================================
// ADM-02 — role-aware navigation + identity in the shell + shell logout.
// =============================================================================
// Before: every admin saw every nav item regardless of platform_role, the
// shell showed no identity, and the ONLY logout lived buried in Settings.
// Now: the sidebar fetches the session once (useSession → /auth/me, deduped
// by React Query), filters the nav by role, and shows who is signed in with
// a Logout button right in the shell.
//
// Role rules mirror SecurityConfig exactly:
//   /api/admin/tenants/**        → SUPER_ADMIN only      → Tenants item
//   /api/admin/impersonate/**    → SUPER_ADMIN only      → (buttons in Users)
//   /api/admin/** (everything else) → PLATFORM_ADMIN | SUPER_ADMIN
//
// 2026-12-10 — the navigation is grouped, and everything a plan decides lives
// in ONE destination. Plans, entitlements and giveaways used to be three
// unrelated items scattered down the list; an operator changing a plan could
// not see the giveaways layered on top of it without hunting for another page.
// =============================================================================

import Link from 'next/link';
import { usePathname, useRouter } from 'next/navigation';
import { useState } from 'react';
import {
  LayoutDashboard, Building2, Users, ScrollText, CreditCard, Flag,
  Settings, Home, CircuitBoard, Package, Layers, LogOut,
} from 'lucide-react';
import { cn } from '@/lib/utils';
import { useSession } from '@/lib/hooks/use-session';
import { authApi } from '@/lib/api/auth';
import type { LucideIcon } from 'lucide-react';

type AdminRole = 'PLATFORM_ADMIN' | 'SUPER_ADMIN';

interface NavItem {
  href: string;
  label: string;
  icon: LucideIcon;
  /** Which platform roles see this item. Omitted = every admin role. */
  roles?: AdminRole[];
}

interface NavGroup {
  label: string;
  items: NavItem[];
}

const navGroups: NavGroup[] = [
  {
    label: 'Operations',
    items: [
      { href: '/dashboard', label: 'Dashboard', icon: LayoutDashboard },
      { href: '/devices', label: 'Devices', icon: CircuitBoard },
      { href: '/ota', label: 'OTA', icon: Package },
    ],
  },
  {
    label: 'Customers',
    items: [
      { href: '/users', label: 'Users', icon: Users },
      { href: '/billing', label: 'Billing', icon: CreditCard },
    ],
  },
  {
    // One destination for the plan, the giveaways and what a customer can do.
    // The page itself has a tab per layer (Plans · Giveaways · Customer access).
    label: 'Plans & benefits',
    items: [
      { href: '/plans', label: 'Plans & Benefits', icon: Layers },
    ],
  },
  {
    label: 'System',
    items: [
      // /api/admin/tenants/** is SUPER_ADMIN-only in SecurityConfig — hiding
      // the item for PLATFORM_ADMIN stops a dead-end 403 page.
      { href: '/tenants', label: 'Tenants', icon: Building2, roles: ['SUPER_ADMIN'] },
      { href: '/audit-log', label: 'Audit Log', icon: ScrollText },
      { href: '/feature-flags', label: 'Feature Flags', icon: Flag },
      { href: '/settings', label: 'Settings', icon: Settings },
    ],
  },
];

const ROLE_LABEL: Record<string, string> = {
  SUPER_ADMIN: 'Super Admin',
  PLATFORM_ADMIN: 'Platform Admin',
};

export function Sidebar() {
  const pathname = usePathname();
  const router = useRouter();
  const { user } = useSession();
  const [loggingOut, setLoggingOut] = useState(false);

  const role: AdminRole | null =
    user?.platform_role === 'SUPER_ADMIN' ? 'SUPER_ADMIN'
    : user?.platform_role === 'PLATFORM_ADMIN' ? 'PLATFORM_ADMIN'
    : null;

  const handleLogout = async () => {
    setLoggingOut(true);
    try {
      await authApi.logout(); // best-effort server-side jti blacklist + local clear
    } catch {
      // local tokens are cleared in logout()'s finally; proceed regardless
    } finally {
      setLoggingOut(false);
      router.push('/login');
    }
  };

  return (
    <aside className="w-64 bg-surface flex flex-col border-r border-white/5 flex-shrink-0">
      {/* Logo */}
      <div className="p-5 border-b border-white/5">
        <div className="flex items-center gap-3">
          <div className="w-10 h-10 rounded-xl bg-gradient-to-br from-primary to-secondary flex items-center justify-center shadow-lg shadow-primary/20">
            <Home className="w-5 h-5 text-white" />
          </div>
          <div>
            <p className="font-semibold text-sm">SHE Admin</p>
            <p className="text-xs text-text-secondary">Smart Home Ethiopia</p>
          </div>
        </div>
      </div>

      {/* Nav (ADM-02: filtered by platform_role) */}
      <nav className="flex-1 overflow-y-auto p-3" aria-label="Main navigation">
        {navGroups.map((group) => {
          const items = group.items.filter(
            (item) => !item.roles || (role !== null && item.roles.includes(role)),
          );
          if (items.length === 0) return null;
          return (
            <div key={group.label} className="mb-4 last:mb-0">
              <p className="px-3 pb-1 pt-2 text-[11px] font-semibold uppercase tracking-wider text-text-secondary">
                {group.label}
              </p>
              <div className="space-y-1">
                {items.map((item) => {
                  // Next 16: usePathname() is nullable
                  const current = pathname ?? '';
                  const isActive = current === item.href ||
                    (item.href !== '/dashboard' && current.startsWith(item.href));
                  const Icon = item.icon;
                  return (
                    <Link
                      key={item.href}
                      href={item.href}
                      aria-current={isActive ? 'page' : undefined}
                      className={cn(
                        'flex items-center gap-3 px-3 py-2.5 rounded-lg text-sm font-medium transition-all duration-150',
                        isActive
                          ? 'bg-primary/15 text-primary'
                          : 'text-text-secondary hover:bg-white/5 hover:text-text-primary'
                      )}
                    >
                      <Icon className="w-4 h-4 flex-shrink-0" />
                      {item.label}
                    </Link>
                  );
                })}
              </div>
            </div>
          );
        })}
      </nav>

      {/* Footer — identity + logout (ADM-02) */}
      <div className="p-4 border-t border-white/5 space-y-3">
        <div className="flex items-center gap-2 text-xs text-text-secondary">
          <div className="w-2 h-2 rounded-full bg-success animate-pulse" />
          <span>v3.0.0 — All systems operational</span>
        </div>

        {user && (
          <div className="flex items-center justify-between gap-2 rounded-lg bg-white/5 px-3 py-2">
            <div className="min-w-0">
              <p className="truncate text-xs font-medium text-text-primary" title={user.email}>
                {user.email}
              </p>
              <p className="text-[11px] text-text-secondary">
                {ROLE_LABEL[user.platform_role] ?? user.platform_role}
                {user.tenant_role ? ` · ${user.tenant_role}` : ''}
              </p>
            </div>
            <button
              type="button"
              onClick={handleLogout}
              disabled={loggingOut}
              title="Sign out"
              aria-label="Sign out"
              className="flex items-center justify-center w-8 h-8 rounded-lg text-text-secondary hover:bg-white/10 hover:text-error transition-colors disabled:opacity-50"
            >
              <LogOut className="w-4 h-4" />
            </button>
          </div>
        )}
      </div>
    </aside>
  );
}
