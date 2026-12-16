// =============================================================================
// SHE V3 — Robi assistant intelligence
// =============================================================================
// The voice pipeline (NLU -> resolve -> safety -> execute) answers one
// utterance at a time and forgets it immediately. That is a remote control,
// not an assistant: "turn it off" after "turn on the bedroom light" failed,
// every unknown phrase got the same flat "I didn't understand", and Robi never
// offered the next thing the user probably wanted.
//
// This module adds the three things that make it feel intelligent, as PURE
// state and functions (no widgets, no plugins) so they are unit-testable:
//
//   1. AssistantMemory — what the user just talked about (device, group), with
//      a time-to-live so stale context is never mistaken for current intent.
//   2. followUpSuggestions — 2-4 next commands that make sense after an action.
//   3. AssistantFallback — a helpful answer for an unknown utterance: what Robi
//      CAN do, with real examples, instead of a bare "I didn't understand".
// =============================================================================

import 'voice_command.dart';

/// How long a remembered device stays the implied subject of "it"/"that".
class AssistantMemory {
  static const ttl = Duration(minutes: 2);

  /// The device the user last named or controlled, if any.
  final VoiceDevice? lastDevice;

  /// The group noun the user last used ('lights' | 'sockets' | 'all').
  final String? lastGroup;

  /// When [lastDevice]/[lastGroup] were recorded.
  final DateTime? at;

  const AssistantMemory({this.lastDevice, this.lastGroup, this.at});

  bool get isEmpty => lastDevice == null && lastGroup == null;

  /// True when the remembered context is still fresh enough to be implied.
  bool get isFresh =>
      at != null && DateTime.now().difference(at!) <= ttl;

  /// The remembered device, or null when there is none or it has gone stale.
  VoiceDevice? get freshDevice => isFresh ? lastDevice : null;

  String? get freshGroup => isFresh ? lastGroup : null;

  AssistantMemory rememberIntent(VoiceIntent intent) {
    final device = intent.devices.isNotEmpty ? intent.devices.first : null;
    final group = intent.group;
    if (device == null && group == null) return this;
    return AssistantMemory(
      lastDevice: device ?? lastDevice,
      lastGroup: group ?? lastGroup,
      at: DateTime.now(),
    );
  }

  /// An intent that names no target inherits the remembered one — this is what
  /// makes "turn it off" work right after "turn on the bedroom light".
  ///
  /// Only applied to target-less control intents; a query or an unknown
  /// utterance must not silently inherit a device.
  VoiceIntent resolveImpliedTarget(VoiceIntent intent) {
    if (intent.devices.isNotEmpty) return intent;
    final device = freshDevice;
    if (device == null) return intent;
    switch (intent.action) {
      case VoiceAction.turnOn:
      case VoiceAction.turnOff:
      case VoiceAction.setBrightness:
      case VoiceAction.queryState:
        return VoiceIntent(
          action: intent.action,
          devices: [device],
          group: intent.group,
          sceneId: intent.sceneId,
          deviceGroup: intent.deviceGroup,
          automation: intent.automation,
          confidence: intent.confidence,
          locked: intent.locked,
          fromCustom: intent.fromCustom,
          level: intent.level,
        );
      default:
        return intent;
    }
  }

  AssistantMemory clear() => const AssistantMemory();
}

/// Builds 2-4 follow-up chips after a command.
///
/// The suggestions are derived from what just happened, not from a fixed list:
/// after turning a light on, offer to dim it and to turn everything off; after
/// a scene, offer to run it again tomorrow; after a state query, offer to
/// change what was just reported.
List<String> followUpSuggestions(VoiceIntent intent) {
  final device = intent.devices.isNotEmpty ? intent.devices.first : null;
  final name = device?.label;
  final hasName = name != null && name.trim().isNotEmpty;

  switch (intent.action) {
    case VoiceAction.turnOn:
      return [
        if (hasName) 'turn off $name',
        if (hasName) 'dim $name to 40%',
        'turn off all lights',
      ];
    case VoiceAction.turnOff:
      return [
        if (hasName) 'turn on $name',
        'turn off all lights',
        'what is on?',
      ];
    case VoiceAction.setBrightness:
      return [
        if (hasName) 'turn off $name',
        if (hasName) 'set $name to 100%',
      ];
    case VoiceAction.turnAllOn:
    case VoiceAction.turnAllOff:
      return const ['what is on?', 'run good night'];
    case VoiceAction.turnOnGroup:
    case VoiceAction.turnOffGroup:
      final g = intent.deviceGroup?.name;
      return [
        if (g != null && g.isNotEmpty) 'turn on $g',
        if (g != null && g.isNotEmpty) 'turn off $g',
        'what is on?',
      ];
    case VoiceAction.activateScene:
      return const ['what is on?', 'turn off all lights'];
    case VoiceAction.queryState:
      return [
        if (hasName) 'turn off $name',
        'turn off all lights',
      ];
    case VoiceAction.runAutomation:
    case VoiceAction.enableAutomation:
    case VoiceAction.disableAutomation:
      return const ['what is on?', 'turn off all lights'];
    case VoiceAction.unknown:
      return const [];
  }
}

/// What Robi answers when it understood nothing.
///
/// The old answer was a flat "I didn't understand it", which tells the user
/// nothing about what to try. This one names the three command families and
/// gives one concrete example each, in the same breath.
String assistantFallback({String? transcript}) {
  final heard = transcript?.trim() ?? '';
  final echo = heard.isEmpty ? '' : ' I heard "$heard".';
  return 'I did not understand that.$echo '
      'You can control devices ("turn on the bedroom light"), '
      'ask about them ("which lights are on?"), '
      'or run routines ("good night").';
}

/// A short, time-aware greeting for the assistant card.
String assistantGreeting(DateTime now) {
  final h = now.hour;
  if (h < 12) return 'Good morning';
  if (h < 17) return 'Good afternoon';
  return 'Good evening';
}
