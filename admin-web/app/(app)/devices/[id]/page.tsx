'use client';

// =============================================================================
// SHE V3 Admin — Device detail (local-first kit — FULL REPLACEMENT)
// =============================================================================
// The operator's console for ONE board. Fixes review finding M5 ("no
// device-control surface") on top of the local-store views:
//
//   Control      GET /nodes/{id}/devices + params; PUT params — the actual
//                relay/param surface the app uses, with the device-reported
//                values (V38) as source of truth
//   Schedules    device-local store mirror (kit firmware + backend B3)
//   Scenes       device-local store mirror
//   Rules        device-local store mirror
//   Telemetry    GET /nodes/{id}/telemetry — recent readings, no chart lib
//   Local Status GET /nodes/{id}/local-status (kit B7) — P2-6: clock
//                health, cert age, backup (mirror) age, NVS/storage — every
//                number a real measurement joined from three sources
//   Maintenance  POST /nodes/{id}/commands (ping/sync_time/reboot/factory_reset)
//                + POST /nodes/{id}/ota (single-node batch trigger)
//   Security     quarantine/unquarantine, cert view + revoke, delete
//                (AdminDeviceController — all existed with no UI)
//   Raw JSON     exact device_local_store payloads
//
// Mutations that move relays are the same ones the mobile app makes — nothing
// here bypasses the platform's own write path.
// =============================================================================

import { useState } from 'react';
import Link from 'next/link';
import { useParams, useRouter } from 'next/navigation';
import { useQuery, useQueries, useMutation, useQueryClient } from '@tanstack/react-query';
import {
  ArrowLeft, CalendarClock, Layers, Zap, FileJson, RefreshCw, Clock,
  Wrench, ShieldAlert, Power, RotateCcw, Factory, Send, SlidersHorizontal, Cpu,
  Ban, CheckCircle, Trash2, Copy, Activity, HeartPulse, HardDrive, ShieldCheck,
} from 'lucide-react';
import { devicesApi } from '@/lib/api';
import { ApiError } from '@/lib/api/client';
import { friendlyError } from '@/lib/api/errors';
import {
  localStoreApi, isSchedulesPayload, isScenesPayload, isRulesPayload,
  type LocalScene, type LocalRule, type LocalScheduleEntry,
  type LocalStoreEntry, type LocalStoreKind,
} from '@/lib/api/local-store';
import { nodeApi, isWritable, boolValue, numericValue, paramValue, type NodeDevice, type NodeParam, type NodeCommand } from '@/lib/api/nodes';
import {
  localStatusApi, formatDurationSec, certTone,
  type LocalStatus, type LocalStatusReport,
} from '@/lib/api/local-status';
import {
  formatRelative, freshnessTone, freshnessClass, daysMaskLabel, formatTime,
  describeTrigger, describeAction, countInPayload, sceneNameMap,
} from '@/lib/local-store-format';
import {
  Card, CardBody, Badge, Button, Input, Skeleton, EmptyState, ErrorState, PageHeader, Modal, Toggle,
} from '@/lib/components/ui';

const TABS = [
  { id: 'control', label: 'Control', icon: SlidersHorizontal },
  { id: 'schedules', label: 'Schedules', icon: CalendarClock },
  { id: 'scenes', label: 'Scenes', icon: Layers },
  { id: 'rules', label: 'Rules', icon: Zap },
  { id: 'telemetry', label: 'Telemetry', icon: Activity },
  { id: 'status', label: 'Local Status', icon: HeartPulse },
  { id: 'maintenance', label: 'Maintenance', icon: Wrench },
  { id: 'security', label: 'Security', icon: ShieldAlert },
  { id: 'raw', label: 'Raw JSON', icon: FileJson },
] as const;

type TabId = (typeof TABS)[number]['id'];

export default function DeviceDetailPage() {
  const params = useParams<{ id: string }>();
  // Next 16: useParams() is nullable
  const id = params?.id ?? '';
  const [activeTab, setActiveTab] = useState<TabId>('control');

  const {
    data: deviceData,
    isLoading: deviceLoading,
    isError: deviceError,
    error: deviceErrorObj,
    refetch: refetchDevice,
  } = useQuery({
    queryKey: ['device', id],
    queryFn: () => devicesApi.get(id),
    enabled: id !== '',
  });

  const {
    data: storeData,
    isLoading: storeLoading,
    refetch: refetchStore,
  } = useQuery({
    queryKey: ['local-store', id],
    queryFn: () => localStoreApi.list(id),
    enabled: id !== '',
    refetchInterval: 30_000,
  });

  const device = deviceData?.data;
  const stores = storeData?.data ?? [];

  if (deviceLoading) {
    return (
      <div className="space-y-4">
        <Skeleton className="h-10 w-64" />
        {[1, 2, 3].map((i) => <Skeleton key={i} className="h-24" />)}
      </div>
    );
  }

  if (deviceError || !device) {
    return (
      <>
        <BackLink />
        <ErrorState message={deviceErrorObj?.message || 'Device not found'} onRetry={() => refetchDevice()} />
      </>
    );
  }

  return (
    <>
      <BackLink />
      <PageHeader
        title={device.name || device.node_id}
        description={`${device.node_id} · ${device.sku} · fw ${device.firmware_version || '—'} · last seen ${formatRelative(device.last_seen_at)}`}
        actions={
          <>
            {device.is_online ? <Badge variant="success">Online</Badge> : <Badge variant="warning">Offline</Badge>}
            <Button variant="secondary" size="sm" onClick={() => { refetchDevice(); refetchStore(); }}>
              <RefreshCw className="w-4 h-4" /> Refresh
            </Button>
          </>
        }
      />

      {/* Mirror freshness per kind */}
      <div className="grid grid-cols-1 md:grid-cols-3 gap-4 mb-6">
        <KindStat entry={stores.find((e) => e.kind === 'schedules')} kind="schedules" label="Schedules" Icon={CalendarClock} loading={storeLoading} />
        <KindStat entry={stores.find((e) => e.kind === 'scenes')} kind="scenes" label="Scenes" Icon={Layers} loading={storeLoading} />
        <KindStat entry={stores.find((e) => e.kind === 'rules')} kind="rules" label="Rules" Icon={Zap} loading={storeLoading} />
      </div>

      {!storeLoading && stores.length === 0 && (
        <Card className="mb-6">
          <CardBody>
            <div className="flex items-start gap-3 text-sm">
              <Clock className="w-4 h-4 text-warning flex-shrink-0 mt-0.5" />
              <div>
                <p className="font-medium">No store reports yet</p>
                <p className="text-text-secondary mt-1">
                  The board has never published its device-local stores (or the backend kit
                  endpoints are not deployed). Boards running kit firmware report on every
                  change and on every reconnect.
                </p>
              </div>
            </div>
          </CardBody>
        </Card>
      )}

      {/* Tabs */}
      <div className="flex gap-1 bg-surface rounded-lg p-1 mb-6 overflow-x-auto">
        {TABS.map((tab) => {
          const Icon = tab.icon;
          return (
            <button
              key={tab.id}
              onClick={() => setActiveTab(tab.id)}
              className={`flex items-center gap-2 px-4 py-2 rounded-lg text-sm font-medium transition-colors whitespace-nowrap ${
                activeTab === tab.id
                  ? 'bg-primary text-white'
                  : 'text-text-secondary hover:text-text-primary'
              }`}
            >
              <Icon className="w-4 h-4" />
              {tab.label}
            </button>
          );
        })}
      </div>

      {activeTab === 'control' && <ControlTab nodeId={id} online={device.is_online} />}
      {activeTab === 'schedules' && <SchedulesTab stores={stores} loading={storeLoading} />}
      {activeTab === 'scenes' && <ScenesTab stores={stores} loading={storeLoading} />}
      {activeTab === 'rules' && <RulesTab stores={stores} scenes={sceneNameMap(stores)} loading={storeLoading} />}
      {activeTab === 'telemetry' && <TelemetryTab nodeId={id} />}
      {activeTab === 'status' && <LocalStatusTab nodeId={id} />}
      {activeTab === 'maintenance' && <MaintenanceTab nodeId={id} nodeLabel={device.name || device.node_id} />}
      {activeTab === 'security' && <SecurityTab nodeId={id} nodeLabel={device.name || device.node_id} quarantined={device.is_quarantined} />}
      {activeTab === 'raw' && <RawTab stores={stores} loading={storeLoading} />}
    </>
  );
}

function BackLink() {
  return (
    <Link
      href="/devices"
      className="inline-flex items-center gap-1 text-sm text-text-secondary hover:text-primary transition-colors mb-4"
    >
      <ArrowLeft className="w-4 h-4" /> Devices
    </Link>
  );
}

// ---- Kind freshness stat -------------------------------------------------------

function KindStat({
  entry, kind, label, Icon, loading,
}: {
  entry: LocalStoreEntry | undefined;
  kind: LocalStoreKind;
  label: string;
  Icon: React.ComponentType<{ className?: string }>;
  loading: boolean;
}) {
  const count = entry ? countInPayload(kind, entry.payload) : 0;
  const tone = freshnessTone(entry?.reported_at);
  return (
    <Card className="p-5">
      <div className="flex items-center justify-between mb-3">
        <span className="text-sm text-text-secondary">{label}</span>
        <Icon className="w-5 h-5 text-primary" />
      </div>
      <p className="text-2xl font-bold">{loading ? '…' : count}</p>
      <p className={`text-xs mt-1 ${freshnessClass(tone)}`}>
        {entry ? `mirror reported ${formatRelative(entry.reported_at)}` : 'never reported'}
      </p>
    </Card>
  );
}

// ---- Control (the missing device-control surface) ------------------------------

function ControlTab({ nodeId, online }: { nodeId: string; online: boolean }) {
  const { data: devicesData, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['node-devices', nodeId],
    queryFn: () => nodeApi.devices(nodeId),
    refetchInterval: 10_000,
  });
  const devices: NodeDevice[] = devicesData?.data ?? [];

  // Params per device — refreshed so the toggle reflects the device's own
  // reported state a few seconds after a write (V38: reported_value wins).
  const paramsQueries = useQueries({
    queries: devices.map((d) => ({
      queryKey: ['node-params', nodeId, d.id],
      queryFn: () => nodeApi.params(nodeId, d.id),
      refetchInterval: 10_000,
    })),
  });

  if (isLoading) return <Skeleton className="h-48" />;
  if (isError) {
    return <ErrorState message={friendlyError(error, 'Failed to load devices')} onRetry={() => refetch()} />;
  }
  if (devices.length === 0) {
    return <EmptyState icon={Cpu} title="No devices registered" description="The board has not claimed with a device manifest (params come from the claim config)" />;
  }

  return (
    <div className="space-y-4">
      {!online && (
        <Card><CardBody>
          <div className="flex items-start gap-3 text-sm">
            <Clock className="w-4 h-4 text-warning flex-shrink-0 mt-0.5" />
            <p className="text-text-secondary">
              The board is offline — writes are accepted by the backend but will only reach it when it
              reconnects. Its device-local schedules/scenes/rules keep running regardless.
            </p>
          </div>
        </CardBody></Card>
      )}
      {devices.map((dev, i) => {
        const params = paramsQueries[i].data?.data ?? [];
        return (
          <Card key={dev.id}>
            <CardBody>
              <div className="flex items-center justify-between mb-4">
                <div className="flex items-center gap-3">
                  <Cpu className="w-5 h-5 text-primary" />
                  <div>
                    <p className="font-semibold">{dev.display_name || dev.device_name}</p>
                    <p className="text-xs text-text-secondary font-mono">{dev.device_type}{dev.channel_index !== null ? ` · ch ${dev.channel_index}` : ''}</p>
                  </div>
                </div>
                <Badge variant={dev.is_service ? 'neutral' : 'primary'}>{dev.is_service ? 'service' : 'device'}</Badge>
              </div>
              {paramsQueries[i].isLoading ? (
                <div className="space-y-2">{[1, 2].map(j => <Skeleton key={j} className="h-10" />)}</div>
              ) : params.length === 0 ? (
                <p className="text-sm text-text-secondary">No params registered for this device.</p>
              ) : (
                <div className="space-y-1">
                  {params.map((p) => <ParamRow key={p.id} nodeId={nodeId} deviceId={dev.id} param={p} />)}
                </div>
              )}
            </CardBody>
          </Card>
        );
      })}
    </div>
  );
}

function ParamRow({ nodeId, deviceId, param }: { nodeId: string; deviceId: string; param: NodeParam }) {
  const queryClient = useQueryClient();
  const writable = isWritable(param);
  const [sliderValue, setSliderValue] = useState<number | null>(null);

  const write = useMutation({
    mutationFn: (value: unknown) => nodeApi.writeParams(nodeId, deviceId, { [param.param_name]: value }),
    onSuccess: () => {
      // The device acks asynchronously; refresh to pick up reported_value.
      queryClient.invalidateQueries({ queryKey: ['node-params', nodeId, deviceId] });
    },
  });

  const isBoolToggle = writable && param.data_type === 'bool' && (param.ui_hint === 'toggle' || param.ui_hint === 'segmented');
  const isSlider = writable && (param.data_type === 'int' || param.data_type === 'float') &&
    param.ui_hint === 'slider' && param.min_value !== null && param.max_value !== null;

  return (
    <div className="flex items-center justify-between py-2 border-b border-white/5 last:border-0 gap-4">
      <div className="min-w-0">
        <p className="text-sm font-medium truncate">{param.param_name}</p>
        <p className="text-xs text-text-secondary">
          {writable ? 'read/write' : 'read-only'}
          {param.last_reported_at ? ` · reported ${formatRelative(param.last_reported_at)}` : ''}
          {write.isError ? ` · ${friendlyError(write.error, 'write failed')}` : ''}
        </p>
      </div>
      <div className="flex-shrink-0">
        {!writable ? (
          <span className="text-sm font-mono text-text-secondary">{formatParamValue(param)}</span>
        ) : isBoolToggle ? (
          <div className="flex items-center gap-2">
            {write.isPending && <span className="text-xs text-text-secondary">sending…</span>}
            <Toggle
              checked={boolValue(param)}
              onChange={(v) => write.mutate(v)}
              disabled={write.isPending}
              label={`${param.param_name} ${boolValue(param) ? 'on' : 'off'}`}
            />
          </div>
        ) : isSlider ? (
          <div className="flex items-center gap-3 w-56">
            <input
              type="range"
              min={param.min_value ?? 0}
              max={param.max_value ?? 100}
              value={sliderValue ?? numericValue(param)}
              onChange={e => setSliderValue(Number(e.target.value))}
              onPointerUp={() => { if (sliderValue !== null) write.mutate(sliderValue); }}
              onKeyUp={() => { if (sliderValue !== null) write.mutate(sliderValue); }}
              aria-label={`${param.param_name} value`}
              className="w-full accent-primary"
              disabled={write.isPending}
            />
            <span className="text-sm font-mono w-10 text-right">{sliderValue ?? numericValue(param)}</span>
          </div>
        ) : (
          <FreeInput param={param} onWrite={(v) => write.mutate(v)} busy={write.isPending} />
        )}
      </div>
    </div>
  );
}

function FreeInput({ param, onWrite, busy }: { param: NodeParam; onWrite: (v: unknown) => void; busy: boolean }) {
  const [value, setValue] = useState('');
  const current = formatParamValue(param);
  const submit = () => {
    if (value === '') return;
    if (param.data_type === 'int' || param.data_type === 'float') {
      const n = Number(value);
      if (!Number.isFinite(n)) return;
      onWrite(n);
    } else {
      onWrite(value);
    }
    setValue('');
  };
  return (
    <div className="flex items-center gap-2">
      <span className="text-sm font-mono text-text-secondary w-16 text-right">{current}</span>
      <Input
        value={value}
        onChange={e => setValue(e.target.value)}
        onKeyDown={e => { if (e.key === 'Enter') submit(); }}
        placeholder={param.data_type === 'bool' ? 'true/false' : param.data_type}
        className="h-8 w-28 text-xs"
        disabled={busy}
      />
      <Button size="sm" variant="secondary" onClick={submit} disabled={busy || value === ''}>
        <Send className="w-3.5 h-3.5" />
      </Button>
    </div>
  );
}

function formatParamValue(p: NodeParam): string {
  const v = paramValue(p);
  if (v === null || v === undefined || v === '') return '—';
  if (typeof v === 'boolean') return v ? 'ON' : 'OFF';
  return String(v);
}

// ---- Schedules -----------------------------------------------------------------

function SchedulesTab({ stores, loading }: { stores: LocalStoreEntry[]; loading: boolean }) {
  const entry = stores.find((e) => e.kind === 'schedules');
  const schedules: LocalScheduleEntry[] =
    entry && isSchedulesPayload(entry.payload) ? entry.payload.entries : [];

  if (loading) return <Skeleton className="h-48" />;
  if (!entry) return <NeverReported kind="schedules" />;
  if (schedules.length === 0) return <EmptyState icon={CalendarClock} title="No schedules on this board" description="Add one from the app (LAN or cloud) — the board fires it with or without internet" />;

  return (
    <Card>
      <CardBody className="p-0">
        <div className="overflow-x-auto">
          <table className="w-full text-sm">
            <thead>
              <tr className="text-left text-text-secondary border-b border-white/5">
                <th className="px-5 py-3 font-medium">Time</th>
                <th className="px-5 py-3 font-medium">Days</th>
                <th className="px-5 py-3 font-medium">Relay</th>
                <th className="px-5 py-3 font-medium">Action</th>
                <th className="px-5 py-3 font-medium">Slot</th>
              </tr>
            </thead>
            <tbody>
              {schedules.map((s) => (
                <tr key={s.i} className="border-b border-white/5 last:border-0">
                  <td className="px-5 py-3 font-mono">{formatTime(s.h, s.m)}</td>
                  <td className="px-5 py-3">{daysMaskLabel(s.mask)}</td>
                  <td className="px-5 py-3">Channel {s.relay}</td>
                  <td className="px-5 py-3">
                    {s.act !== 0 ? <Badge variant="success">ON</Badge> : <Badge variant="neutral">OFF</Badge>}
                  </td>
                  <td className="px-5 py-3 text-text-secondary font-mono">#{s.i}</td>
                </tr>
              ))}
            </tbody>
          </table>
        </div>
      </CardBody>
    </Card>
  );
}

// ---- Scenes --------------------------------------------------------------------

function ScenesTab({ stores, loading }: { stores: LocalStoreEntry[]; loading: boolean }) {
  const entry = stores.find((e) => e.kind === 'scenes');
  const scenes: LocalScene[] =
    entry && isScenesPayload(entry.payload) ? entry.payload.scenes : [];

  if (loading) return <Skeleton className="h-48" />;
  if (!entry) return <NeverReported kind="scenes" />;
  if (scenes.length === 0) return <EmptyState icon={Layers} title="No scenes on this board" description="Device-local scenes apply in one atomic relay write — offline too" />;

  return (
    <div className="grid grid-cols-1 md:grid-cols-2 lg:grid-cols-3 gap-4">
      {scenes.map((s) => (
        <Card key={s.index} className="p-5">
          <div className="flex items-center justify-between mb-3">
            <span className="font-semibold">{s.name}</span>
            <Badge variant="neutral">slot #{s.index}</Badge>
          </div>
          <div className="space-y-1.5">
            {s.actions.map((a, j) => (
              <div key={j} className="flex items-center justify-between text-sm">
                <span className="text-text-secondary">Channel {a.relay}</span>
                {a.on ? <Badge variant="success">ON</Badge> : <Badge variant="neutral">OFF</Badge>}
              </div>
            ))}
          </div>
          <p className="text-xs text-text-secondary mt-3">
            {s.actions.length} action{s.actions.length === 1 ? '' : 's'} · applied atomically
          </p>
        </Card>
      ))}
    </div>
  );
}

// ---- Rules ---------------------------------------------------------------------

function RulesTab({
  stores, scenes, loading,
}: {
  stores: LocalStoreEntry[];
  scenes: Map<number, string>;
  loading: boolean;
}) {
  const entry = stores.find((e) => e.kind === 'rules');
  const rules: LocalRule[] =
    entry && isRulesPayload(entry.payload) ? entry.payload.rules : [];

  if (loading) return <Skeleton className="h-48" />;
  if (!entry) return <NeverReported kind="rules" />;
  if (rules.length === 0) return <EmptyState icon={Zap} title="No rules on this board" description="Device rules run trigger→action entirely on the board" />;

  return (
    <div className="space-y-4">
      {rules.map((r) => (
        <Card key={r.index} className="p-5">
          <div className="flex items-center gap-2 mb-3">
            <Zap className="w-4 h-4 text-warning" />
            <span className="font-semibold">{r.name}</span>
            <Badge variant="primary">slot #{r.index}</Badge>
          </div>
          <div className="flex flex-col md:flex-row md:items-center gap-2 md:gap-4 text-sm">
            <div className="flex items-center gap-2">
              <span className="text-text-secondary text-xs uppercase tracking-wide">When</span>
              <span>{describeTrigger(r.trigger)}</span>
            </div>
            <span className="text-text-secondary hidden md:inline">→</span>
            <div className="flex items-center gap-2">
              <span className="text-text-secondary text-xs uppercase tracking-wide">Do</span>
              <span>{describeAction(r.action, scenes)}</span>
            </div>
          </div>
        </Card>
      ))}
    </div>
  );
}

// ---- Telemetry -------------------------------------------------------------------

function TelemetryTab({ nodeId }: { nodeId: string }) {
  const [bucket, setBucket] = useState('5m');
  const [hours, setHours] = useState(24);
  const [param, setParam] = useState('');

  const { data, isLoading, isError, error, refetch, isFetching } = useQuery({
    queryKey: ['node-telemetry', nodeId, bucket, hours, param],
    queryFn: () => nodeApi.telemetry(nodeId, {
      from: new Date(Date.now() - hours * 3_600_000).toISOString(),
      bucket,
      param: param || undefined,
    }),
    refetchInterval: 30_000,
  });
  const points = data?.data?.points ?? [];
  // Newest first for the table
  const sorted = [...points].sort((a, b) => (a.time < b.time ? 1 : -1));

  return (
    <>
      <div className="flex flex-wrap gap-3 mb-4">
        <select aria-label="Bucket size" value={bucket} onChange={e => setBucket(e.target.value)}
          className="bg-surface border border-white/10 rounded-lg px-4 py-2.5 text-sm focus:outline-none focus:border-primary">
          <option value="5m">5-minute buckets</option>
          <option value="1h">Hourly buckets</option>
          <option value="1d">Daily buckets</option>
        </select>
        <select aria-label="Time range" value={hours} onChange={e => setHours(Number(e.target.value))}
          className="bg-surface border border-white/10 rounded-lg px-4 py-2.5 text-sm focus:outline-none focus:border-primary">
          <option value={6}>Last 6 hours</option>
          <option value={24}>Last 24 hours</option>
          <option value={72}>Last 3 days</option>
          <option value={168}>Last 7 days</option>
        </select>
        <Input value={param} onChange={e => setParam(e.target.value)} placeholder="Filter by param name…" className="max-w-xs" />
      </div>

      <Card>
        <div className="p-5 border-b border-white/5 flex items-center justify-between">
          <h2 className="font-semibold">Recent readings</h2>
          {isFetching && <span className="text-xs text-text-secondary">refreshing…</span>}
        </div>
        {isLoading ? (
          <div className="p-5 space-y-3">{[1, 2, 3, 4].map(i => <Skeleton key={i} className="h-8" />)}</div>
        ) : isError ? (
          <div className="p-5"><ErrorState message={friendlyError(error, 'Failed to load telemetry')} onRetry={() => refetch()} /></div>
        ) : sorted.length === 0 ? (
          <EmptyState icon={Activity} title="No telemetry in range" description="The board publishes telemetry while online — nothing buffered while offline" />
        ) : (
          <div className="overflow-x-auto max-h-96 overflow-y-auto">
            <table className="w-full text-sm">
              <thead className="sticky top-0 bg-surface">
                <tr className="text-left text-text-secondary border-b border-white/5">
                  <th className="px-5 py-3 font-medium">Time</th>
                  <th className="px-5 py-3 font-medium">Param</th>
                  <th className="px-5 py-3 font-medium">Value</th>
                </tr>
              </thead>
              <tbody>
                {sorted.map((p, i) => (
                  <tr key={`${p.time}-${p.param_name}-${i}`} className="border-b border-white/5 last:border-0">
                    <td className="px-5 py-2 text-text-secondary whitespace-nowrap">{new Date(p.time).toLocaleString()}</td>
                    <td className="px-5 py-2"><code className="text-xs text-primary">{p.param_name}</code></td>
                    <td className="px-5 py-2 font-mono">{p.value}{p.unit ? ` ${p.unit}` : ''}</td>
                  </tr>
                ))}
              </tbody>
            </table>
          </div>
        )}
      </Card>
    </>
  );
}

// ---- Local Status (P2-6: cert age / backup age / clock / storage) -----------------

function LocalStatusTab({ nodeId }: { nodeId: string }) {
  const { data, isLoading, isError, error, refetch } = useQuery({
    queryKey: ['local-status', nodeId],
    queryFn: () => localStatusApi.get(nodeId),
    refetchInterval: 30_000,
  });
  const status = data?.data;

  if (isLoading) {
    return (
      <div className="space-y-4">
        {[1, 2].map((i) => <Skeleton key={i} className="h-40" />)}
      </div>
    );
  }

  // 404 shape: B7's controller is on /api/v3/**, so this only 404s when the
  // backend kit is older than this page — say so instead of a dead end.
  if (isError) {
    // ADM-15: detect by status code (the friendly message no longer carries
    // the raw "HTTP 404" text the old string heuristic relied on).
    const notDeployed = error instanceof ApiError && error.statusCode === 404;
    const msg = friendlyError(error, 'Failed to load local status');
    return (
      <Card>
        <CardBody>
          <ErrorState
            message={notDeployed
              ? 'The local-status endpoint is not deployed on this backend yet (kit backend B7).'
              : msg}
            onRetry={() => refetch()}
          />
        </CardBody>
      </Card>
    );
  }

  if (!status) return null;

  return (
    <div className="space-y-4">
      {/* Clock + certificate — the two things that quietly break a board */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <ClockCard report={status.report?.payload ?? null} />
        <CertCard cert={status.cert} />
      </div>

      {/* Backup (mirror) ages + the board's own report card */}
      <div className="grid grid-cols-1 lg:grid-cols-2 gap-4">
        <BackupCard mirror={status.mirror} reportAt={status.report?.reported_at ?? null} />
        <DeviceReportCard report={status.report?.payload ?? null} reportAt={status.report?.reported_at ?? null} />
      </div>

      {/* Node presence strip (the endpoint's own node view — refreshes here) */}
      <Card>
        <CardBody className="!py-4">
          <div className="flex flex-wrap items-center gap-x-6 gap-y-2 text-sm text-text-secondary">
            <span className="inline-flex items-center gap-2">
              {status.node.online ? <CheckCircle className="w-4 h-4 text-success" /> : <Ban className="w-4 h-4 text-warning" />}
              {status.node.online ? 'Online' : 'Offline'}
            </span>
            <span>Last seen {formatRelative(status.node.last_seen_at)}</span>
            <span>Firmware {status.node.firmware_version || '—'}</span>
            <span>SKU {status.node.sku || '—'}</span>
          </div>
        </CardBody>
      </Card>
    </div>
  );
}

function ClockCard({ report }: { report: LocalStatusReport | null }) {
  const clock = report?.clock;
  // No report at all → firmware predates kit P9; no clock key → very old P9.
  if (!clock) {
    return (
      <Card>
        <div className="p-5 border-b border-white/5 flex items-center gap-2">
          <Clock className="w-4 h-4 text-primary" />
          <h2 className="font-semibold">Clock</h2>
        </div>
        <CardBody>
          <EmptyState
            icon={Clock}
            title="No clock report yet"
            description="This board's firmware predates kit P9 (or it has not connected since). Older firmware keeps schedules paused after an offline reboot until SNTP resyncs — the clock state just isn't visible remotely."
          />
        </CardBody>
      </Card>
    );
  }

  const tone = clock.source === 'sntp' || clock.source === 'rtc'
    ? 'success'
    : clock.source === 'restored' ? 'warning' : 'error';
  const sourceLabel = clock.source === 'sntp'
    ? 'SNTP — real time'
    : clock.source === 'rtc'
      ? 'RTC — exact (DS3231)'
      : clock.source === 'restored'
        ? 'Restored (coarse)'
        : 'None — still 1970';
  const sourceDesc = clock.source === 'sntp'
    ? 'Schedules fire at the right time.'
    : clock.source === 'rtc'
      ? 'The battery-backed DS3231 ticked through the outage — the boot restore is exact, schedules fire through any outage (kit P10).'
      : clock.source === 'restored'
        ? `NVS restore is in charge, stale by the power-off interval. Schedules stay paused unless SHE_SCHED_ALLOW_COARSE is set.${clock.rtc_present ? ' (A DS3231 answered on the bus but its oscillator stopped — check the coin cell.)' : ''}`
        : 'The clock was never set this boot — every time-gated consumer (schedules included) is paused until SNTP.';

  return (
    <Card>
      <div className="p-5 border-b border-white/5 flex items-center justify-between">
        <div className="flex items-center gap-2">
          <Clock className="w-4 h-4 text-primary" />
          <h2 className="font-semibold">Clock</h2>
        </div>
        <Badge variant={tone}>{sourceLabel}</Badge>
      </div>
      <CardBody className="space-y-3">
        <p className="text-sm text-text-secondary">{sourceDesc}</p>
        <dl className="grid grid-cols-2 gap-3 text-sm">
          <div>
            <dt className="text-text-secondary">Last SNTP sync</dt>
            <dd className="font-medium">
              {clock.sync_age_s !== undefined ? `${formatDurationSec(clock.sync_age_s)} ago` : 'not this boot'}
            </dd>
          </div>
          <div>
            <dt className="text-text-secondary">Restore was stale by</dt>
            <dd className="font-medium">
              {clock.restore_drift_s !== undefined
                ? formatDurationSec(clock.restore_drift_s)
                : '— (no restore this boot)'}
            </dd>
          </div>
        </dl>
        {clock.restore_drift_s !== undefined && clock.restore_drift_s > 3600 && (
          <p className="text-xs text-warning">
            Powered off for ~{formatDurationSec(clock.restore_drift_s)} before this boot — a DS3231 RTC
            (next board rev) would have kept the clock exact.
          </p>
        )}
      </CardBody>
    </Card>
  );
}

function CertCard({ cert }: { cert: LocalStatus['cert'] }) {
  if (!cert) {
    return (
      <Card>
        <div className="p-5 border-b border-white/5 flex items-center gap-2">
          <ShieldCheck className="w-4 h-4 text-primary" />
          <h2 className="font-semibold">Certificate</h2>
        </div>
        <CardBody>
          <EmptyState
            icon={ShieldCheck}
            title="No certificate on record"
            description="This node has no cert fingerprint — it never connected over mTLS (pre-provisioning or a bench board)."
          />
        </CardBody>
      </Card>
    );
  }

  const tone = certTone(cert.days_left);
  const expired = cert.days_left !== null && cert.days_left < 0;

  return (
    <Card>
      <div className="p-5 border-b border-white/5 flex items-center justify-between">
        <div className="flex items-center gap-2">
          <ShieldCheck className="w-4 h-4 text-primary" />
          <h2 className="font-semibold">Certificate</h2>
        </div>
        {cert.status && <Badge variant={cert.status === 'ACTIVE' ? 'success' : 'error'}>{cert.status}</Badge>}
      </div>
      <CardBody className="space-y-3">
        <dl className="grid grid-cols-2 gap-3 text-sm">
          <div>
            <dt className="text-text-secondary">Age</dt>
            <dd className="font-medium">{cert.age_days !== null ? `${cert.age_days} days` : '—'}</dd>
          </div>
          <div>
            <dt className="text-text-secondary">Time left</dt>
            <dd className="font-medium">
              {expired ? (
                <span className="text-error">expired {Math.abs(cert.days_left ?? 0)} days ago</span>
              ) : cert.days_left !== null ? (
                <span className={tone === 'error' ? 'text-error' : tone === 'warning' ? 'text-warning' : ''}>
                  {cert.days_left} days
                </span>
              ) : '—'}
            </dd>
          </div>
          <div className="col-span-2">
            <dt className="text-text-secondary">CN</dt>
            <dd className="font-mono text-xs break-all">{cert.cn || '—'}</dd>
          </div>
          <div className="col-span-2">
            <dt className="text-text-secondary">Serial</dt>
            <dd className="font-mono text-xs break-all">{cert.serial || '—'}</dd>
          </div>
          <div>
            <dt className="text-text-secondary">Issued</dt>
            <dd className="text-xs">{cert.issued_at ? new Date(cert.issued_at).toLocaleDateString() : '—'}</dd>
          </div>
          <div>
            <dt className="text-text-secondary">Expires</dt>
            <dd className="text-xs">{cert.expires_at ? new Date(cert.expires_at).toLocaleDateString() : '—'}</dd>
          </div>
        </dl>
        {(expired || (cert.days_left !== null && cert.days_left < 30)) && (
          <p className="text-xs text-warning">
            Renewal window: revoke + re-issue from the Security tab (the backend&apos;s step-ca flow).
          </p>
        )}
      </CardBody>
    </Card>
  );
}

function BackupCard({ mirror, reportAt }: { mirror: LocalStatus['mirror']; reportAt: string | null }) {
  return (
    <Card>
      <div className="p-5 border-b border-white/5 flex items-center gap-2">
        <RefreshCw className="w-4 h-4 text-primary" />
        <h2 className="font-semibold">Cloud backup (mirror)</h2>
      </div>
      <CardBody className="space-y-3">
        <p className="text-sm text-text-secondary">
          When each device-local store last reached the cloud — the honest backup age for a board whose real
          store lives in NVS. Reports land after every change and on every reconnect.
        </p>
        {mirror.length === 0 ? (
          <EmptyState
            icon={RefreshCw}
            title="No mirror reports yet"
            description="Either kit firmware/backend are not deployed, or the board has never reported its stores."
          />
        ) : (
          <table className="w-full text-sm">
            <tbody>
              {mirror.map((m) => (
                <tr key={m.kind} className="border-b border-white/5 last:border-0">
                  <td className="py-2 font-medium capitalize">{m.kind}</td>
                  <td className={`py-2 ${freshnessClass(freshnessTone(m.reported_at))}`}>
                    {formatRelative(m.reported_at)}
                  </td>
                  <td className="py-2 text-text-secondary text-right">{formatDurationSec(m.age_s)}</td>
                </tr>
              ))}
            </tbody>
          </table>
        )}
        <p className="text-xs text-text-secondary border-t border-white/5 pt-3">
          Last local-status report: <span className={freshnessClass(freshnessTone(reportAt))}>{formatRelative(reportAt)}</span>
        </p>
      </CardBody>
    </Card>
  );
}

function DeviceReportCard({ report, reportAt }: { report: LocalStatusReport | null; reportAt: string | null }) {
  if (!report) {
    return (
      <Card>
        <div className="p-5 border-b border-white/5 flex items-center gap-2">
          <HardDrive className="w-4 h-4 text-primary" />
          <h2 className="font-semibold">Storage &amp; uptime</h2>
        </div>
        <CardBody>
          <EmptyState
            icon={HardDrive}
            title="No device report yet"
            description="The board's self-assessment (NVS capacity, store counts, uptime) needs kit firmware P9 — every number on this page comes from a real measurement, so none are shown."
          />
        </CardBody>
      </Card>
    );
  }

  const nvsUsedPct = report.nvs && report.nvs.total_entries > 0
    ? Math.round(((report.nvs.total_entries - report.nvs.free_entries) / report.nvs.total_entries) * 100)
    : null;
  const stores = report.stores;

  return (
    <Card>
      <div className="p-5 border-b border-white/5 flex items-center justify-between">
        <div className="flex items-center gap-2">
          <HardDrive className="w-4 h-4 text-primary" />
          <h2 className="font-semibold">Storage &amp; uptime</h2>
        </div>
        <span className="text-xs text-text-secondary">reported {formatRelative(reportAt)}</span>
      </div>
      <CardBody className="space-y-4">
        {nvsUsedPct !== null && report.nvs ? (
          <div>
            <div className="flex justify-between text-sm mb-1">
              <span className="text-text-secondary">NVS (the board&apos;s disk)</span>
              <span className="font-medium">
                {report.nvs.total_entries - report.nvs.free_entries} / {report.nvs.total_entries} entries
              </span>
            </div>
            <div className="h-2 rounded-full bg-white/5 overflow-hidden">
              <div
                className={`h-full rounded-full ${nvsUsedPct > 85 ? 'bg-error' : nvsUsedPct > 70 ? 'bg-warning' : 'bg-success'}`}
                style={{ width: `${Math.min(100, nvsUsedPct)}%` }}
              />
            </div>
            {nvsUsedPct > 70 && (
              <p className="text-xs text-warning mt-1">
                NVS above {nvsUsedPct}% — stores persist on every change; check for churn before it fills.
              </p>
            )}
          </div>
        ) : (
          <p className="text-sm text-text-secondary">NVS capacity not reported (older P9 payload).</p>
        )}

        <dl className="grid grid-cols-2 gap-3 text-sm">
          <div>
            <dt className="text-text-secondary">Uptime</dt>
            <dd className="font-medium">{report.uptime_s !== undefined ? formatDurationSec(report.uptime_s) : '—'}</dd>
          </div>
          <div>
            <dt className="text-text-secondary">Free heap</dt>
            <dd className="font-medium">
              {report.free_heap_bytes !== undefined ? `${Math.round(report.free_heap_bytes / 1024)} KB` : '—'}
            </dd>
          </div>
          <div>
            <dt className="text-text-secondary">Offline schedules</dt>
            <dd className="font-medium">{stores?.schedules?.count ?? '—'}</dd>
          </div>
          <div>
            <dt className="text-text-secondary">Offline scenes / rules</dt>
            <dd className="font-medium">{stores?.scenes?.count ?? '—'} / {stores?.rules?.count ?? '—'}</dd>
          </div>
        </dl>
      </CardBody>
    </Card>
  );
}

// ---- Maintenance -----------------------------------------------------------------

function MaintenanceTab({ nodeId, nodeLabel }: { nodeId: string; nodeLabel: string }) {
  const queryClient = useQueryClient();
  const [feedback, setFeedback] = useState('');
  const [otaVersion, setOtaVersion] = useState('');
  const [otaMsg, setOtaMsg] = useState('');

  const command = useMutation({
    mutationFn: (cmd: NodeCommand) => nodeApi.command(nodeId, cmd, `admin-console: ${cmd}`),
    onSuccess: (_res, cmd) => {
      setFeedback(cmd === 'ping'
        ? 'Ping queued — a listening board republishes its status within seconds (watch Online/last-seen).'
        : cmd === 'sync_time'
          ? 'Time sync queued — the board re-runs SNTP and reports a fresh clock.'
          : cmd === 'reboot'
            ? 'Reboot queued — expect ~30 s offline, then reconnect + full-state report.'
            : 'Factory reset queued — NVS (schedules/scenes/rules/relay states) erases on next boot.');
      queryClient.invalidateQueries({ queryKey: ['device', nodeId] });
    },
    onError: (e) => setFeedback(friendlyError(e, 'Command failed')),
  });

  const ota = useMutation({
    mutationFn: () => nodeApi.triggerOta(nodeId, otaVersion),
    onSuccess: () => {
      setOtaMsg(`OTA to ${otaVersion} accepted (PENDING) — the rollout continues through your normal batch/approval flow.`);
      setOtaVersion('');
    },
    onError: (e) => setOtaMsg(friendlyError(e, 'OTA trigger failed')),
  });

  const runCommand = (cmd: NodeCommand) => {
    if (cmd === 'factory_reset') {
      if (!window.confirm(
        `FACTORY RESET ${nodeLabel}?\n\nThis erases the board's NVS: device-local schedules, scenes, rules and persisted relay states. ` +
        `The cloud mirror keeps the last reported copies. This cannot be undone.`)) return;
    } else if (cmd === 'reboot') {
      if (!window.confirm(`Reboot ${nodeLabel}? It goes offline for ~30 seconds.`)) return;
    }
    setFeedback('');
    command.mutate(cmd);
  };

  const cmds: Array<{ cmd: NodeCommand; label: string; desc: string; icon: typeof Power; danger?: boolean }> = [
    { cmd: 'ping', label: 'Ping', desc: 'Ask for a status publish — confirms the board is listening', icon: Send },
    { cmd: 'sync_time', label: 'Sync time', desc: 'Re-run SNTP — fixes a drifted clock after long outages', icon: Clock },
    { cmd: 'reboot', label: 'Reboot', desc: 'Power-cycle over MQTT (~30 s offline)', icon: RotateCcw },
    { cmd: 'factory_reset', label: 'Factory reset', desc: 'Erase NVS — schedules, scenes, rules, relay states', icon: Factory, danger: true },
  ];

  return (
    <div className="space-y-4">
      <Card>
        <CardBody>
          <div className="flex items-center gap-2 mb-1">
            <Wrench className="w-4 h-4 text-primary" />
            <h3 className="font-semibold">System commands</h3>
          </div>
          <p className="text-xs text-text-secondary mb-4">
            Fire-and-forget over MQTT — a success response means QUEUED, not done. Commands ride the
            same path the app uses (V3-MQTT-STANDARDS §3.2).
          </p>
          <div className="grid grid-cols-1 md:grid-cols-2 gap-3">
            {cmds.map(c => {
              const Icon = c.icon;
              return (
                <div key={c.cmd} className="flex items-center justify-between gap-3 p-3 rounded-lg border border-white/5">
                  <div className="min-w-0">
                    <p className="text-sm font-medium">{c.label}</p>
                    <p className="text-xs text-text-secondary">{c.desc}</p>
                  </div>
                  <Button
                    size="sm"
                    variant={c.danger ? 'danger' : 'secondary'}
                    loading={command.isPending && command.variables === c.cmd}
                    onClick={() => runCommand(c.cmd)}
                  >
                    <Icon className="w-4 h-4" />
                  </Button>
                </div>
              );
            })}
          </div>
          {feedback && <p className="text-sm text-text-secondary mt-4">{feedback}</p>}
        </CardBody>
      </Card>

      <Card>
        <CardBody>
          <div className="flex items-center gap-2 mb-1">
            <Power className="w-4 h-4 text-primary" />
            <h3 className="font-semibold">Firmware update</h3>
          </div>
          <p className="text-xs text-text-secondary mb-4">
            Triggers a single-node OTA batch (goes through your approval flow before rollout).
            Anti-rollback and health-check rules are unchanged.
          </p>
          <div className="flex gap-2 max-w-md">
            <Input value={otaVersion} onChange={e => setOtaVersion(e.target.value)} placeholder="e.g. 1.4.2" className="font-mono" />
            <Button onClick={() => ota.mutate()} loading={ota.isPending} disabled={!otaVersion}>
              Trigger OTA
            </Button>
          </div>
          {otaMsg && <p className="text-sm text-text-secondary mt-3">{otaMsg}</p>}
        </CardBody>
      </Card>
    </div>
  );
}

// ---- Security --------------------------------------------------------------------

function SecurityTab({ nodeId, nodeLabel, quarantined }: { nodeId: string; nodeLabel: string; quarantined?: boolean }) {
  const router = useRouter();
  const queryClient = useQueryClient();
  const [feedback, setFeedback] = useState('');
  const [revokeOpen, setRevokeOpen] = useState(false);
  // ADM-07 — quarantine now asks for a reason instead of hardcoding 'admin-console'
  const [quarantineOpen, setQuarantineOpen] = useState(false);
  const [quarantineReason, setQuarantineReason] = useState('security_investigation');
  const [revokeReason, setRevokeReason] = useState('key_compromise');

  // NOTE: `quarantined` comes from the devices list row the user clicked; the
  // detail response may not include it, so treat undefined as "check via cert".
  const { data: cert, isLoading: certLoading, isError: certError, error: certErrorObj, refetch: refetchCert } = useQuery({
    queryKey: ['device-cert', nodeId],
    queryFn: () => nodeApi.cert(nodeId),
    retry: false,
    /* "expiring" is derived here, at cache-read time, instead of in the render
     * body: Date.now() during render is impure and react-hooks/purity flags
     * it. select only re-runs when the query result changes, so the badge is
     * stable per fetch and the rule is satisfied without a disable comment. */
    select: (res) => {
      const c = res.data;
      const expiring = c?.expires_at
        ? (Date.parse(c.expires_at) - Date.now()) / 86_400_000 < 30
        : false;
      return c ? { ...c, expiring } : undefined;
    },
  });

  const quarantine = useMutation({
    // ADM-07 fix — the reason used to be the hardcoded string 'admin-console';
    // it now comes from the operator via the quarantine modal, so the audit
    // row says WHY the board was cut off, not just that it was.
    mutationFn: (q: { quarantine: boolean; reason?: string }) => q.quarantine
      ? devicesApi.quarantine(nodeId, q.reason ?? 'admin_console')
      : devicesApi.unquarantine(nodeId),
    onSuccess: (_res, q) => {
      setFeedback(q.quarantine
        ? 'Board quarantined — EMQX denies its future MQTT connections until unquarantined.'
        : 'Board unquarantined — it can reconnect on its next attempt.');
      queryClient.invalidateQueries({ queryKey: ['device', nodeId] });
      queryClient.invalidateQueries({ queryKey: ['devices'] });
      setQuarantineOpen(false);
    },
    onError: (e) => setFeedback(friendlyError(e, 'Quarantine action failed')),
  });

  const revoke = useMutation({
    mutationFn: () => devicesApi.revokeCert(nodeId, revokeReason),
    onSuccess: () => {
      setFeedback('Certificate revoked via step-ca — the board must be re-provisioned with a new cert.');
      setRevokeOpen(false);
      refetchCert();
    },
    onError: (e) => setFeedback(friendlyError(e, 'Revoke failed')),
  });

  const remove = useMutation({
    mutationFn: () => devicesApi.delete(nodeId),
    onSuccess: () => router.push('/devices'),
    onError: (e) => setFeedback(friendlyError(e, 'Delete failed')),
  });

  const certExpiring = cert?.expiring ?? false;

  return (
    <div className="space-y-4">
      {feedback && (
        <div className="p-3 rounded-lg bg-primary/10 border border-primary/30 text-sm text-primary">{feedback}</div>
      )}

      <Card>
        <CardBody>
          <div className="flex items-center gap-2 mb-1">
            <Ban className="w-4 h-4 text-warning" />
            <h3 className="font-semibold">Quarantine</h3>
          </div>
          <p className="text-xs text-text-secondary mb-4">
            A quarantined board is denied at the EMQX auth layer (V3-SECURITY-MODEL §4.2) — it stops
            receiving cloud commands; LAN control and local automations continue.
          </p>
          <div className="flex gap-2">
            {quarantined ? (
              <Button variant="secondary" size="sm" loading={quarantine.isPending} onClick={() => { setFeedback(''); quarantine.mutate({ quarantine: false }); }}>
                <CheckCircle className="w-4 h-4" /> Unquarantine
              </Button>
            ) : (
              <Button variant="danger" size="sm" loading={quarantine.isPending}
                onClick={() => { setFeedback(''); setQuarantineOpen(true); }}>
                <Ban className="w-4 h-4" /> Quarantine board
              </Button>
            )}
          </div>
        </CardBody>
      </Card>

      <Card>
        <CardBody>
          <div className="flex items-center justify-between mb-1">
            <div className="flex items-center gap-2">
              <ShieldAlert className="w-4 h-4 text-primary" />
              <h3 className="font-semibold">Device certificate</h3>
            </div>
            {cert && (
              <Badge variant={cert.status === 'REVOKED' ? 'error' : certExpiring ? 'warning' : 'success'}>
                {cert.status}{certExpiring && cert.status !== 'REVOKED' ? ' · expiring' : ''}
              </Badge>
            )}
          </div>
          {certLoading ? (
            <Skeleton className="h-24" />
          ) : certError ? (
            <div className="mt-2">
              {certErrorObj && 'statusCode' in certErrorObj && (certErrorObj as { statusCode: number }).statusCode === 404 ? (
                <p className="text-sm text-text-secondary">This board has no certificate fingerprint on record.</p>
              ) : (
                <ErrorState message={friendlyError(certError, 'Failed to load certificate')} onRetry={() => refetchCert()} />
              )}
            </div>
          ) : cert ? (
            <>
              <dl className="mt-3 grid grid-cols-1 md:grid-cols-2 gap-x-6 gap-y-2 text-sm">
                <Field label="CN" value={cert.cn} mono />
                <Field label="Serial" value={cert.serial} mono />
                <Field label="Fingerprint" value={cert.fingerprint} mono />
                <Field label="Issued" value={cert.issued_at ? new Date(cert.issued_at).toLocaleDateString() : '—'} />
                <Field label="Expires" value={cert.expires_at ? new Date(cert.expires_at).toLocaleDateString() : '—'} />
                <Field label="Revoked" value={cert.revoked_at ? new Date(cert.revoked_at).toLocaleDateString() : '—'} />
              </dl>
              {cert.status !== 'REVOKED' && (
                <Button variant="danger" size="sm" className="mt-4" onClick={() => setRevokeOpen(true)}>
                  <Trash2 className="w-4 h-4" /> Revoke certificate
                </Button>
              )}
            </>
          ) : null}
        </CardBody>
      </Card>

      <Card>
        <CardBody>
          <div className="flex items-center gap-2 mb-1">
            <Trash2 className="w-4 h-4 text-error" />
            <h3 className="font-semibold">Delete board</h3>
          </div>
          <p className="text-xs text-text-secondary mb-4">
            Soft delete — the row is hidden from the console. The physical board keeps running its
            local automations until factory-reset.
          </p>
          <Button variant="danger" size="sm" loading={remove.isPending}
            onClick={() => { if (window.confirm(`Delete ${nodeLabel}? (soft delete — reversible by an engineer)`)) remove.mutate(); }}>
            Delete board
          </Button>
        </CardBody>
      </Card>

      {revokeOpen && (
        <Modal open onClose={() => setRevokeOpen(false)} title="Revoke device certificate">
          <div className="space-y-4">
            <p className="text-sm text-text-secondary">
              Revocation is immediate (step-ca + CRL). The board cannot reconnect until it is
              re-provisioned with a new certificate.
            </p>
            <div>
              <label htmlFor="revoke-reason" className="block text-sm text-text-secondary mb-1">Reason</label>
              <select id="revoke-reason" value={revokeReason} onChange={e => setRevokeReason(e.target.value)}
                className="w-full bg-background border border-white/10 rounded-lg px-4 py-2.5 text-sm focus:outline-none focus:border-primary">
                <option value="key_compromise">Key compromise</option>
                <option value="cessation_of_operation">Cessation of operation</option>
                <option value="certificate_hold">Certificate hold</option>
              </select>
            </div>
            {revoke.isError && <p className="text-sm text-error">{friendlyError(revoke.error, 'Revoke failed')}</p>}
            <div className="flex gap-3">
              <Button variant="secondary" className="flex-1" onClick={() => setRevokeOpen(false)}>Cancel</Button>
              <Button variant="danger" className="flex-1" loading={revoke.isPending} onClick={() => revoke.mutate()}>
                Revoke permanently
              </Button>
            </div>
          </div>
        </Modal>
      )}

      {/* ADM-07 — quarantine confirmation with a reason, mirroring the revoke
          modal. The reason is written to the audit row (devices quarantine API). */}
      {quarantineOpen && (
        <Modal open onClose={() => setQuarantineOpen(false)} title={`Quarantine ${nodeLabel}?`}>
          <div className="space-y-4">
            <p className="text-sm text-text-secondary">
              The board loses cloud connectivity immediately (denied at the EMQX auth layer) and
              stays offline until unquarantined. LAN control and local automations continue.
            </p>
            <div>
              <label htmlFor="quarantine-reason" className="block text-sm text-text-secondary mb-1">Reason</label>
              <select id="quarantine-reason" value={quarantineReason} onChange={e => setQuarantineReason(e.target.value)}
                className="w-full bg-background border border-white/10 rounded-lg px-4 py-2.5 text-sm focus:outline-none focus:border-primary">
                <option value="security_investigation">Security investigation</option>
                <option value="suspected_compromise">Suspected compromise</option>
                <option value="firmware_fault">Firmware fault / unstable build</option>
                <option value="customer_request">Customer request</option>
                <option value="admin_console">Other (admin console action)</option>
              </select>
            </div>
            {quarantine.isError && <p className="text-sm text-error">{friendlyError(quarantine.error, 'Quarantine failed')}</p>}
            <div className="flex gap-3">
              <Button variant="secondary" className="flex-1" onClick={() => setQuarantineOpen(false)}>Cancel</Button>
              <Button variant="danger" className="flex-1" loading={quarantine.isPending}
                onClick={() => quarantine.mutate({ quarantine: true, reason: quarantineReason })}>
                Cut cloud connectivity
              </Button>
            </div>
          </div>
        </Modal>
      )}
    </div>
  );
}

function Field({ label, value, mono }: { label: string; value: string; mono?: boolean }) {
  return (
    <div className="flex items-baseline justify-between gap-4 border-b border-white/5 pb-1.5">
      <dt className="text-xs text-text-secondary">{label}</dt>
      <dd className={`text-sm ${mono ? 'font-mono' : ''} break-all text-right`}>{value}</dd>
    </div>
  );
}

// ---- Raw -----------------------------------------------------------------------

function RawTab({ stores, loading }: { stores: LocalStoreEntry[]; loading: boolean }) {
  const [copied, setCopied] = useState<number | null>(null);
  if (loading) return <Skeleton className="h-48" />;
  if (stores.length === 0) {
    return <EmptyState icon={FileJson} title="Nothing reported" description="No device_local_store rows for this board yet" />;
  }
  const copy = async (i: number, text: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(i);
      setTimeout(() => setCopied(null), 1500);
    } catch {}
  };
  return (
    <div className="space-y-4">
      {stores.map((e, i) => (
        <Card key={e.kind}>
          <CardBody>
            <div className="flex items-center justify-between mb-3">
              <code className="text-sm text-primary">{e.kind}</code>
              <div className="flex items-center gap-3">
                <span className="text-xs text-text-secondary">reported {formatRelative(e.reported_at)}</span>
                <Button variant="ghost" size="sm" onClick={() => copy(i, JSON.stringify(e.payload, null, 2))}>
                  {copied === i ? 'Copied!' : <><Copy className="w-3.5 h-3.5" /> Copy</>}
                </Button>
              </div>
            </div>
            <pre className="text-xs bg-background rounded-lg p-4 overflow-x-auto border border-white/5">
              {JSON.stringify(e.payload, null, 2)}
            </pre>
          </CardBody>
        </Card>
      ))}
    </div>
  );
}

function NeverReported({ kind }: { kind: string }) {
  return (
    <EmptyState
      icon={Clock}
      title={`No ${kind} report`}
      description="This kind was never reported by the board. Boards running kit firmware publish each store after every change and on every reconnect."
    />
  );
}
