/// The deterministic grammar core — the shapes the app already gets
/// right today, reproduced so the corpus tests can prove v4 never
/// regresses them. Behavioural source: the three live captures.
///
/// Shapes, with the capture rows that pin each:
///   `turn on socket three`  -> turnOn Socket 3      (3-1)
///   `bedroom light on`      -> turnOn Bedroom light (1-2)
///   `please okay three on`  -> turnOn Socket 3      (3-10, alias)
///   `turn on socket`        -> turnOnGroup          (2-7, 3-3)
///   `on socket`             -> turnOnGroup          (3-5)
///   `is Socket to (on)`     -> queryState Socket 2  (3-9, 3-19)
///   `is okay Siri (on)`     -> queryState Socket 3  (4-1, 4-2 — the
///                            alias below now PRESERVES the question
///                            marker, so a question is answered,
///                            never executed as a command)
///   `socket three` (bare)   -> clarify on/off       (3-8 via alias)
///   `sockets to`            -> clarify — NEVER
///                            setBrightness          (2-1, PR #112)
///
/// The PR #112 exact-string alias table is kept as normalisation
/// rules (behavioural parity), but the generalisation work is done by
/// the phonetic layer in phonetics.dart — new mishearings of the same
/// sound never need a new entry.
library;

import 'model.dart';
import 'phonetics.dart';

/// Leading/filler words safe to strip anywhere EXCEPT numbers.
const _fillers = {
  'hey', 'robi', 'please', 'the', 'a', 'an', 'and', 'also', 'just',
  'can', 'you', 'will', 'could', 'would', 'now', 'my', 'at',
};

/// PR #112 alias families, expressed as token rules (longest first).
/// Each entry cites the capture row that produced it.
///
/// Capture #17 adds two things, both from the customer's own words:
///
/// * the recogniser also emits `ok` (not only `okay`) — "is socket 2
///   on?" came back as `its ok two`;
/// * the `its/ok` family with NO on/off verb is a QUESTION, not a
///   command: `its ok two` = "is socket two on?" — so it rewrites to
///   `is socket two` and the state gets ANSWERED, not asked back.
///   The verb form stays a command (`it's okay three on` -> `socket
///   three on` -> turnOn, capture #1 row 3), and the `is`-led form
///   ALWAYS keeps its question marker (capture #4 rows 1-2 — PR
///   #114: a question must never execute).
const _aliasFamilies = <_AliasRule>[
  // `it's okay three on` (1-3), `it's okay too` (3-23),
  // `he's okay to` (3-8), `he's okay for` (4-6)
  _AliasRule(['its', 'okay'], ['socket'], questionUnlessVerb: true),
  _AliasRule(['its', 'ok'], ['socket'], questionUnlessVerb: true),
  // PR #114, capture #4 rows 1-2: `is okay Siri (on)` = "is socket
  // three (on)" — a QUESTION. Rewriting to bare `socket` destroyed
  // the question marker, so `is X on` shapes fell through to the
  // device-first command shapes (in the shipped app that executed a
  // turn-on for a question, 4-2). The `is` is KEPT so the
  // is-question shape answers instead of acting — with or without a
  // verb (capture #17: `is ok two` = "is socket two on").
  _AliasRule(['is', 'okay'], ['is', 'socket']),
  _AliasRule(['is', 'ok'], ['is', 'socket']),
  _AliasRule(['hes', 'okay'], ['socket']),
  // `so get three` (1-4), `also get three` (3-2) — `also` is a filler,
  // so the rule sees `get three`.
  _AliasRule(['get'], ['socket']),
  _AliasRule(['cat'], ['socket']),
  // `okay five` (2-8), `it's okay at 5:00` (2-9)
  _AliasRule(['okay'], ['socket']),
];

class _AliasRule {
  final List<String> pattern; // token sequence (after s-stripping)
  final List<String> rewrite; // tokens to substitute

  /// True for the `it's ok(ay)` family: when the tokens AFTER the
  /// pattern carry no on/off verb, the rewrite becomes the QUESTION
  /// form (`is socket`) instead of the bare class word — capture #17:
  /// `its ok two` is the customer's "is socket two on?" and must be
  /// answered, not asked back.
  final bool questionUnlessVerb;
  const _AliasRule(this.pattern, this.rewrite, {this.questionUnlessVerb = false});
}

/// Normalised utterance: lowercase, punctuation gone, apostrophes
/// deleted (`it's` -> `its`), PR #112 aliases applied. By default the
/// filler words are stripped for the GRAMMAR. The phonetic layer calls
/// with [stripFillers] = false — fillers like `also` carry real
/// evidence (`also get` hides the `s` of `socket`).
List<String> normalise(String utterance, {bool stripFillers = true}) {
  var t = utterance
      .toLowerCase()
      .replaceAll("'", '')
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return const [];
  var tokens = stripFillers
      ? t.split(' ').where((w) => !_fillers.contains(w)).toList()
      : t.split(' ');

  // Alias families: rewrite pattern -> class word, keep the rest.
  // Applied only to SHORT, command-shaped utterances: `cat` in `the
  // cat sat on the mat` is a cat, not a socket. Longer utterances
  // still reach the guarded phonetic layer.
  if (tokens.length <= 5) {
    for (final rule in _aliasFamilies) {
      tokens = _applyAlias(tokens, rule);
    }
  }
  return tokens;
}

List<String> _applyAlias(List<String> tokens, _AliasRule rule) {
  final out = <String>[];
  var i = 0;
  while (i < tokens.length) {
    var hit = true;
    for (var j = 0; j < rule.pattern.length; j++) {
      if (i + j >= tokens.length || tokens[i + j] != rule.pattern[j]) {
        hit = false;
        break;
      }
    }
    if (hit) {
      var rewrite = rule.rewrite;
      if (rule.questionUnlessVerb) {
        // Capture #17: `its ok two` (no on/off anywhere) is the
        // customer's "is socket two on?" — keep the question marker
        // so the is-question shape answers the state. With a verb
        // (`it's okay three on`) it stays the command shape.
        final rest = tokens.sublist(i + rule.pattern.length);
        final hasVerb = rest.any((t) => t == 'on' || t == 'off');
        if (!hasVerb) rewrite = ['is', 'socket'];
      }
      out.addAll(rewrite);
      i += rule.pattern.length;
    } else {
      out.add(tokens[i]);
      i++;
    }
  }
  return out;
}

/// Resolve a device exactly from [tokens] starting at [start].
/// Returns the device and how many tokens it consumed, or null.
/// Handles `socket three` (class + number word) and full names
/// (`bedroom light`, `tv soket` — spelling-exact, like the app).
({Device device, int consumed})? resolveExact(
    List<Device> home, List<String> tokens, int start) {
  // Try the longest name first (two-token names beat class words).
  for (final d in home) {
    final name = d.nameTokens;
    if (start + name.length <= tokens.length) {
      var ok = true;
      for (var j = 0; j < name.length; j++) {
        if (tokens[start + j] != name[j]) {
          ok = false;
          break;
        }
      }
      if (ok) return (device: d, consumed: name.length);
    }
  }
  // --- class word + number word: `socket three`, `socket 3`.
  //     Tolerates the plural (`sockets three`) — the recogniser and
  //     the user both say it.
  if (start + 1 < tokens.length) {
    final cls = _singularize(tokens[start]);
    final n = numberFor(tokens[start + 1]);
    if (n != null) {
      for (final d in home) {
        final words = d.nameTokens;
        if (words.length == 2 && words[0] == cls) {
          if (int.tryParse(words[1]) == n) {
            return (device: d, consumed: 2);
          }
        }
      }
    }
  }
  return null;
}

/// Spoken numbers 0-100 (`fifty` -> 50, `seventy five` -> 75).
int? parseSpokenNumber(String a, [String? b]) {
  const units = {
    'zero': 0, 'one': 1, 'two': 2, 'three': 3, 'four': 4, 'five': 5,
    'six': 6, 'seven': 7, 'eight': 8, 'nine': 9, 'ten': 10,
    'eleven': 11, 'twelve': 12, 'thirteen': 13, 'fourteen': 14,
    'fifteen': 15, 'sixteen': 16, 'seventeen': 17, 'eighteen': 18,
    'nineteen': 19, 'twenty': 20, 'thirty': 30, 'forty': 40,
    'fifty': 50, 'sixty': 60, 'seventy': 70, 'eighty': 80,
    'ninety': 90, 'hundred': 100,
  };
  final x = units[a] ?? int.tryParse(a);
  if (x == null) return null;
  if (b == null) return x;
  final y = units[b] ?? int.tryParse(b);
  if (y == null || y >= 10) return x;
  if (x == 100) return y == 0 ? 100 : null; // `one hundred` alone
  if (x >= 20 && x % 10 == 0) return x + y; // `seventy five` -> 75
  return x;
}

/// The parse entry point used by the pipeline after normalisation.
/// [viaPhonetic] switches the confidence and tags the result.
ParsedCommand parseShapes(
  List<Device> home,
  List<String> tokens, {
  bool viaPhonetic = false,
}) {
  final conf = viaPhonetic ? 0.75 : 0.82;
  final tag = viaPhonetic;

  // --- brightness first: explicit verb or explicit percent only
  //     (PR #112 goal 1: `sockets to` must never set brightness).
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i] == 'set' || tokens[i] == 'dim' || tokens[i] == 'make') {
      final d = _findDeviceFrom(home, tokens, i + 1);
      if (d != null) {
        final rest = tokens.sublist(d.at + d.consumed);
        if (rest.isNotEmpty && rest[0] == 'to' && rest.length > 1) {
          final lvl = parseSpokenNumber(rest[1],
              rest.length > 2 ? rest[2] : null);
          if (lvl != null && lvl >= 0 && lvl <= 100) {
            return ParsedCommand(
              action: VoiceAction.setBrightness,
              devices: [d.device.name],
              decision: Decision.execute,
              confidence: viaPhonetic ? 0.75 : 0.85,
              layer: viaPhonetic ? 'phonetic' : 'grammar',
              viaPhoneticRescue: tag,
            );
          }
        }
      }
    }
  }
  for (var i = 0; i + 1 < tokens.length; i++) {
    final lvl = parseSpokenNumber(tokens[i], tokens[i + 1]);
    if (tokens.contains('percent') && lvl != null) {
      final d = _findDeviceFrom(home, tokens, 0);
      if (d != null) {
        return ParsedCommand(
          action: VoiceAction.setBrightness,
          devices: [d.device.name],
          decision: Decision.execute,
          confidence: 0.85,
          layer: 'grammar',
        );
      }
    }
  }

  // --- whole-home FIRST: `turn on all devices` / `turn everything
  //     off`. Capture #13: the customer said `turn on all device` and
  //     `turn off all device` twice; both fell through to phonetic
  //     noise because `device` is not a class word. A whole-home mass
  //     toggle is a QUESTION first — 24 devices switching on one
  //     misheard word is not a premium experience. `yes` executes,
  //     `no` cancels (see ClarificationSession rule 0).
  final wholeHome = _wholeHomeCommand(home, tokens);
  if (wholeHome != null) return wholeHome;

  // --- question FIRST: `is <device> (on)?` — capture #3 rows 9, 19,
  //     20, 22 prove the is-question must win over device-first
  //     (`is TV socket on` is a question, never a turn-on).
  if (tokens.isNotEmpty &&
      (tokens[0] == 'is' || tokens[0] == 'whats' || tokens[0] == 'what')) {
    final d = _findDeviceFrom(home, tokens, 1);
    if (d != null) {
      // Capture #16 (12:17:29): `it's okay to 7` — after the alias the
      // question shape resolved `socket to` (Socket 2) and threw away
      // the trailing SEVEN the customer said. A trailing digit beats
      // a number folded inside an alias, here too.
      final target = _trailingInstanceAfter(
          home, d.device, tokens.sublist(d.at + d.consumed));
      return ParsedCommand(
        action: VoiceAction.queryState,
        devices: [target.name],
        decision: Decision.execute,
        confidence: viaPhonetic ? 0.75 : 0.90,
        layer: viaPhonetic ? 'phonetic' : 'grammar',
        viaPhoneticRescue: tag,
      );
    }
  }

  // --- power verb first: `turn on <device>` / `turn off <device>`
  for (var i = 0; i + 1 < tokens.length; i++) {
    if (tokens[i] == 'turn' || tokens[i] == 'switch' || tokens[i] == 'put') {
      if (tokens[i + 1] == 'on' || tokens[i + 1] == 'off') {
        final on = tokens[i + 1] == 'on';
        final after = tokens.sublist(i + 2);
        final group = _classOnly(home, after);
        if (group) {
          if (_groupIsUnambiguous(home, after)) {
            return ParsedCommand(
              action: on ? VoiceAction.turnOnGroup : VoiceAction.turnOffGroup,
              devices: _classMembers(home, after),
              decision: Decision.execute,
              confidence: 0.85,
              layer: 'grammar',
            );
          }
          // Capture #7: `turn on light` executed all 15 lights. A big
          // class with no `all` is a question, not a command.
          return _clarifyGroup(home, after);
        }
        final d = _findDeviceFrom(home, after, 0);
        if (d != null) {
          // Capture #16: a trailing digit beats the alias's number.
          final target = _trailingInstanceAfter(
              home, d.device, after.sublist(d.at + d.consumed));
          return ParsedCommand(
            action: on ? VoiceAction.turnOn : VoiceAction.turnOff,
            devices: [target.name],
            decision: Decision.execute,
            confidence: conf,
            layer: viaPhonetic ? 'phonetic' : 'grammar',
            viaPhoneticRescue: tag,
          );
        }
      }
    }
  }

  // --- device-first: `<device> on/off`
  final d0 = _findDeviceFrom(home, tokens, 0);
  if (d0 != null) {
    final rest = tokens.sublist(d0.at + d0.consumed);
    if (rest.contains('on') || rest.contains('off')) {
      final on = rest.contains('on');
      // Capture #16: a trailing digit beats the alias's number.
      final target =
          _trailingInstanceAfter(home, d0.device, rest);
      return ParsedCommand(
        action: on ? VoiceAction.turnOn : VoiceAction.turnOff,
        devices: [target.name],
        decision: Decision.execute,
        confidence: conf,
        layer: viaPhonetic ? 'phonetic' : 'grammar',
        viaPhoneticRescue: tag,
      );
    }
  }

  // --- group short form: `on socket` / `off sockets` / `on all sockets`
  for (var i = 0; i < tokens.length; i++) {
    if (tokens[i] == 'on' || tokens[i] == 'off') {
      final after = tokens.sublist(i + 1);
      if (_classOnly(home, after)) {
        if (_groupIsUnambiguous(home, after)) {
          return ParsedCommand(
            action:
                tokens[i] == 'on' ? VoiceAction.turnOnGroup : VoiceAction.turnOffGroup,
            devices: _classMembers(home, after),
            decision: Decision.execute,
            confidence: 0.85,
            layer: 'grammar',
          );
        }
        return _clarifyGroup(home, after);
      }
    }
  }

  // --- `<device> status` / `what about <device>`: a status question
  //     phrased device-first (`socket one status`). `stats` joins the
  //     family in PR #116 (capture #5 row 3 — the recogniser drops
  //     the "us"); `state` was already here.
  final dStatus = _findDeviceFrom(home, tokens, 0);
  if (dStatus != null) {
    final rest = tokens.sublist(dStatus.at + dStatus.consumed);
    if (rest.contains('status') ||
        rest.contains('stats') ||
        rest.contains('state')) {
      return ParsedCommand(
        action: VoiceAction.queryState,
        devices: [dStatus.device.name],
        decision: Decision.execute,
        confidence: 0.90,
        layer: 'grammar',
      );
    }
  }

  // --- bare device -> the on/off question (PR #112 goal 2)
  final d1 = _findDeviceFrom(home, tokens, 0);
  if (d1 != null) {
    // Capture #16 (12:17:29): `it's okay to 7` became `socket to 7`,
    // resolved Socket 2 from the alias's `to`, and asked about the
    // wrong socket. The trailing digit the customer SAID wins.
    final target = _trailingInstanceAfter(
        home, d1.device, tokens.sublist(d1.at + d1.consumed));
    return ParsedCommand(
      action: VoiceAction.unknown,
      devices: [target.name],
      decision: Decision.clarify,
      confidence: 0.82,
      spoken: '${target.name} — on or off?',
      layer: viaPhonetic ? 'phonetic' : 'grammar',
      viaPhoneticRescue: tag,
    );
  }

  // --- class word alone: `socket` -> which one?
  if (tokens.length <= 2 && _classOnly(home, tokens)) {
    final members = _classMembers(home, tokens);
    return ParsedCommand(
      action: VoiceAction.unknown,
      devices: members,
      decision: Decision.clarify,
      confidence: 0.70,
      spoken: 'Which one — ${spokenList(members)}?',
      layer: 'grammar',
    );
  }

  // --- class word + a number the home does not have:
  //     `socket five` (capture 2-8, 2-9) -> name the real candidates
  for (var i = 0; i + 1 < tokens.length; i++) {
    final cls = tokens[i];
    final n = numberFor(tokens[i + 1]);
    if (n != null && _isClass(home, cls)) {
      final members = _classMembers(home, [cls]);
      final display =
          cls[0].toUpperCase() + cls.substring(1);
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: const [],
        decision: Decision.clarify,
        confidence: 0.60,
        spoken:
            "I don't have a $display $n. I have ${spokenList(members)}.",
        layer: 'grammar',
      );
    }
  }

  return ParsedCommand.reject(tokens.join(' '), layer: viaPhonetic ? 'phonetic' : 'grammar');
}

/// `turn on all devices`, `turn everything off`, `switch all the
/// devices on` — a power verb, an on/off word, and a whole-home phrase
/// (`everything`, or `all`/`every` + `device[s]`), with no device class
/// named. Returns the confirmation QUESTION (clarify), never an
/// execution: the group answer round in clarification.dart turns `yes`
/// into the execution and `no` into a cancel.
ParsedCommand? _wholeHomeCommand(List<Device> home, List<String> tokens) {
  if (tokens.isEmpty) return null;
  final joined = tokens.join(' ');
  if (!RegExp(r'\b(turn|switch|put)\b').hasMatch(joined)) return null;
  final onOff = RegExp(r'\b(on|off)\b');
  if (!onOff.hasMatch(joined)) return null;

  // A status request is not a toggle: `tell me all device status`,
  // `what's on all devices` must reach the status layer.
  if (RegExp(r'\b(tell|show|give|what|how|status|stats|state|report)\b')
      .hasMatch(joined)) {
    return null;
  }
  // A class word means `all sockets` — the class group, not the home.
  final allDevices = RegExp(r'\b(all|every)\s+devices?\b').hasMatch(joined) ||
      RegExp(r'\beverything\b').hasMatch(joined);
  if (!allDevices) return null;

  final on = onOff.firstMatch(joined)!.group(1) == 'on';
  final devices = home.map((d) => d.name).toList();
  return ParsedCommand(
    action: on ? VoiceAction.turnOnGroup : VoiceAction.turnOffGroup,
    devices: devices,
    decision: Decision.clarify,
    confidence: 0.85,
    spoken: 'Turn ${on ? 'on' : 'off'} all ${home.length} devices — '
        'are you sure?',
    layer: 'grammar',
  );
}

/// Where a device name starts in [tokens], how many tokens it ate, and
/// the device. [at] lets callers compute the *rest* correctly when
/// the device is not at position 0 (e.g. `so socket three on`).
class DeviceAt {
  final Device device;
  final int consumed;
  final int at;
  const DeviceAt(this.device, this.consumed, this.at);
}

DeviceAt? _findDeviceFrom(
    List<Device> home, List<String> tokens, int start) {
  for (var i = start; i < tokens.length; i++) {
    final r = resolveExact(home, tokens, i);
    if (r != null) return DeviceAt(r.device, r.consumed, i);
  }
  return null;
}

/// Capture #16 (12:17:29): `it's okay to 7`. The alias family rewrites
/// `its okay` -> `socket`, `to` reads as the number TWO, and the
/// grammar resolved `socket to` -> Socket 2 — throwing away the
/// customer's trailing SEVEN and asking about the wrong socket. A
/// digit the customer actually said is stronger evidence than the
/// number folded inside an alias: when the tokens after a resolved
/// device name an instance of the SAME class, that instance wins.
Device _trailingInstanceAfter(
    List<Device> home, Device found, List<String> after) {
  for (final t in after) {
    final n = numberFor(t) ?? int.tryParse(t);
    if (n == null) continue;
    final cls = found.nameTokens.first;
    for (final cand in home) {
      if (cand.nameTokens.length == 2 &&
          cand.nameTokens.first == cls &&
          int.tryParse(cand.nameTokens[1]) == n &&
          cand.name != found.name) {
        return cand;
      }
    }
  }
  return found;
}

String _singularize(String w) =>
    w.length >= 4 && w.endsWith('s') ? w.substring(0, w.length - 1) : w;

/// Public wrapper so the clarification round can singularize class words
/// the same way the grammar does (`sockets` -> `socket`).
String singularizeWord(String w) => _singularize(w);

bool _isClass(List<Device> home, String word) =>
    home.map((d) => d.nameTokens.first).contains(_singularize(word));

/// True when the tokens name a device CLASS only (`socket`,
/// `sockets`, `all sockets`, `every socket`).
bool _classOnly(List<Device> home, List<String> tokens) {
  if (tokens.isEmpty || tokens.length > 3) return false;
  final t = tokens.map(_singularize).toSet();
  if (t.contains('all')) t.remove('all');
  if (t.contains('every')) t.remove('every');
  if (t.isEmpty) return false;
  final classes = home.map((d) => d.nameTokens.first).toSet();
  return t.length == 1 && classes.contains(t.first);
}

/// Capture #13: the customer asked for the bare class to be a QUESTION,
/// always — "when I say turn on light/socket I want it to ask me which
/// socket/light". The old size threshold (a class of <= 8 executed the
/// whole group) made `turn on socket` switch all 7 sockets silently,
/// which the customer experienced as an error, not a shortcut.
///
/// A bare class executes only when it CANNOT be ambiguous:
///  * the customer said `all`/`every` (`turn on all sockets`), or
///  * the class has exactly one member (`turn on tv` with one TV —
///    asking "which one?" would be noise).
bool _groupIsUnambiguous(List<Device> home, List<String> tokens) {
  if (tokens.any((t) => t == 'all' || t == 'every')) return true;
  return _classMembers(home, tokens).length == 1;
}

ParsedCommand _clarifyGroup(List<Device> home, List<String> tokens) {
  final members = _classMembers(home, tokens);
  final cls = _classWord(home, tokens);
  return ParsedCommand(
    action: VoiceAction.unknown,
    devices: members,
    decision: Decision.clarify,
    confidence: 0.80,
    spoken: 'Which $cls? Say "all ${cls}s" for every one, '
        'or one of ${spokenList(members)}.',
    layer: 'grammar',
  );
}

String _classWord(List<Device> home, List<String> tokens) => tokens
    .map(_singularize)
    .where((w) => w != 'all' && w != 'every')
    .first;

List<String> _classMembers(List<Device> home, List<String> tokens) {
  final cls = tokens
      .map(_singularize)
      .where((w) => w != 'all' && w != 'every')
      .first;
  return home
      .where((d) => d.nameTokens.first == cls)
      .map((d) => d.name)
      .toList();
}
