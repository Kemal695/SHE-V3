'use client';

// =============================================================================
// SHE V3 Admin — Devices (local-first kit)
// =============================================================================
// The repo ships devicesApi (lib/api/index.ts:24-37) but NO devices page —
// boards were invisible to operators. This page is the offline-ops view:
//
//   * which boards exist, which are online RIGHT NOW
//   * which boards run DEVICE-LOCAL automations (schedules/scenes/rules)
//   * when each store last converged to the cloud mirror
//
// During an ISP outage every board shows Offline — that is expected, not an
// incident: the same boards keep executing their local stores (the whole point
// of the local-first kit). The Local Store column tells you what keeps running
// and when the cloud last heard about it.
// =============================================================================

import Link from 'next/link';
import { useQuery, useQueries } from '@tanstack/react-query';
import {
  Smartphone,
  Wifi,
  WifiOff,
  CalendarClock,
  Layers,
  Zap,
  ChevronRight,
  CircuitBoard,
} from 'lucide-react';
import { devicesApi } from '@/lib/api';
import { friendlyError } from '@/lib/api/errors';
import { localStoreApi, type LocalStoreEntry, type LocalStoreKind } from '@/lib/api/local-store';
import {
  formatRelative,
  freshnessTone,
  countInPayload,
} from '@/lib/local-store-format';
import {
  Card,
  CardHeader,
  CardBody,
  Badge,
  StatCard,
  TableSkeleton,
  EmptyState,
  ErrorState,
  PageHeader,
} from '@/lib/components/ui';
import type { Device } from '@/lib/types';

const STORE_KINDS: Array<{ kind: LocalStoreKind; label: string; Icon: typeof CalendarClock }> = [
  { kind: 'schedules', label: 'schedules', Icon: CalendarClock },
  { kind: 'scenes', label: 'scenes', Icon: Layers },
  { kind: 'rules', label: 'rules', Icon: Zap },
];

export default function DevicesPage() {
  const {
    data: devicesData,
    isLoading,
    isError,
    error,
    refetch,
  } = useQuery({
    queryKey: ['devices'],
    queryFn: () => devicesApi.list(),
  });

  const devices = devicesData?.data ?? [];

  // One mirror query per board. These are the /api/v3/nodes/{id}/local-store
  // endpoints the backend kit adds — RLS scopes them to this admin's tenant,
  // same as the devices list itself. With a handful of boards per tenant this
  // is a non-issue; if a tenant ever fields hundreds, collapse to a single
  // aggregate endpoint instead (noted in ADMIN-WEB-PATCHES.md).
  const storeQueries = useQueries({
    queries: devices.map((d) => ({
      queryKey: ['local-store', d.id],
      queryFn: () => localStoreApi.list(d.id),
      refetchInterval: 30_000,
    })),
  });

  const storeByDevice = new Map<string, LocalStoreEntry[] | null>();
  devices.forEach((d, i) => {
    storeByDevice.set(d.id, storeQueries[i].data?.data ?? null);
  });

  // KPIs
  const online = devices.filter((d) => d.is_online).length;
  const withLocalAutomations = devices.filter((d) => {
    const stores = storeByDevice.get(d.id);
    return !!stores?.some((e) => countInPayload(e.kind, e.payload) > 0);
  }).length;

  return (
    <>
      <PageHeader
        title="Devices"
        description="Boards in your tenant — online state and device-local automation coverage"
      />

      {/* KPI Cards */}
      <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-4 gap-4 mb-6">
        <StatCard label="Total Boards" value={isLoading ? '…' : devices.length} icon={CircuitBoard} color="text-primary" />
        <StatCard label="Online" value={isLoading ? '…' : online} icon={Wifi} color="text-success" />
        <StatCard
          label="Offline"
          value={isLoading ? '…' : devices.length - online}
          icon={WifiOff}
          color="text-warning"
          sub={devices.length - online > 0 ? 'Offline boards still run local automations' : undefined}
        />
        <StatCard
          label="With Local Automations"
          value={isLoading ? '…' : withLocalAutomations}
          icon={Zap}
          color="text-primary"
          sub="Schedules, scenes or rules on the board"
        />
      </div>

      <Card>
        <CardHeader>
          <div className="flex items-center justify-between">
            <h2 className="font-semibold">Boards</h2>
            <span className="text-xs text-text-secondary">
              Local Store = what the board runs by itself (cloud mirror, last reported)
            </span>
          </div>
        </CardHeader>
        <CardBody className="p-0">
          {isLoading ? (
            <TableSkeleton rows={5} cols={5} />
          ) : isError ? (
            <ErrorState message={friendlyError(error, 'Failed to load devices')} onRetry={() => refetch()} />
          ) : devices.length === 0 ? (
            <EmptyState
              icon={Smartphone}
              title="No boards provisioned"
              description="Devices appear here after they claim into a home (POST /api/v3/nodes/claim)"
            />
          ) : (
            <div className="overflow-x-auto">
              <table className="w-full text-sm">
                <thead>
                  <tr className="text-left text-text-secondary border-b border-white/5">
                    <th className="px-5 py-3 font-medium">Board</th>
                    <th className="px-5 py-3 font-medium">SKU</th>
                    <th className="px-5 py-3 font-medium">Status</th>
                    <th className="px-5 py-3 font-medium">Firmware</th>
                    <th className="px-5 py-3 font-medium">Last Seen</th>
                    <th className="px-5 py-3 font-medium">Local Store</th>
                    <th className="px-5 py-3" />
                  </tr>
                </thead>
                <tbody>
                  {devices.map((d) => (
                    <DeviceRow key={d.id} device={d} stores={storeByDevice.get(d.id) ?? null} />
                  ))}
                </tbody>
              </table>
            </div>
          )}
        </CardBody>
      </Card>
    </>
  );
}

function DeviceRow({ device, stores }: { device: Device; stores: LocalStoreEntry[] | null }) {
  return (
    <tr className="border-b border-white/5 last:border-0 hover:bg-white/5 transition-colors">
      <td className="px-5 py-3">
        <Link href={`/devices/${device.id}`} className="block">
          <span className="font-medium">{device.name || device.node_id}</span>
          <span className="block text-xs text-text-secondary font-mono">{device.node_id}</span>
        </Link>
      </td>
      <td className="px-5 py-3">
        <Badge variant="neutral">{device.sku}</Badge>
      </td>
      <td className="px-5 py-3">
        {device.is_online ? (
          <Badge variant="success">Online</Badge>
        ) : (
          <Badge variant="warning">Offline</Badge>
        )}
      </td>
      <td className="px-5 py-3 text-text-secondary">{device.firmware_version || '—'}</td>
      <td className="px-5 py-3 text-text-secondary whitespace-nowrap">{formatRelative(device.last_seen_at)}</td>
      <td className="px-5 py-3">
        <StoreChips stores={stores} />
      </td>
      <td className="px-5 py-3 text-right">
        <Link href={`/devices/${device.id}`} className="inline-flex items-center text-text-secondary hover:text-primary transition-colors">
          <ChevronRight className="w-4 h-4" />
        </Link>
      </td>
    </tr>
  );
}

/** Three chips — S / C / R counts with a freshness dot. `stores === null`
 *  means the mirror endpoints are not deployed yet (backend kit missing) or
 *  the board never reported: degrade to a quiet dash, never an error. */
function StoreChips({ stores }: { stores: LocalStoreEntry[] | null }) {
  if (!stores || stores.length === 0) {
    return <span className="text-text-secondary">—</span>;
  }
  return (
    <div className="flex items-center gap-3 flex-wrap">
      {STORE_KINDS.map(({ kind, label, Icon }) => {
        const entry = stores.find((e) => e.kind === kind);
        if (!entry) {
          return (
            <span key={kind} className="inline-flex items-center gap-1 text-xs text-text-secondary/60">
              <Icon className="w-3.5 h-3.5" /> 0 {label}
            </span>
          );
        }
        const count = countInPayload(kind, entry.payload);
        const tone = freshnessTone(entry.reported_at);
        return (
          <span
            key={kind}
            title={`${label}: reported ${formatRelative(entry.reported_at)}`}
            className="inline-flex items-center gap-1.5 text-xs text-text-primary"
          >
            <span className={`w-1.5 h-1.5 rounded-full ${tone === 'success' ? 'bg-success' : tone === 'warning' ? 'bg-warning' : 'bg-white/20'}`} />
            <Icon className="w-3.5 h-3.5 text-text-secondary" />
            {count} {label}
          </span>
        );
      })}
    </div>
  );
}
