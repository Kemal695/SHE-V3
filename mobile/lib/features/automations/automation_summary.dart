// =============================================================================
// SHE V3 — Automation plain-language summary
// =============================================================================
// The automation wizard used to be a stack of controls with no statement of
// what the user was actually building: three steps of pickers, and the only
// way to check the result was to save and read the card on the list screen.
// That is the "inconsistent, not easy to use" report — the flow gave no
// running answer to "what have I just made?".
//
// This file turns the wizard's draft state into one readable sentence that is
// shown live at the top of every step:
//
//   "Every day at 18:00 · turn on Bedroom light, turn off Socket 2"
//
// It is a PURE function of the draft (no widgets, no context, no l10n side
// effects beyond the caller passing translated fragments), so it is unit
// tested directly and can never drift from what the wizard saves.
// =============================================================================

import 'automation_service.dart' show AutomationTriggerType;

/// The trigger half of an automation draft, in the wizard's own vocabulary.
class AutomationWhen {
  final AutomationTriggerType kind;
  final int hour;
  final int minute;
  final String repeat; // everyDay | weekdays | weekends
  final bool sunrise;
  final String solarEvent; // sunrise | sunset
  final String locationMode; // arrive | leave
  final int radiusM;
  final String? sourceDeviceName;
  final String sourceParam;
  final String comparator;
  final bool triggerValue;
  final String valueText;

  const AutomationWhen({
    required this.kind,
    this.hour = 6,
    this.minute = 0,
    this.repeat = 'everyDay',
    this.sunrise = false,
    this.solarEvent = 'sunrise',
    this.locationMode = 'arrive',
    this.radiusM = 200,
    this.sourceDeviceName,
    this.sourceParam = 'Power',
    this.comparator = '==',
    this.triggerValue = true,
    this.valueText = '',
  });
}

/// One "Then" entry, already described in words by the caller.
class AutomationThen {
  final String text;
  const AutomationThen(this.text);
}

/// Renders a draft as two short sentences the user can verify at a glance.
///
/// Returns `null` when the draft is still too empty to describe (no trigger
/// chosen), so the caller can show a placeholder instead of a half-sentence.
({String when, String then})? describeAutomationDraft({
  required AutomationWhen when,
  required List<AutomationThen> actions,
}) {
  final whenText = _describeWhen(when);
  if (whenText == null) return null;

  final thenParts = actions.map((a) => a.text).where((t) => t.trim().isNotEmpty).toList();
  final thenText = thenParts.isEmpty
      ? 'choose what happens'
      : _joinActions(thenParts);

  return (when: whenText, then: thenText);
}

String? _describeWhen(AutomationWhen w) {
  switch (w.kind) {
    case AutomationTriggerType.manual:
      return 'When you tap Run';
    case AutomationTriggerType.schedule:
      if (w.sunrise) {
        return 'At ${w.solarEvent}';
      }
      final time = '${_two(w.hour)}:${_two(w.minute)}';
      final repeat = switch (w.repeat) {
        'weekdays' => 'Weekdays',
        'weekends' => 'Weekends',
        _ => 'Every day',
      };
      return '$repeat at $time';
    case AutomationTriggerType.location:
      final mode = w.locationMode == 'leave' ? 'you leave home' : 'you arrive home';
      final radius = w.radiusM > 0 ? ' (within ${w.radiusM} m)' : '';
      return 'When $mode$radius';
    case AutomationTriggerType.nodeState:
      final device = w.sourceDeviceName;
      if (device == null || device.isEmpty) return 'When a device changes';
      final param = w.sourceParam == 'Power' ? '' : ' ${w.sourceParam}';
      final state = w.sourceParam == 'Power'
          ? (w.triggerValue ? 'turns on' : 'turns off')
          : '${_comparatorWord(w.comparator)} ${w.valueText}';
      return 'When $device$param $state';
  }
}

String _comparatorWord(String comparator) => switch (comparator) {
      '==' => 'equals',
      '!=' => 'does not equal',
      '>' => 'rises above',
      '<' => 'drops below',
      '>=' => 'reaches',
      '<=' => 'falls to',
      _ => 'equals',
    };

String _joinActions(List<String> parts) {
  if (parts.length == 1) return parts.first;
  return '${parts.take(parts.length - 1).join(', ')} and ${parts.last}';
}

String _two(int n) => n.toString().padLeft(2, '0');
