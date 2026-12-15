// =============================================================================
// SHE V3 — Local schedules screen (board-side schedules, works offline)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// LocalControlService.listSchedules()/addSchedule()/removeSchedule() already
// speak the board's LAN API — but nothing surfaced them ("Board-side schedules
// exist in the service but are not surfaced here yet", local_mode_screen.dart
// header). Meanwhile the /she/schedule endpoints did not even exist in the
// firmware; the local-first kit adds them (firmware/local_ext.c).
//
// This screen lists, creates and deletes the board's OWN schedules — the ones
// that keep firing through an internet outage, a backend outage, and a phone
// that is not even at home.
//
// Reachable from /local (local mode) — deliberately usable signed-out, like
// the rest of the local-first path.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/local/local_control_service.dart';
import '../../core/local/local_models.dart';
import '../../core/entitlements/entitlement_service.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/widgets/she_kit.dart';
import '../../l10n/app_localizations.dart';

class LocalSchedulesScreen extends ConsumerStatefulWidget {
  const LocalSchedulesScreen({super.key});

  @override
  ConsumerState<LocalSchedulesScreen> createState() =>
      _LocalSchedulesScreenState();
}

class _LocalSchedulesScreenState extends ConsumerState<LocalSchedulesScreen> {
  LocalControlService get _svc => ref.read(localControlServiceProvider);

  bool _loading = true;
  String? _error;

  /// The board's schedules, as reported by GET /she/schedule.
  List<LocalSchedule> _schedules = const [];

  /// The board's devices (firmware names + channels), for the relay picker.
  List<LocalBoardDevice> _devices = const [];

  /// The board clock state from GET /she/clock — if coarse, schedules are
  /// paused until SNTP (kit: time_keeper). The user must be told, not left
  /// wondering why 06:30 did not fire.
  bool _clockCoarse = false;
  String? _clockIso;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);

    final schedules = await _svc.listSchedules();
    final info = await _svc.readInfo();
    final clock = await _svc.readClock();

    if (!mounted) return;
    setState(() {
      _loading = false;
      if (schedules == null || info == null) {
        _error = _svc.lastError ?? 'Board unreachable. Check Wi-Fi and PoP.';
        return;
      }
      _error = null;
      _schedules = schedules;
      _devices = info.devices;
      _clockCoarse = clock?.coarse ?? false;
      _clockIso = clock?.iso;
    });
  }

  Future<void> _add() async {
    // Advisory plan gate (2026-12-05). The board runs this schedule offline, so
    // the backend never sees the creation — the app layer is the only place a
    // gate can exist for local schedules. Advisory like every other gate:
    // null entitlements (offline, signed-out, older backend) = proceed — this
    // path is deliberately usable signed-out. Signed in on a plan without
    // schedules, the upsell sheet shows instead of a doomed save.
    final ents = await readEntitlementsOrNull(ref);
    if (!mounted) return;
    if (ents != null && !ents.allows('automations.schedules')) {
      await showEntitlementLock(
        context,
        ents['automations.schedules'],
        featureLabel:
            AppLocalizations.of(context)?.schedules ?? 'Schedules',
      );
      return;
    }

    final created = await showDialog<_ScheduleDraft>(
      context: context,
      builder: (_) => _ScheduleEditorDialog(devices: _devices),
    );
    if (created == null) return;

    final idx = await _svc.addSchedule(
      hour: created.hour,
      minute: created.minute,
      daysMask: created.daysMask,
      relay: created.relay,
      on: created.on,
    );
    if (!mounted) return;
    if (idx == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            AppLocalizations.of(context)?.boardRefusedSchedule(_svc.lastError ?? '?') ??
                'Board refused the schedule: ${_svc.lastError ?? '?'}'),
      ));
      return;
    }
    await _load();
  }

  Future<void> _remove(int index) async {
    final ok = await _svc.removeSchedule(index);
    if (!mounted) return;
    if (!ok) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(
              content: Text(AppLocalizations.of(context)?.boardDidNotConfirm ??
                  'Board did not confirm.')));
      return;
    }
    await _load();
  }

  // ---- rendering -----------------------------------------------------------

  static const _dayLabels = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];

  String _daysLabel(int mask) {
    if (mask == 0x7F) return 'Every day';
    if (mask == 0) return 'One-shot';
    final out = <String>[];
    for (var i = 0; i < 7; i++) {
      if (mask & (1 << i) != 0) out.add(_dayLabels[i]);
    }
    return out.join(' ');
  }

  String _deviceForRelay(int relay) {
    for (final d in _devices) {
      if (d.channel == relay) return d.name ?? 'ch $relay';
    }
    return 'ch $relay';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: V3Colors.background,
      body: SafeArea(
        child: Column(
          children: [
            SHEAppBar(
              title: 'Board schedules',
              subtitle: _schedules.isEmpty
                  ? null
                  : '${_schedules.length} · run on the board, no internet needed',
              onBack: () => context.pop(),
              trailing: SHEIconButton(
                icon: Icons.refresh_rounded,
                semanticLabel: 'Refresh',
                onPressed: _loading ? null : _load,
              ),
            ),
            if (_clockCoarse)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(
                  children: [
                    Icon(Icons.schedule_rounded, size: 16, color: V3Colors.warning),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Board clock is not synced yet'
                        '${_clockIso != null && _clockIso != 'unset' ? ' (shows $_clockIso)' : ''} '
                        '— schedules wait for an internet time sync.',
                        style: TextStyle(color: V3Colors.warning, fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _error != null
                      ? _ErrorView(message: _error!, onRetry: _load)
                      : _schedules.isEmpty
                          ? ListView(
                              physics: const AlwaysScrollableScrollPhysics(),
                              children: [
                                SHEEmptyState(
                                  icon: Icons.schedule,
                                  tone: V3Colors.dim,
                                  title: 'No board schedules',
                                  body: 'Schedules you add here are stored on '
                                      'the board itself and keep running '
                                      'through internet outages.',
                                ),
                              ],
                            )
                          : ListView.builder(
                              padding: const EdgeInsets.only(bottom: 96),
                              itemCount: _schedules.length,
                              itemBuilder: (_, i) {
                                final s = _schedules[i];
                                final relay = s.relay;
                                final on = s.on;
                                final hour = s.hour;
                                final minute = s.minute;
                                final mask = s.daysMask;
                                return Dismissible(
                                  key: ValueKey('sched-$i-${s.index}'),
                                  direction: DismissDirection.endToStart,
                                  background: Container(
                                    color: V3Colors.error,
                                    alignment: Alignment.centerRight,
                                    padding: const EdgeInsets.only(right: 24),
                                    child: const Icon(Icons.delete_rounded,
                                        color: Colors.white),
                                  ),
                                  onDismissed: (_) => _remove(s.index),
                                  child: ListTile(
                                    leading: Icon(
                                      on
                                          ? Icons.lightbulb_rounded
                                          : Icons.lightbulb_outline_rounded,
                                      color: on ? V3Colors.primary : V3Colors.dim,
                                    ),
                                    title: Text(
                                      '${hour.toString().padLeft(2, '0')}:'
                                      '${minute.toString().padLeft(2, '0')} '
                                      '${on ? 'ON' : 'OFF'} · ${_deviceForRelay(relay)}',
                                    ),
                                    subtitle: Text(_daysLabel(mask)),
                                  ),
                                );
                              },
                            ),
            ),
          ],
        ),
      ),
      floatingActionButton: _error == null
          ? FloatingActionButton(
              backgroundColor: V3Colors.primary,
              onPressed: _devices.isEmpty ? null : _add,
              child: const Icon(Icons.add_rounded, color: Colors.white),
            )
          : null,
    );
  }
}

// =============================================================================
// Add-schedule dialog: time wheels + day chips + relay picker.
// =============================================================================

/// The add-schedule dialog's result — hour/minute/days/relay/on, built by
/// [_ScheduleEditorDialog] and consumed by [_add].
class _ScheduleDraft {
  final int hour;
  final int minute;
  final int daysMask;
  final int relay;
  final bool on;

  const _ScheduleDraft({
    required this.hour,
    required this.minute,
    required this.daysMask,
    required this.relay,
    required this.on,
  });
}

class _ScheduleEditorDialog extends StatefulWidget {
  const _ScheduleEditorDialog({required this.devices});

  final List<LocalBoardDevice> devices;

  @override
  State<_ScheduleEditorDialog> createState() => _ScheduleEditorDialogState();
}

class _ScheduleEditorDialogState extends State<_ScheduleEditorDialog> {
  int _hour = 6;
  int _minute = 30;
  int _mask = 0x7F; // every day
  bool _on = true;
  int _relay = 0;

  @override
  Widget build(BuildContext context) {
    // Writable bool devices only — the board can only schedule Power on/off.
    final schedulable = <LocalBoardDevice>[
      for (final d in widget.devices)
        if ((d.type ?? '').contains('switch') ||
            (d.name ?? '').startsWith('Light') ||
            (d.name ?? '').startsWith('Socket'))
          d,
    ];

    return AlertDialog(
      backgroundColor: V3Colors.surface,
      title: Text(AppLocalizations.of(context)?.newBoardSchedule ?? 'New board schedule'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _hour,
                      decoration: InputDecoration(
                          labelText: AppLocalizations.of(context)?.hour ?? 'Hour'),
                      items: [
                        for (var h = 0; h < 24; h++)
                          DropdownMenuItem(value: h, child: Text('$h')),
                      ],
                      onChanged: (v) => setState(() => _hour = v ?? 0),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _minute,
                      decoration: InputDecoration(
                          labelText: AppLocalizations.of(context)?.minute ?? 'Minute'),
                      items: [
                        for (var m = 0; m < 60; m += 5)
                          DropdownMenuItem(value: m, child: Text('$m')),
                      ],
                      onChanged: (v) => setState(() => _minute = v ?? 0),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<int>(
                initialValue: _relay,
                decoration: InputDecoration(
                    labelText: AppLocalizations.of(context)?.device ?? 'Device'),
                items: [
                  for (final d in schedulable)
                    DropdownMenuItem(
                      value: d.channel ?? 0,
                      child: Text(d.name ?? '?'),
                    ),
                ],
                onChanged: (v) => setState(() => _relay = v ?? 0),
              ),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(AppLocalizations.of(context)?.turnOnOffSwitch ??
                    'Turn ON (off = switch off)'),
                value: _on,
                onChanged: (v) => setState(() => _on = v),
              ),
              const SizedBox(height: 4),
              Text(AppLocalizations.of(context)?.repeat ?? 'Repeat'),
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                children: [
                  for (var d = 0; d < 7; d++)
                    FilterChip(
                      label: Text(const ['S', 'M', 'T', 'W', 'T', 'F', 'S'][d]),
                      selected: _mask & (1 << d) != 0,
                      onSelected: (sel) => setState(() {
                        _mask = sel ? (_mask | (1 << d)) : (_mask & ~(1 << d));
                      }),
                    ),
                ],
              ),
              if (_mask == 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                      AppLocalizations.of(context)?.noDaysOneShot ??
                          'No days selected = one-shot (fires once).',
                      style: const TextStyle(fontSize: 12)),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(AppLocalizations.of(context)?.cancel ?? 'Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(context).pop(_ScheduleDraft(
            hour: _hour,
            minute: _minute,
            daysMask: _mask,
            relay: _relay,
            on: _on,
          )),
          child: Text(AppLocalizations.of(context)?.add ?? 'Add'),
        ),
      ],
    );
  }
}

class _ErrorView extends StatelessWidget {
  const _ErrorView({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded, size: 48, color: V3Colors.dim),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center),
            const SizedBox(height: 12),
            FilledButton(
                onPressed: onRetry,
                child: Text(AppLocalizations.of(context)?.retry ?? 'Retry')),
          ],
        ),
      ),
    );
  }
}
