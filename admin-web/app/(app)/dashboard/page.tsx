'use client';

// =============================================================================
// SHE V3 Admin — Dashboard (local-first kit — FULL REPLACEMENT)
// =============================================================================
// Fixes review finding M5: the page showed a HARDCODED "EMQX Cluster: 3 nodes"
// KPI and two placeholder KPIs ('—'). Every card is now real:
//
//   Backend Health → /actuator/health (status + measured round-trip latency)
//   Devices        → GET /api/admin/devices (online / total / offline)
//   MRR            → GET /api/admin/billing/overview (B2C admins: no billing)
//
// The EMQX card is gone on purpose: nothing in the backend exposes broker
// health, so any value would be fabricated. When an honest signal exists
// (e.g. an /actuator/health component or an EMQX status API proxy), add a
// card here — not before.
//
// Offline boards are a WARNING, not an error: they keep running their
// device-local schedules/scenes/rules through ISP outages (the platform's
// design center). See the Devices page for per-board local-store coverage.
// =============================================================================

import { useQuery } from '@tanstack/react-query';
import {
  Server, Wifi, WifiOff, DollarSign, AlertTriangle, Activity, Timer,
} from 'lucide-react';
import { auditApi, billingApi, devicesApi } from '@/lib/api';
import { api } from '@/lib/api/client';
import { formatRelative } from '@/lib/local-store-format';
import {
  Card, CardHeader, CardBody, StatCard, Skeleton, EmptyState, Badge, PageHeader,
} from '@/lib/components/ui';
import type { Device } from '@/lib/types';

// ADM-15 — health rides the SAME authenticated channel as every other call:
// the typed API client (Bearer token + single-refresh-on-401 + the
// same-origin /proxy-api rewrite), not a bare anonymous fetch of the backend's
// public actuator endpoint. The backend keeps /actuator/health permitAll for
// infra probes (k8s/nginx); the console simply no longer *depends* on the
// anonymous path.

interface HealthPayload {
  status?: string;
  components?: Record<string, { status?: string }>;
}

export default function DashboardPage() {
  // Health check with a measured round-trip — the honest replacement for the
  // hardcoded EMQX KPI: "is the control plane answering, and how fast".
  const { data: health, isLoading: healthLoading } = useQuery({
    queryKey: ['health'],
    queryFn: async (): Promise<{ payload: HealthPayload; latencyMs: number }> => {
      const t0 = Date.now();
      // /actuator/health answers bare JSON (no API envelope) — hence the
      // direct type parameter instead of ApiSuccess<...>.
      const payload = await api.get<HealthPayload>('/actuator/health');
      return { payload, latencyMs: Date.now() - t0 };
    },
    refetchInterval: 30_000,
    retry: false,
  });

  const { data: devicesData, isLoading: devicesLoading } = useQuery({
    queryKey: ['devices'],
    queryFn: () => devicesApi.list(),
  });
  const devices: Device[] = devicesData?.data ?? [];
  const online = devices.filter((d) => d.is_online).length;
  const offline = devices.length - online;

  // Real MRR where the caller has a tenant billing profile. B2C/platform
  // admins get "no billing overview" (AdminBillingController returns a
  // message object) — rendered as '—', never as 0.
  const { data: billingData } = useQuery({
    queryKey: ['billing-overview'],
    queryFn: () => billingApi.overview(),
    retry: false,
  });
  const overview = billingData?.data;
  const mrr = overview && 'mrr_etb' in overview ? `${overview.mrr_etb} ETB` : '—';

  const healthStatus = healthLoading ? '…' : (health?.payload.status ?? 'DOWN');
  const healthUp = healthStatus === 'UP';

  // Degrading health components (db, diskSpace, …) — shown when present.
  const degraded = health?.payload.components
    ? Object.entries(health.payload.components).filter(([, c]) => c.status && c.status !== 'UP')
    : [];

  const kpis = [
    {
      label: 'Backend Health',
      value: healthStatus,
      sub: health && !healthLoading ? `${health.latencyMs} ms round-trip` : undefined,
      icon: Server,
      color: healthUp ? 'text-success' : 'text-error',
    },
    {
      label: 'Devices Online',
      value: devicesLoading ? '…' : `${online} / ${devices.length}`,
      icon: Wifi,
      color: 'text-success',
    },
    {
      label: 'Devices Offline',
      value: devicesLoading ? '…' : offline,
      sub: offline > 0 ? 'Offline boards still run local automations' : undefined,
      icon: WifiOff,
      color: offline > 0 ? 'text-warning' : 'text-success',
    },
    {
      label: 'Monthly MRR',
      value: mrr,
      icon: DollarSign,
      color: 'text-warning',
    },
  ];

  const { data: auditData, isLoading: auditLoading } = useQuery({
    queryKey: ['audit-log-recent'],
    queryFn: () => auditApi.list({ size: 10 }),
  });
  const auditEntries = auditData?.data || [];

  return (
    <>
      <PageHeader title="Dashboard" description="Platform overview — health, devices, billing" />

      {/* KPI Cards */}
      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
        {kpis.map((kpi) => {
          const Icon = kpi.icon;
          return (
            <StatCard
              key={kpi.label}
              label={kpi.label}
              value={kpi.value}
              sub={kpi.sub}
              icon={Icon}
              color={kpi.color}
            />
          );
        })}
      </div>

      {/* Health detail — replaces the fabricated EMQX card with what the
          actuator actually reports. */}
      {!healthLoading && health && degraded.length > 0 && (
        <Card className="mb-6">
          <CardHeader>
            <div className="flex items-center gap-2">
              <AlertTriangle className="w-4 h-4 text-warning" />
              <h2 className="font-semibold">Health components degraded</h2>
            </div>
          </CardHeader>
          <CardBody>
            <div className="flex flex-wrap gap-2">
              {degraded.map(([name, c]) => (
                <span key={name} className="inline-flex items-center gap-2 text-sm">
                  <Badge variant={c.status === 'DOWN' ? 'error' : 'warning'}>{name}</Badge>
                  <span className="text-text-secondary">{c.status}</span>
                </span>
              ))}
            </div>
          </CardBody>
        </Card>
      )}

      {/* Recent Activity */}
      <Card>
        <CardHeader>
          <div className="flex items-center gap-2">
            <Activity className="w-4 h-4 text-primary" />
            <h2 className="font-semibold">Recent Activity</h2>
          </div>
        </CardHeader>
        <CardBody>
          {auditLoading ? (
            <div className="space-y-3">
              {[1, 2, 3].map(i => <Skeleton key={i} className="h-12" />)}
            </div>
          ) : auditEntries.length > 0 ? (
            <div className="space-y-1">
              {auditEntries.map((entry) => (
                <div key={entry.id} className="flex items-center justify-between py-3 border-b border-white/5 last:border-0">
                  <div className="flex items-center gap-3">
                    <Activity className="w-4 h-4 text-text-secondary" />
                    <div>
                      <code className="text-sm text-primary">{entry.action}</code>
                      <p className="text-xs text-text-secondary">{entry.actor_type}</p>
                    </div>
                  </div>
                  <span className="text-xs text-text-secondary">{formatRelative(entry.created_at)}</span>
                </div>
              ))}
            </div>
          ) : (
            <EmptyState icon={Timer} title="No recent activity" description="Audit log events will appear here as they occur" />
          )}
        </CardBody>
      </Card>
    </>
  );
}
