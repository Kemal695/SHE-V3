// =============================================================================
// SHE V3 — Command NLU (structured interpretation result)
// =============================================================================
// Spec: docs/voce command.md §5.4 and §12 (`CommandNluService`).
//
// Wraps the existing, tested parser (`voice_intent.dart`) and adds the things
// the parser never returned:
//   * the language of the utterance (am / en / mixed)
//   * the resolved device TYPE (light / socket), which the parser only knew as a
//     group noun
//   * the runner-up candidates, so ambiguity can be detected instead of the
//     highest score silently winning
//   * the normalized text alongside the original transcript
//
// It does NOT execute anything and does NOT decide whether execution is safe —
// that is `CommandSafetyPolicy`.
// =============================================================================

import '../data/amharic_normalizer.dart';
import 'voice_command.dart';
import 'device_resolver.dart';
import 'custom_voice_command.dart';

class NluResult {
  /// What the recognizer produced. Kept verbatim for diagnostics.
  final String transcript;

  /// Normalized copy used for matching.
  final String normalized;

  /// 'am' | 'en' | 'mixed' | 'unknown'
  final String language;

  final VoiceAction action;

  /// Every device this command targets ("socket 1 and light 2" -> two).
  final List<VoiceDevice> devices;
  final String? group;
  final String? sceneId;

  /// User-defined group, for [VoiceAction.turnOnGroup] / [VoiceAction.turnOffGroup].
  final VoiceGroup? deviceGroup;

  /// Automation, for the run / enable / disable actions.
  final VoiceAutomation? automation;

  /// True when the winning parse came from a user command marked "locked";
  /// the policy turns this into a confirmation.
  final bool locked;

  /// True when the winning parse came from a user-defined custom command.
  final bool fromCustom;

  /// For [VoiceAction.setBrightness]: 0..100.
  final int? level;

  /// 'light' | 'socket' | null — resolved from the group noun or the device name.
  final String? deviceType;

  final double confidence;

  /// Other devices that scored close to the winner. Non-empty means "do not
  /// guess": the user must choose.
  final List<DeviceMatch> candidates;

  const NluResult({
    required this.transcript,
    required this.normalized,
    required this.language,
    required this.action,
    this.devices = const [],
    this.group,
    this.sceneId,
    this.deviceGroup,
    this.automation,
    this.deviceType,
    this.locked = false,
    this.fromCustom = false,
    this.level,
    this.confidence = 0,
    this.candidates = const [],
  });

  /// An empty, unknown interpretation — used when a caller needs a value but
  /// has nothing pending.
  const NluResult.empty()
      : transcript = '',
        normalized = '',
        language = 'unknown',
        action = VoiceAction.unknown,
        devices = const [],
        group = null,
        sceneId = null,
        deviceGroup = null,
        automation = null,
        deviceType = null,
        locked = false,
        fromCustom = false,
        level = null,
        confidence = 0,
        candidates = const [];

  bool get isUnknown => action == VoiceAction.unknown;
  bool get isAmbiguous => candidates.length > 1;

  /// The same parse, targeted at [implied] instead of nothing.
  ///
  /// Used by the assistant memory: "turn it off" parses with no devices, and
  /// the remembered device from the previous utterance is applied here — after
  /// the parse, before the safety decision, so the decision and the executor
  /// both see the real target.
  NluResult withImpliedDevices(List<VoiceDevice> implied) => NluResult(
        transcript: transcript,
        normalized: normalized,
        language: language,
        action: action,
        devices: implied,
        group: group,
        sceneId: sceneId,
        deviceGroup: deviceGroup,
        automation: automation,
        deviceType: deviceType,
        locked: locked,
        fromCustom: fromCustom,
        level: level,
        confidence: confidence,
        candidates: candidates,
      );

  /// The first target, or null when none. Kept for callers that only care about
  /// one device.
  VoiceDevice? get device => devices.isEmpty ? null : devices.first;

  /// "Socket 1", or "Socket 1, Socket 2" for a multi-device command.
  String get deviceLabels => devices.map((d) => d.label).join(', ');

  /// The label to show/say when asking which device was meant.
  String get candidateLabels =>
      candidates.map((c) => c.device.label).join(', ');
}

class CommandNlu {
  const CommandNlu();

  /// Interpret [transcript] against the current home's devices and scenes.
  ///
  /// [latinDeviceTokens] must stay false in Amharic mode — see the header of
  /// `voice_intent.dart`. Getting this wrong makes any English-sounding
  /// utterance match a Latin device name.
  NluResult interpret(
    String transcript, {
    required List<VoiceDevice> devices,
    List<VoiceScene> scenes = const [],
    List<VoiceGroup> groups = const [],
    List<VoiceAutomation> automations = const [],
    List<CustomVoiceCommand> customCommands = const [],
    bool latinDeviceTokens = true,
    bool amharic = true,
    double ambiguityWindow = 0.05,
  }) {
    final normalized = amharicNormalizer.normalize(transcript);
    final language = amharicNormalizer.detectLanguage(transcript);

    // The parser rewrites recogniser confusions ("it's okay three on" ->
    // "socket three on") before parsing; the NLU must score devices against
    // the SAME text, or the bare-name surfacing below would see the
    // mishearing and reject what the parser already rescued.
    final matchText = latinDeviceTokens
        ? normalizeAsrConfusions(normalized)
        : normalized;

    final intent = parseVoiceIntent(
      transcript,
      devices: devices,
      scenes: scenes,
      groups: groups,
      automations: automations,
      customCommands: customCommands,
      latinDeviceTokens: latinDeviceTokens,
      amharic: amharic,
    );

    // Only a single-device command can be ambiguous. A group action ("all the
    // lights") and a scene are unambiguous by construction.
    var candidates = const <DeviceMatch>[];
    // A custom command already names an exact target, so a phrase like
    // "turn on the light" must not be re-opened as "which one?". Neither may a
    // multi-device command ("socket 1 and light 2") — each target was named.
    if (intent.devices.length == 1 && !intent.fromCustom) {
      final scored = scoreDevices(matchText, devices);
      if (scored.isNotEmpty) {
        final top = scored.first.score;
        candidates = scored
            .where((m) => top - m.score <= ambiguityWindow && m.score >= 0.6)
            .toList();
        // A single candidate is not an ambiguity — collapse it.
        if (candidates.length < 2) candidates = const [];
      }
    }

    // ---- A bare device name: a target WAS named, no action was ----------
    // Capture 2026-12-17: "socket three" and "bedroom light" were heard
    // perfectly and still rejected, because a bare name carries no verb.
    // Surface the confident, unambiguous match so the safety policy can ask
    // "on or off?" — a one-word answer then fills the action through the
    // clarification resolver. This never executes anything by itself: a bare
    // name is not permission to act.
    if (intent.isUnknown && !intent.fromCustom) {
      final scored = scoreDevices(matchText, devices);
      if (scored.isNotEmpty) {
        final best = scored.first;
        final runnerUp = scored.length > 1 ? scored[1].score : 0.0;
        if (best.score >= 0.8 && best.score - runnerUp > 0.05) {
          final named = [
            for (final m in scored)
              if (m.score >= 0.8) m.device,
          ];
          return NluResult(
            transcript: transcript,
            normalized: normalized,
            language: language,
            action: VoiceAction.unknown,
            devices: named,
            deviceType: _deviceTypeOfName(named.first),
            confidence: best.score,
          );
        }
      }
    }

    return NluResult(
      transcript: transcript,
      normalized: normalized,
      language: language,
      action: intent.action,
      devices: intent.devices,
      group: intent.group,
      sceneId: intent.sceneId,
      deviceGroup: intent.deviceGroup,
      automation: intent.automation,
      locked: intent.locked,
      fromCustom: intent.fromCustom,
      level: intent.level,
      deviceType: _deviceType(intent, devices),
      confidence: intent.confidence,
      candidates: candidates,
    );
  }

  /// 'light' / 'socket', from the group noun or the device name prefix.
  ///
  /// The firmware names its channels "Light 1..16" and "Socket 1..8", and the
  /// relay masks are built from the same split, so the prefix is the reliable
  /// signal for a single-device command.
  String? _deviceType(VoiceIntent intent, List<VoiceDevice> devices) {
    if (intent.group != null) {
      return switch (intent.group) {
        'lights' => 'light',
        'sockets' => 'socket',
        _ => null,
      };
    }
    final device = intent.device;
    if (device == null) return null;
    return _deviceTypeOfName(device);
  }

  /// The device-type prefix of a stored channel name ("Socket 3" -> socket).
  String? _deviceTypeOfName(VoiceDevice device) {
    final name = device.deviceName.toLowerCase();
    if (name.startsWith('light')) return 'light';
    if (name.startsWith('socket')) return 'socket';
    return null;
  }
}

const commandNlu = CommandNlu();
