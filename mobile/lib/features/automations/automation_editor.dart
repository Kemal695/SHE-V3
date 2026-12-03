// =============================================================================
// SHE V3 — Automation editor dialog
// =============================================================================
// Trigger: MANUAL | SCHEDULE (cron) | NODE_STATE (device.param comparator value)
// Action:  WRITE_PARAM — pick a device and choose on/off.
// ACTIVATE_SCENE / NOTIFICATION are accepted by the backend but have no editor yet.

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/v3_design_tokens.dart';
import '../../core/entitlements/entitlement_service.dart';
import 'automation_service.dart';
import '../scenes/scene_service.dart'
    show homeDevicesProvider, SceneDeviceOption;
import '../../l10n/app_localizations.dart';

/// Result handed back to the screen.
class AutomationEditorResult {
  final String name;
  final Map<String, Object> trigger;
  final List<AutomationActionDraft> actions;

  const AutomationEditorResult({
    required this.name,
    required this.trigger,
    required this.actions,
  });
}

class AutomationEditorDialog extends ConsumerStatefulWidget {
  final String homeId;
  final Automation? existing;

  const AutomationEditorDialog({
    super.key,
    required this.homeId,
    this.existing,
  });

  @override
  ConsumerState<AutomationEditorDialog> createState() =>
      _AutomationEditorDialogState();
}

class _AutomationEditorDialogState
    extends ConsumerState<AutomationEditorDialog> {
  static const List<String> _comparators = ['==', '!=', '>', '>=', '<', '<='];

  late final TextEditingController _nameCtrl;
  late final TextEditingController _cronCtrl;

  AutomationTriggerType _trigger = AutomationTriggerType.manual;
  String _paramName = 'Power';
  String _comparator = '==';
  bool _triggerValue = true;

  SceneDeviceOption? _sourceDevice;
  SceneDeviceOption? _actionDevice;
  bool _actionPower = true;
  bool _saving = false;

  /// True when the current Schedule trigger's cron text looks parseable.
  /// Lets the editor show inline validation instead of waiting for the backend
  /// to reject it (which still happens — this is a UX guard, not a security one).
  bool _cronIsValid = true;

  /// Schedule picker state. A raw cron string is accurate but meaningless to most
  /// people — "0 6 * * *" does not obviously say "every day at 06:00". The picker
  /// drives these, and [_cronFromPicker] derives the cron, so the user never has
  /// to read cron unless they deliberately choose Custom.
  int _schedHour = 6;
  int _schedMinute = 0;

  /// everyDay | weekdays | weekends | custom
  String _repeat = 'everyDay';

  /// A cron field may be: "*", a number (0-59), a range "a-b", a step "a-b/k",
  /// a list "a,b,c", or "*/k". Names for month/weekday are not allowed here
  /// (kept the editor to digits-only for clarity). 5 fields separated by spaces.
  static final RegExp _cronFieldPattern = RegExp(r'^[\d\*\/\,\-]+$');

  bool _looksLikeValidCron(String expr) {
    final t = expr.trim();
    if (t.isEmpty) return false;
    if (t.split(RegExp(r'\s+')).length != 5) return false;
    return t
        .split(RegExp(r'\s+'))
        .every((f) => f.isNotEmpty && _cronFieldPattern.hasMatch(f));
  }

  /// Builds a 5-field cron from the friendly picker.
  String _cronFromPicker() {
    final dayField = switch (_repeat) {
      'weekdays' => '1-5',      // Mon–Fri
      'weekends' => '0,6',      // Sun + Sat
      _ => '*',                 // everyDay (and custom falls back to *)
    };
    return '$_schedMinute $_schedHour * * $dayField';
  }

  /// "06:00" — 24-hour, matching the cron the backend expects.
  String get _timeLabel =>
      '${_schedHour.toString().padLeft(2, '0')}:${_schedMinute.toString().padLeft(2, '0')}';

  String get _repeatLabel => switch (_repeat) {
        'weekdays' => 'on weekdays',
        'weekends' => 'on weekends',
        'custom' => '',
        _ => 'every day',
      };

  /// Localised label for a trigger type (the model's `label` getter is
  /// English-only; MOB-13 maps it here where a BuildContext exists).
  String _triggerLabel(AutomationTriggerType t) {
    final l10n = AppLocalizations.of(context);
    return switch (t) {
      AutomationTriggerType.manual =>
        l10n?.triggerManual ?? 'Manual (tap to run)',
      AutomationTriggerType.schedule => l10n?.scheduleLabel ?? 'Schedule',
      AutomationTriggerType.nodeState =>
        l10n?.triggerDeviceChange ?? 'When a device changes',
      AutomationTriggerType.location => l10n?.location ?? 'Location',
    };
  }

  /// The whole rule in one plain sentence, so the user can confirm what they built
  /// before saving rather than decoding a cron expression afterwards.
  String _summary() {
    final l10n = AppLocalizations.of(context);
    final when = _trigger == AutomationTriggerType.schedule
        ? 'At $_timeLabel ${_repeatLabel}'.trim()
        : _trigger == AutomationTriggerType.manual
            ? (l10n?.whenYouTapRun ?? 'When you tap Run')
            : (l10n?.whenDeviceChanges(
                    _sourceDevice?.shownName ??
                        l10n?.aDevice ??
                        'a device') ??
                'When ${_sourceDevice?.shownName ?? 'a device'} changes');

    final action = _actionDevice == null
        ? (l10n?.doNothing ?? 'do nothing')
        : (l10n?.turnDevice(
                _actionDevice!.shownName,
                _actionPower
                    ? (l10n?.onWord ?? 'on')
                    : (l10n?.offWord ?? 'off')) ??
            'turn ${_actionDevice!.shownName} ${_actionPower ? 'on' : 'off'}');

    return '$when → $action';
  }

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    _nameCtrl = TextEditingController(text: e?.name ?? '');
    _cronCtrl = TextEditingController(text: e?.cron ?? '0 6 * * *');
    _cronIsValid = _looksLikeValidCron(_cronCtrl.text);
    // Re-validate on every keystroke so the Save button / helper text react live.
    _cronCtrl.addListener(() {
      final v = _looksLikeValidCron(_cronCtrl.text);
      if (v != _cronIsValid) setState(() => _cronIsValid = v);
    });
    if (e != null) {
      _trigger = e.triggerType;
      _paramName = (e.trigger['param_name'] as String?) ?? 'Power';
      _comparator = (e.trigger['comparator'] as String?) ?? '==';
      _triggerValue = e.trigger['value'] == true;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadDevices());
  }

  Future<void> _loadDevices() async {
    try {
      final devices =
          await ref.read(homeDevicesProvider(widget.homeId).future);
      if (!mounted || devices.isEmpty) return;
      final e = widget.existing;
      final sourceId = e?.trigger['node_device_id'] as String?;
      final sourceName = e?.trigger['device_name'] as String?;
      final actionCfg =
          e?.rules.where((r) => r.type == 'WRITE_PARAM').firstOrNull;
      final actionId = actionCfg?.config['node_device_id'] as String?;
      final actionName = actionCfg?.config['device_name'] as String?;
      setState(() {
        // Prefer a controllable switch for the default action — Diagnostics/OTA
        // make no sense to "switch" and confusingly the backend often lists them
        // first. Same idea applies to the trigger source.
        final firstSwitch = devices.firstWhere(
          (d) => d.isSwitch,
          orElse: () => devices.first,
        );
        _sourceDevice = _match(devices, sourceId, sourceName) ?? firstSwitch;
        _actionDevice = _match(devices, actionId, actionName) ?? firstSwitch;
        final cfg =
            e?.rules.where((r) => r.type == 'WRITE_PARAM').firstOrNull;
        final params = (cfg?.config['params'] as Map? ?? const {});
        _actionPower = params['Power'] == true;
      });
    } catch (_) {
      // Devices unavailable — editor still opens with empty pickers.
    }
  }

  /// Resolve a stored device reference to a live device.
  ///
  /// Prefers the stable `node_device_id`, so a device that has since been
  /// RENAMED still resolves (and the editor shows its current name). Falls back
  /// to the legacy stored name for automations saved before ids were recorded.
  SceneDeviceOption? _match(
      List<SceneDeviceOption> devices, String? id, String? name) {
    if (id != null && id.isNotEmpty) {
      for (final d in devices) {
        if (d.deviceId == id) return d;
      }
    }
    if (name == null) return null;
    for (final d in devices) {
      if (d.deviceName == name) return d;
    }
    return null;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _cronCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Re-entrancy guard. The entitlement check below awaits before _saving is
    // set, so without this a fast double-tap could run the whole save twice.
    if (_saving) return;
    final name = _nameCtrl.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(AppLocalizations.of(context)?.pleaseNameAutomation ??
                'Please give the automation a name')),
      );
      return;
    }
    // Client-side guard so a malformed cron (e.g. "0 609", the shape that left a
    // rule permanently dead) never reaches the backend. The backend validates too
    // — this just gives instant feedback instead of a failed round-trip.
    if (_trigger == AutomationTriggerType.schedule && !_cronIsValid) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            AppLocalizations.of(context)?.cronNeedsFiveFields ??
                'Cron needs 5 fields — minute hour day-of-month month day-of-week, '
                'e.g. "0 6 * * *" for daily at 06:00',
          ),
        ),
      );
      return;
    }

    // Entitlement pre-check. The backend enforces automations.schedules and
    // automations.sensor_triggers at its own enforcement point, so this is not
    // the gate — it is the difference between "saved" and a 403 after a spinner.
    // Advisory only: if the list cannot be loaded, the request goes out and the
    // server decides.
    final ents = await readEntitlementsOrNull(ref);
    if (ents != null) {
      if (_trigger == AutomationTriggerType.schedule &&
          !ents.allows('automations.schedules')) {
        if (mounted) {
          await showEntitlementLock(context, ents['automations.schedules'],
              featureLabel: 'scheduled automations');
        }
        return;
      }
      if (_trigger == AutomationTriggerType.nodeState &&
          !ents.allows('automations.sensor_triggers')) {
        if (mounted) {
          await showEntitlementLock(context, ents['automations.sensor_triggers'],
              featureLabel: 'sensor-triggered automations');
        }
        return;
      }
    }

    final Map<String, Object> trigger = switch (_trigger) {
      AutomationTriggerType.schedule => {
          'type': 'SCHEDULE',
          // Custom keeps whatever was typed; otherwise the picker is the source
          // of truth so the two can never disagree.
          'cron': _repeat == 'custom'
              ? _cronCtrl.text.trim()
              : _cronFromPicker(),
        },
      AutomationTriggerType.nodeState => {
          'type': 'NODE_STATE',
          'node_id': _sourceDevice?.nodeId ?? '',
          'device_name': _sourceDevice?.deviceName ?? '',
          // Stable id — the backend prefers it, so a later rename cannot orphan
          // this trigger (the bug where an automation kept the OLD device name).
          if ((_sourceDevice?.deviceId ?? '').isNotEmpty)
            'node_device_id': _sourceDevice!.deviceId,
          'param_name': _paramName,
          'comparator': _comparator,
          'value': _triggerValue,
        },
      AutomationTriggerType.manual => {'type': 'MANUAL'},
      // The wizard owns the location UI; this older editor has no controls for
      // it, so it preserves the existing values rather than inventing defaults.
      AutomationTriggerType.location => {
          'type': 'LOCATION',
          'mode': (widget.existing?.trigger['mode'] as String?) ?? 'arrive',
          'radius_m':
              (widget.existing?.trigger['radius_m'] as num?)?.toInt() ?? 200,
        },
    };

    final actions = <AutomationActionDraft>[];
    if (_actionDevice != null) {
      actions.add(
        AutomationActionDraft(
          nodeId: _actionDevice!.nodeId,
          deviceName: _actionDevice!.deviceName,
          nodeDeviceId: _actionDevice!.deviceId,
          params: {'Power': _actionPower},
        ),
      );
    }

    setState(() => _saving = true);
    try {
      if (!mounted) return;
      Navigator.pop(
        context,
        AutomationEditorResult(
          name: name,
          trigger: trigger,
          actions: actions,
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final devicesAsync = ref.watch(homeDevicesProvider(widget.homeId));

    return AlertDialog(
      backgroundColor: V3Colors.surface,
      title: Text(
        widget.existing == null
            ? (AppLocalizations.of(context)?.newAutomation ?? 'New automation')
            : (AppLocalizations.of(context)?.editAutomation ?? 'Edit automation'),
        style:  TextStyle(color: V3Colors.textPrimary),
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _nameCtrl,
                style:  TextStyle(color: V3Colors.textPrimary),
                decoration:  InputDecoration(
                  labelText: AppLocalizations.of(context)?.nameLabel ?? 'Name',
                  labelStyle: TextStyle(color: V3Colors.textSecondary),
                ),
              ),
              const SizedBox(height: V3Spacing.md),
              Text(
                AppLocalizations.of(context)?.whenWord ?? 'When',
                style: TextStyle(color: V3Colors.textSecondary, fontSize: 12),
              ),
              DropdownButton<AutomationTriggerType>(
                value: _trigger,
                dropdownColor: V3Colors.surface,
                style:  TextStyle(color: V3Colors.textPrimary),
                items: AutomationTriggerType.values
                    .map(
                      (t) => DropdownMenuItem<AutomationTriggerType>(
                        value: t,
                        child: Text(_triggerLabel(t)),
                      ),
                    )
                    .toList(),
                onChanged: (v) =>
                    setState(() => _trigger = v ?? AutomationTriggerType.manual),
              ),
              if (_trigger == AutomationTriggerType.schedule)
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon:  Icon(Icons.schedule,
                                size: 16, color: V3Colors.primary),
                            label: Text(
                                AppLocalizations.of(context)?.atTime(_timeLabel) ?? 'At $_timeLabel',
                                style: TextStyle(
                                    color: V3Colors.textPrimary)),
                            onPressed: () async {
                              final picked = await showTimePicker(
                                context: context,
                                initialTime: TimeOfDay(
                                    hour: _schedHour, minute: _schedMinute),
                              );
                              if (picked != null && mounted) {
                                setState(() {
                                  _schedHour = picked.hour;
                                  _schedMinute = picked.minute;
                                  _cronCtrl.text = _cronFromPicker();
                                  _cronIsValid = true;
                                });
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: V3Spacing.sm),
                        DropdownButton<String>(
                          value: _repeat,
                          dropdownColor: V3Colors.surface,
                          style:  TextStyle(color: V3Colors.textPrimary),
                          items: [
                            DropdownMenuItem(
                                value: 'everyDay',
                                child: Text(
                                    AppLocalizations.of(context)?.everyDay ?? 'Every day')),
                            DropdownMenuItem(
                                value: 'weekdays',
                                child: Text(
                                    AppLocalizations.of(context)?.weekdays ?? 'Weekdays')),
                            DropdownMenuItem(
                                value: 'weekends',
                                child: Text(
                                    AppLocalizations.of(context)?.weekends ?? 'Weekends')),
                            DropdownMenuItem(
                                value: 'custom',
                                child: Text(
                                    AppLocalizations.of(context)?.customCron ?? 'Custom cron')),
                          ],
                          onChanged: (v) => setState(() {
                            _repeat = v ?? 'everyDay';
                            _cronCtrl.text = _cronFromPicker();
                            _cronIsValid = true;
                          }),
                        ),
                      ],
                    ),
                    // Raw cron is only surfaced for people who ask for it — it is
                    // accurate but unreadable, which was the original confusion.
                    if (_repeat == 'custom') ...[
                      const SizedBox(height: V3Spacing.sm),
                      TextField(
                        controller: _cronCtrl,
                        style:  TextStyle(color: V3Colors.textPrimary),
                        decoration: InputDecoration(
                          labelText: AppLocalizations.of(context)?.cronLabel ??
                              'Cron (min hour day month weekday)',
                          hintText: '0 6 * * *',
                          labelStyle:
                               TextStyle(color: V3Colors.textSecondary),
                          hintStyle:
                               TextStyle(color: V3Colors.textSecondary),
                          errorText: _cronIsValid
                              ? null
                              : (AppLocalizations.of(context)?.cronNeedsFiveFieldsShort ??
                                  'Needs 5 fields, e.g. "0 6 * * *"'),
                          errorStyle:  TextStyle(
                              color: V3Colors.error, fontSize: 11),
                        ),
                      ),
                    ],
                  ],
                ),
              if (_trigger == AutomationTriggerType.nodeState)
                devicesAsync.when(
                  loading: () =>
                       CircularProgressIndicator(color: V3Colors.primary),
                  error: (e, _) => Text(
                    AppLocalizations.of(context)?.devicesUnavailable(e.toString()) ??
                        'Devices unavailable: $e',
                    style:  TextStyle(color: V3Colors.error),
                  ),
                  data: (devices) {
                    if (devices.isEmpty) {
                      return  Text(
                        AppLocalizations.of(context)?.noDevicesFoundHome ??
                            'No devices found in this home.',
                        style: TextStyle(color: V3Colors.textSecondary),
                      );
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DropdownButton<SceneDeviceOption>(
                          value: _sourceDevice,
                          dropdownColor: V3Colors.surface,
                          style:  TextStyle(color: V3Colors.textPrimary),
                          items: devices
                              .map(
                                (d) => DropdownMenuItem<SceneDeviceOption>(
                                  value: d,
                                  child: Text(d.label),
                                ),
                              )
                              .toList(),
                          onChanged: (v) => setState(() => _sourceDevice = v),
                        ),
                        Row(
                          children: [
                            Expanded(
                              child: TextField(
                                controller: TextEditingController(
                                    text: _paramName),
                                style:  TextStyle(
                                    color: V3Colors.textPrimary),
                                decoration:  InputDecoration(
                                  labelText: AppLocalizations.of(context)?.paramLabel ?? 'Param',
                                  labelStyle: TextStyle(
                                      color: V3Colors.textSecondary),
                                ),
                                onChanged: (v) => _paramName = v,
                              ),
                            ),
                            const SizedBox(width: V3Spacing.sm),
                            DropdownButton<String>(
                              value: _comparator,
                              dropdownColor: V3Colors.surface,
                              style:
                                   TextStyle(color: V3Colors.textPrimary),
                              items: _comparators
                                  .map(
                                    (c) => DropdownMenuItem<String>(
                                      value: c,
                                      child: Text(c),
                                    ),
                                  )
                                  .toList(),
                              onChanged: (v) =>
                                  setState(() => _comparator = v ?? '=='),
                            ),
                          ],
                        ),
                        Row(
                          children: [
                             Text(AppLocalizations.of(context)?.matchesWord ?? 'matches',
                                style: TextStyle(
                                    color: V3Colors.textSecondary)),
                            const SizedBox(width: V3Spacing.sm),
                            Switch(
                              value: _triggerValue,
                              // `activeColor` is deprecated since Flutter 3.31.
                              activeThumbColor: V3Colors.primary,
                              onChanged: (v) =>
                                  setState(() => _triggerValue = v),
                            ),
                            Text(
                                _triggerValue
                                    ? (AppLocalizations.of(context)?.onLabel ?? 'On')
                                    : (AppLocalizations.of(context)?.offLabel ?? 'Off'),
                                style:  TextStyle(
                                    color: V3Colors.textPrimary)),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              Divider(color: V3Colors.border),
              const SizedBox(height: V3Spacing.sm),
               Text(
                AppLocalizations.of(context)?.thenSwitch ?? 'Then switch',
                style: TextStyle(color: V3Colors.textSecondary, fontSize: 12),
              ),
              devicesAsync.when(
                loading: () => const SizedBox.shrink(),
                error: (_, __) => const SizedBox.shrink(),
                data: (devices) {
                  if (devices.isEmpty) return const SizedBox.shrink();
                  // Two lines, not one — a single Row with DropdownButton (intrinsic
                  // width from the longest label, e.g. "Diagnostics · SHE-8-AE5328") +
                  // Switch + label overflowed by ~49 px. Putting the dropdown on its
                  // own line and the toggle below guarantees it fits any device.
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      DropdownButton<SceneDeviceOption>(
                        value: _actionDevice,
                        dropdownColor: V3Colors.surface,
                        isExpanded: true,
                        style:  TextStyle(color: V3Colors.textPrimary),
                        items: devices
                            .map(
                              (d) => DropdownMenuItem<SceneDeviceOption>(
                                value: d,
                                child: Text(d.label),
                              ),
                            )
                            .toList(),
                        onChanged: (v) => setState(() => _actionDevice = v),
                      ),
                      Row(
                        children: [
                          Switch(
                            value: _actionPower,
                            activeThumbColor: V3Colors.primary,
                            onChanged: (v) => setState(() => _actionPower = v),
                          ),
                          Text(_actionPower ? 'On' : 'Off',
                              style:  TextStyle(
                                  color: V3Colors.textPrimary)),
                        ],
                      ),
                    ],
                  );
                },
              ),
              Divider(color: V3Colors.border),
              const SizedBox(height: V3Spacing.sm),
              // Plain-language preview. The whole point is that the user can
              // confirm the rule reads correctly BEFORE saving, instead of
              // decoding a cron expression after the fact.
              Text(
                _summary(),
                style:  TextStyle(
                  color: V3Colors.primary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: Text(
            AppLocalizations.of(context)?.cancel ?? 'Cancel',
            style: TextStyle(color: V3Colors.textSecondary),
          ),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: V3Colors.primary,
            // See app.dart: a local backgroundColor also overrides the disabled
            // colours, so a disabled button would still look live.
            disabledBackgroundColor: V3Colors.primary.withValues(alpha: 0.18),
            disabledForegroundColor:
                V3Colors.textSecondary.withValues(alpha: 0.5),
          ),
          onPressed: _saving ? null : _save,
          child: _saving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : Text(AppLocalizations.of(context)?.save ?? 'Save',
                  style: const TextStyle(color: Colors.white)),
        ),
      ],
    );
  }
}