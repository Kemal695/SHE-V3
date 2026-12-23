/// Data model for the Robi NLU v4 reference implementation.
///
/// Mirrors the shapes the shipped app already logs (`VoiceAction`,
/// `Decision`, confidence) so the port is a file-by-file transplant,
/// not a rewrite. Two additions the app does not have yet:
/// [VoiceAction.help] and [Decision.respond] — see PORT-SPEC.md §4.
library;

/// The actions the grammar can produce. Same names the app logs today,
/// plus [refreshHome] — the capture #13 voice-triggered state refresh
/// ("update my home status" / "update my devices"): the app re-reads its
/// live device providers, calls `RobiAssistant.syncHome(fresh)`, then
/// speaks `RobiAssistant.statusReport()`.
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

/// The home the corpus tests run against — the exact devices the three
/// live captures used (Socket 1-3, `Tv soket`, `bedroom light`), in the
/// state of capture #3 (~18:21): Socket 3 on, everything else off.
const capture3Home = <Device>[
  Device('Socket 1', isOn: false),
  Device('Socket 2', isOn: false),
  Device('Socket 3', isOn: true),
  Device('Tv soket', isOn: false),
  Device('Bedroom light', isOn: false),
];

/// The capture #4 home: the log names Socket 2, Socket 4, Light 2 and
/// a socket GROUP (row 14 `turn on socket` -> turnOnGroup), so the
/// home had numbered sockets and numbered lights. Device STATES are
/// not in the capture log (the app's spoken answers were not
/// recorded); the fixture sets Socket 2 and Light 2 on to mirror the
/// turn-ons that executed in rows 17-19 — assertions on those rows
/// only check action + devices, so the exact states only affect the
/// spoken report text.
const capture4Home = <Device>[
  Device('Socket 1', isOn: false),
  Device('Socket 2', isOn: true),
  Device('Socket 3', isOn: false),
  Device('Socket 4', isOn: false),
  Device('Light 1', isOn: false),
  Device('Light 2', isOn: true),
];

/// The capture #5 home: the spoken report names 24 devices —
/// `bedroom light, Light 2..16, Tv soket, Socket 2..8` — so the home
/// has NO Socket 1 and NO Light 1 (the customer's numbering starts at
/// 2 for this home). Device states are the session-start state
/// (21:42:38, everything off); use [withState] to replay the state
/// AFTER the capture's turn-ons (21:45:04 Socket 2 on, 21:47:10
/// Socket 3 on) — see capture5_captures_test.dart: the report layer
/// answers with whatever state it is GIVEN, so the `None is on` lie
/// capture #5 recorded is an upstream (stale snapshot) bug, not a
/// report bug.
const capture5Home = <Device>[
  Device('Bedroom light', isOn: false),
  Device('Light 2', isOn: false),
  Device('Light 3', isOn: false),
  Device('Light 4', isOn: false),
  Device('Light 5', isOn: false),
  Device('Light 6', isOn: false),
  Device('Light 7', isOn: false),
  Device('Light 8', isOn: false),
  Device('Light 9', isOn: false),
  Device('Light 10', isOn: false),
  Device('Light 11', isOn: false),
  Device('Light 12', isOn: false),
  Device('Light 13', isOn: false),
  Device('Light 14', isOn: false),
  Device('Light 15', isOn: false),
  Device('Light 16', isOn: false),
  Device('Tv soket', isOn: false),
  Device('Socket 2', isOn: false),
  Device('Socket 3', isOn: false),
  Device('Socket 4', isOn: false),
  Device('Socket 5', isOn: false),
  Device('Socket 6', isOn: false),
  Device('Socket 7', isOn: false),
  Device('Socket 8', isOn: false),
];

/// A copy of [home] with [name]'s state set — the freshness contract
/// the app must honour: build the v4 home from LIVE device state at
/// interpret time (or refresh the snapshot after every voice
/// execution), and the report is truthful. Used by the capture-5
/// tests to replay `tell me my home status` after the capture's
/// turn-ons.
List<Device> withState(List<Device> home, String name, {required bool isOn}) =>
    [
      for (final d in home)
        d.name == name ? Device(d.name, isOn: isOn, brightness: d.brightness) : d
    ];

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

/// The list a QUESTION speaks — capture #17's "short and precise" ask
/// applied to every name list Robi reads aloud.
///
/// v8 asked "Which light?" with `Light 2, Light 3, ..., Light 6, and 10
/// more` (capture #16 12:16:23) — a 15-member class compressed to a
/// teaser the customer still cannot act on, and the phonetic layer's
/// "Did you mean the light?" read ALL 15 names uncapped (12:18:09
/// `light City`). A numbered class is ONE sentence when spoken as a
/// range: "Light 2 to Light 16". Mixed lists keep [naturalPreview], and
/// a remainder of two or fewer is always spoken in full — "and 2 more"
/// is shorter to write than to hear.
///
/// * 1 name  -> `Socket 3`
/// * 2 names -> `Socket 2 and Socket 3`
/// * numbered run (same word, consecutive) -> `Light 2 to Light 16`
/// * else    -> [naturalPreview]
String spokenList(List<String> names) {
  final sorted = sortedNatural(names);
  if (sorted.isEmpty) return '';
  if (sorted.length == 1) return sorted.first;
  if (sorted.length == 2) return '${sorted.first} and ${sorted.last}';
  final run = _numberedRun(sorted);
  if (run != null) return run;
  if (sorted.length <= 7) {
    return '${sorted.sublist(0, sorted.length - 1).join(', ')} '
        'and ${sorted.last}';
  }
  return naturalPreview(sorted);
}

/// `Light 2..Light 16` -> `Light 2 to Light 16` when every name is the
/// same single word followed by consecutive integers. Mixed classes
/// (`bedroom light`, `Tv soket`) return null and fall back to
/// [naturalPreview].
String? _numberedRun(List<String> sorted) {
  String? word;
  int? first;
  var last = -1;
  for (final name in sorted) {
    final m = RegExp(r'^(.+)\s+(\d+)$').firstMatch(name);
    if (m == null) return null;
    final w = m.group(1)!;
    final n = int.parse(m.group(2)!);
    if (word == null) {
      word = w;
      first = n;
    } else {
      if (w != word || n != last + 1) return null;
    }
    last = n;
  }
  return '$word $first to $word $last';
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
