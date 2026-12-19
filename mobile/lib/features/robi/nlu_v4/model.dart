/// Data model for the Robi NLU v4 reference implementation.
///
/// Mirrors the shapes the shipped app already logs (`VoiceAction`,
/// `Decision`, confidence) so the port is a file-by-file transplant,
/// not a rewrite. Two additions the app does not have yet:
/// [VoiceAction.help] and [Decision.respond] — see PORT-SPEC.md §4.
library;

/// The actions the grammar can produce. Same names the app logs today,
/// plus `refreshHome` (capture #13: "update my home status") — the app
/// re-reads its live device providers, syncs the assistant, then speaks
/// the FRESH report line.
enum VoiceAction {
  turnOn,
  turnOff,
  turnOnGroup,
  turnOffGroup,
  setBrightness,
  queryState,
  refreshHome,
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
// test data must not ship in the app (v5.1 package carried them in lib).
/// Orders device names the way a person reads them: `Light 2` before
/// `Light 10`.
///
/// Capture #8 spoke its lists alphabetically — the customer asked "which
/// light?" and Robi answered "Light 10, Light 11, Light 12, Light 13,
/// Light 14, and 10 more", hiding the light they were looking for (Light 2)
/// behind ten others. The device provider sorts alphabetically; everything
/// the assistant SPEAKS must be sorted [naturalCompare] instead.
int naturalCompare(String a, String b) {
  var i = 0;
  var j = 0;
  while (i < a.length && j < b.length) {
    final da = _digitAt(a, i);
    final db = _digitAt(b, j);
    if (da != null && db != null) {
      var ea = i;
      var eb = j;
      while (ea < a.length && _digitAt(a, ea) != null) {
        ea++;
      }
      while (eb < b.length && _digitAt(b, eb) != null) {
        eb++;
      }
      final na = int.parse(a.substring(i, ea));
      final nb = int.parse(b.substring(j, eb));
      if (na != nb) return na.compareTo(nb);
      i = ea;
      j = eb;
    } else {
      final cmp = a[i].toLowerCase().compareTo(b[j].toLowerCase());
      if (cmp != 0) return cmp;
      i++;
      j++;
    }
  }
  return (a.length - i).compareTo(b.length - j);
}

int? _digitAt(String s, int i) =>
    i < s.length && RegExp(r'\d').hasMatch(s[i]) ? int.parse(s[i]) : null;

/// [names] sorted for speech: `Light 2, Light 3, ... Light 16`.
List<String> sortedNatural(Iterable<String> names) =>
    List<String>.from(names)..sort(naturalCompare);

/// A spoken preview of a long list: the first [max] entries, then
/// `and N more`. Use it anywhere more than a handful of names would be
/// read out — a 16-name list is not an answer, it is a wall.
String naturalPreview(List<String> names, {int max = 5}) {
  final sorted = sortedNatural(names);
  if (sorted.length <= max) return sorted.join(', ');
  return '${sorted.take(max).join(', ')}, and ${sorted.length - max} more';
}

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
