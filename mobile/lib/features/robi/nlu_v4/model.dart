/// Data model for the Robi NLU v4 reference implementation.
///
/// Mirrors the shapes the shipped app already logs (`VoiceAction`,
/// `Decision`, confidence) so the port is a file-by-file transplant,
/// not a rewrite. Two additions the app does not have yet:
/// [VoiceAction.help] and [Decision.respond] — see PORT-SPEC.md §4.
library;

/// The actions the grammar can produce. Same names the app logs today.
enum VoiceAction {
  turnOn,
  turnOff,
  turnOnGroup,
  turnOffGroup,
  setBrightness,
  queryState,
  help,
  unknown,
}

/// What the assistant decided to do with a parse.
enum Decision { execute, clarify, reject, respond }

/// A device as the home knows it. [name] is the customer's own
/// spelling — including their typo `Tv soket`, which we keep verbatim
/// because matching must be robust to what the customer typed.
class Device {
  final String name;
  final bool isOn;
  final int? brightness; // percent, when the device supports it

  const Device(this.name, {required this.isOn, this.brightness});

  /// Words of the customer-facing name, for phonetic matching.
  /// `Tv soket` -> ['tv', 'soket'] — matching normalises spelling.
  List<String> get nameTokens =>
      name.toLowerCase().split(RegExp(r'\s+'));
}

// The live-capture fixtures live in test/features/robi/nlu_v4/fixtures.dart —
// test data must not ship in the app (v5 package carried them in lib; removed
// here to keep the repo convention).

/// The result of parsing one recogniser transcript.
class ParsedCommand {
  final VoiceAction action;
  final List<String> devices; // home device names, never ASR strings
  final Decision decision;
  final double confidence;

  /// Spoken text for clarify/respond decisions; null otherwise.
  final String? spoken;

  /// For status reports: filter devices by this state ('on'/'off'),
  /// or null for the full report. `count` is a report shape too.
  final String? reportFilter;
  final bool reportCount;

  /// Which layer produced this parse (for the log line the runbook
  /// greps): 'grammar' | 'status' | 'conversational' | 'phonetic'.
  final String layer;

  /// True when the device was identified by sound-matching rather than
  /// an exact hit. Executions via this flag deserve their own metric.
  final bool viaPhoneticRescue;

  const ParsedCommand({
    required this.action,
    required this.devices,
    required this.decision,
    required this.confidence,
    this.spoken,
    this.reportFilter,
    this.reportCount = false,
    required this.layer,
    this.viaPhoneticRescue = false,
  });

  /// The app's current reject shape: no action, confidence 0.00,
  /// spoken line "I heard ... but didn't understand it."
  factory ParsedCommand.reject(String heard, {String layer = 'reject'}) =>
      ParsedCommand(
        action: VoiceAction.unknown,
        devices: const [],
        decision: Decision.reject,
        confidence: 0.00,
        spoken:
            "I heard '$heard' but didn't understand it.",
        layer: layer,
      );
}
