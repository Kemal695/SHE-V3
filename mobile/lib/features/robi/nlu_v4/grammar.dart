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
/// Capture #17 (cap17_voice.txt, 16:15–16:22) settles the contract the
/// earlier pins were guessing at: EVERY surface form in the
/// `its/hes/his/is + ok(ay)` family is the recogniser's rendering of a
/// QUESTION — "is socket N on?" — and the trailing `on`/`own` is part
/// of the QUESTION, not a command verb:
///
/// * 16:18:54 `it's okay too on` -> the app EXECUTED turnOn(Socket 2)
///   while the customer was asking "is socket 2 on?";
/// * 16:21:46 `he's like three on` -> EXECUTED turnOn(Socket 3) for
///   "is light 3 on?" — wrong device class AND a question acted on.
///
/// The question reading is also the safe one (PR #114: a question
/// must never execute), and the real command ("socket three on")
/// transcribes cleanly — capture #17 heard `socket 5`, `socket one`,
/// `turn on socket` without any garbling. So the whole family now
/// rewrites to the `is`-question shape, verb or no verb; the
/// v9 `questionUnlessVerb` toggle is gone.
///
/// New families, from the capture #17 rows the customer repeated:
/// `is nice to` (16:20:57, "is socket 2"), `his life too on` (16:21:04,
/// "is light 2 on"), `he's like to own` (16:21:10), `he's a light City
/// on` (16:21:58). And `isnt` -> `is not` for the state dispute
/// 16:19:41 (`no it's okay too isn't on not on`).
const _aliasFamilies = <_AliasRule>[
  // --- QUESTION families: rewrite to `is <class>` and let the
  //     is-question shape answer the state. These run on utterances
  //     up to 8 tokens (a garbled question is long); the bare command
  //     families below stay at 5 — prose protection.
  _AliasRule(['its', 'okay'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['its', 'ok'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['is', 'okay'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['is', 'ok'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['hes', 'okay'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['hes', 'ok'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['his', 'okay'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['his', 'ok'], ['is', 'socket'], maxTokens: 8),
  _AliasRule(['is', 'nice'], ['is', 'socket'], maxTokens: 8),
  // `is socket 2 on?` heard as `is that too on` (16:21:23) — `that`
  // is this recogniser's rendering of the socket sound in the
  // question position.
  _AliasRule(['is', 'that'], ['is', 'socket'], maxTokens: 8),
  // `is light N on` mishears: `he's like to own`, `his life too on`,
  // `he's a light City on` (filler `a` is stripped before aliases).
  _AliasRule(['hes', 'like'], ['is', 'light'], maxTokens: 8),
  _AliasRule(['his', 'like'], ['is', 'light'], maxTokens: 8),
  _AliasRule(['hes', 'life'], ['is', 'light'], maxTokens: 8),
  _AliasRule(['his', 'life'], ['is', 'light'], maxTokens: 8),
  _AliasRule(['hes', 'light'], ['is', 'light'], maxTokens: 8),
  _AliasRule(['his', 'light'], ['is', 'light'], maxTokens: 8),
  // State dispute: `isn't` -> `is not` (apostrophe already deleted).
  _AliasRule(['isnt'], ['is', 'not'], maxTokens: 8),

  // --- BARE command families (no question marker to preserve):
  // `so get three` (1-4), `also get three` (3-2) — `also` is a filler,
  // so the rule sees `get three`.
  _AliasRule(['get'], ['socket']),
  _AliasRule(['cat'], ['socket']),
  // `okay five` (2-8), `it's okay at 5:00` (2-9)
  _AliasRule(['okay'], ['socket']),
  _AliasRule(['ok'], ['socket']),
];

class _AliasRule {
  final List<String> pattern; // token sequence (after s-stripping)
  final List<String> rewrite; // tokens to substitute

  /// Utterance length this rule may fire on. Question families run to
  /// 8 (garbled questions are long, and they can only ever produce the
  /// answer-only is-question shape); bare families stay at the
  /// historical 5 (`cat` in `the cat sat on the mat` stays a cat).
  final int maxTokens;
  const _AliasRule(this.pattern, this.rewrite, {this.maxTokens = 5});
}

/// Words that mark the start of a QUESTION (or of a correction, see
/// [normalise]). Used by the ANSWER-ROUND guard in clarification.dart
/// — the WIDE set, deliberately: while a round is open, `its`/`hes`/
/// `his` (the mishears of `is`) and `tell`/`show`/`give` are all topic
/// changes, and the safe reading of any of them is "not an answer".
/// The grammar's own question-FIRST branch uses the NARROW set
/// ([questionFirstWords]): a raw `hes` that matched no alias is
/// usually leftover garbage in front of a phonetically rescued
/// COMMAND (`he's so cute 6 off`, capture #16 12:15:57 — the wide set
/// here would have turned it into a question and dropped the
/// turn-off).
const questionStarters = <String>{
  'is', 'are', 'was', 'were', 'do', 'does', 'did',
  'what', 'whats', 'how', 'which', 'tell', 'show', 'give',
  'isnt', 'its', 'hes', 'his',
};

/// The grammar's question-first branch: only unambiguous question
/// words. Contraction mishears reach this branch AFTER an alias
/// rewrites them to `is`; a raw unmatched `hes`/`its`/`his` falls
/// through to the command shapes (see [questionStarters]).
const questionFirstWords = <String>{
  'is', 'are', 'was', 'were', 'do', 'does', 'did',
  'what', 'whats', 'how', 'isnt',
};

/// The on/off/status question for one device — capture #18's contract,
/// in the customer's own words: "when I say socket 4 I want it to ask
/// me turn on/off or do you want to know the status, then must execute
/// my command either turn on/off or update the real time status."
/// Every layer that asks this question asks it identically.
String onOffStatusQuestion(String device) => '$device — on, off, or status?';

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

  // Correction marker: `no …` / `wait …` opening into a question is
  // the customer DISPUTING state, not answering a round — capture #17
  // 16:19:41: `no it's okay too isn't on not on` ("no, socket 2 isn't
  // on") must reach the question shape, not the answer round.
  if (tokens.length >= 2 &&
      const {'no', 'wait', 'well', 'but'}.contains(tokens.first) &&
      questionStarters.contains(tokens[1])) {
    tokens = tokens.sublist(1);
  }

  // Alias families: rewrite pattern -> class word, keep the rest.
  // Each rule carries its own length gate: question families to 8
  // (a garbled question is long, and the is-question shape can only
  // ANSWER), bare command families stay at 5 — `cat` in `the cat sat
  // on the mat` is a cat, not a socket. Longer utterances still reach
  // the guarded phonetic layer.
  for (final rule in _aliasFamilies) {
    if (tokens.length <= rule.maxTokens) {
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
      out.addAll(rule.rewrite);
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

/// The number words that are NOT recogniser confusables. `to`, `too`,
/// `for`, `sweet`, `siri` in [numberConfsions] are the recogniser's
/// rendering of a number in a QUESTION surface — the capture-#16
/// trailing-instance correction owns those, so the elided list rule
/// below must not (capture #16 12:17:29: `socket to 7` is Socket 7,
/// never [Socket 2, Socket 7]).
const _plainNumberWords = <String>{
  'zero', 'one', 'two', 'three', 'four', 'five', 'six', 'seven',
  'eight', 'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen',
  'fifteen', 'sixteen',
};

bool _isPlainNumber(String t) =>
    _plainNumberWords.contains(t) || RegExp(r'^\d+$').hasMatch(t);

/// v11 (capture #20's third complaint): resolve a LIST of devices —
/// `turn on socket two and light three`, `lights two and four`,
/// `socket two light three` (the grammar strips `and`, so the walker
/// treats consecutive device mentions as a list, with or without the
/// separator).
///
/// Rules, in order:
/// * a full device mention (`socket three`, `bedroom light`) continues
///   the list — `and` skips if present (the phonetic layer keeps it);
/// * a PLAIN number word after a class+number device is the ELIDED
///   form — `socket two and four` -> [Socket 2, Socket 4]. Only when
///   the previous number was itself a plain number word: a confusable
///   (`to`, `for`) means the capture-#16 trailing-digit correction
///   owns the tail, not the list;
/// * anything else ends the list.
///
/// Returns the devices in mention order (deduplicated) and how many
/// tokens were consumed, or null when [start] does not name a device.
({List<Device> devices, int consumed})? resolveDeviceList(
    List<Device> home, List<String> tokens, int start) {
  final first = resolveExact(home, tokens, start);
  if (first == null) return null;
  final devices = <Device>[first.device];
  var end = start + first.consumed;
  var prevNumberToken = first.consumed == 2 ? tokens[start + 1] : null;

  while (end < tokens.length) {
    var j = end;
    // An optional separator between members. v11 (capture #21
    // 16:29:31): `turn off light 15 in the light 7` — `and the`
    // heard as `in the`. `the` is a filler (already gone in the
    // grammar's tokens), `in` is not, so both join the separator
    // set. The continuation still needs a REAL device after the
    // separator, so `turn on light 15 in the kitchen` still ends
    // the list at the light — only a mention may continue a list.
    if (const {'and', 'also', 'plus', 'with', 'in'}.contains(tokens[j])) {
      j++;
      if (j < tokens.length && tokens[j] == 'the') j++;
      if (j >= tokens.length) break;
    }
    final next = resolveExact(home, tokens, j);
    if (next != null) {
      if (!devices.any((d) => d.name == next.device.name)) {
        devices.add(next.device);
      }
      end = j + next.consumed;
      prevNumberToken = next.consumed == 2 ? tokens[j + 1] : null;
      continue;
    }
    // The elided form — a plain number word after a class+number
    // device continues the list (`socket two and four`, `socket two
    // four` — the grammar strips `and`, so the separator may be
    // gone). Gated on the PREVIOUS number being a plain number word:
    // a confusable (`to`, `for`) means the capture-#16 trailing-digit
    // correction owns the tail, not the list.
    final n = numberFor(tokens[j]);
    if (n != null &&
        prevNumberToken != null &&
        _isPlainNumber(prevNumberToken) &&
        _isPlainNumber(tokens[j])) {
      final cls = _singularize(devices.last.nameTokens.first);
      Device? picked;
      for (final d in home) {
        final w = d.nameTokens;
        if (w.length == 2 && w[0] == cls && int.tryParse(w[1]) == n) {
          picked = d;
          break;
        }
      }
      if (picked != null) {
        if (!devices.any((d) => d.name == picked!.name)) {
          devices.add(picked);
        }
        end = j + 1;
        prevNumberToken = tokens[j];
        continue;
      }
    }
    break;
  }
  return (devices: devices, consumed: end - start);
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
  //     (`is TV socket on` is a question, never a turn-on). The
  //     starter set widened for capture #17: `are`/`was`/`do`/`does`
  //     questions and the `is not` state dispute reach the same
  //     answer-only shape — but ONLY the unambiguous question words
  //     (a raw `hes`/`its` that matched no alias is usually garbage in
  //     front of a rescued COMMAND, not a question).
  if (tokens.isNotEmpty && questionFirstWords.contains(tokens.first)) {
    final d = _findDeviceFrom(home, tokens, 1);
    if (d != null) {
      // v11: `is socket two and light three on` — the question list.
      // Both states are answered, never executed (PR #114).
      final list = resolveDeviceList(home, tokens, d.at);
      if (list != null && list.devices.length > 1) {
        return ParsedCommand(
          action: VoiceAction.queryState,
          devices: list.devices.map((x) => x.name).toList(),
          decision: Decision.execute,
          confidence: viaPhonetic ? 0.75 : 0.90,
          layer: viaPhonetic ? 'phonetic' : 'grammar',
          viaPhoneticRescue: tag,
        );
      }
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
              devices: classGroupMembers(home, _classWord(home, after)),
              decision: Decision.execute,
              confidence: 0.85,
              layer: 'grammar',
            );
          }
          // Capture #7: `turn on light` executed all 15 lights. A big
          // class with no `all` is a question, not a command.
          //
          // Capture #17 16:18:12→16:18:19 (the customer's observation 3,
          // "not working properly"): the question was asked, the
          // customer answered `socket five`, and the app asked
          // "Socket 5 — on or off?" — the TURN-ON they had already said
          // was dropped. The clarify now CARRIES the action (capture #18:
          // as the group action), so `seven` executes the turn-on instead
          // of re-asking.
          return _clarifyGroup(home, after, on: on);
        }
        final d = _findDeviceFrom(home, after, 0);
        if (d != null) {
          // v11 (capture #20's "I can't turn on and off two devices at
          // once"): `turn on socket two and light three` is a LIST.
          final list = resolveDeviceList(home, after, d.at);
          if (list != null && list.devices.length > 1) {
            return ParsedCommand(
              action: on ? VoiceAction.turnOn : VoiceAction.turnOff,
              devices: list.devices.map((x) => x.name).toList(),
              decision: Decision.execute,
              confidence: conf,
              layer: viaPhonetic ? 'phonetic' : 'grammar',
              viaPhoneticRescue: tag,
            );
          }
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
      // v11: `socket two and light three on` — the device-first list.
      final list = resolveDeviceList(home, tokens, d0.at);
      if (list != null && list.devices.length > 1) {
        return ParsedCommand(
          action: on ? VoiceAction.turnOn : VoiceAction.turnOff,
          devices: list.devices.map((x) => x.name).toList(),
          decision: Decision.execute,
          confidence: conf,
          layer: viaPhonetic ? 'phonetic' : 'grammar',
          viaPhoneticRescue: tag,
        );
      }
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

  // --- bare power verb: `turn on` / `turn off` — capture #18
  //     18:23:55: the customer said `turn on` and got the dead end
  //     "I heard 'turn on' but didn't understand it." The verb is a
  //     complete intent; only the target is missing. One short
  //     question (`lights` or `sockets`) is the accent-proof answer,
  //     and the clarification round turns it into the class round
  //     (`Which light? ...`) or a direct execution.
  if (tokens.length == 2 &&
      (tokens[0] == 'turn' || tokens[0] == 'switch' || tokens[0] == 'put') &&
      (tokens[1] == 'on' || tokens[1] == 'off')) {
    return ParsedCommand(
      action: tokens[1] == 'on' ? VoiceAction.turnOn : VoiceAction.turnOff,
      devices: const [],
      decision: Decision.clarify,
      confidence: 0.80,
      spoken: "Turn ${tokens[1]} what? Say 'lights' or 'sockets', "
          'or a device like socket two.',
      layer: 'grammar',
    );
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
            devices: classGroupMembers(home, _classWord(home, after)),
            decision: Decision.execute,
            confidence: 0.85,
            layer: 'grammar',
          );
        }
        return _clarifyGroup(home, after, on: tokens[i] == 'on');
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

  // --- bare device -> the on/off/status question (PR #112 goal 2;
  //     capture #18: the customer asked for the status option IN the
  //     question — "turn on/off or do you want know the status")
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
      spoken: onOffStatusQuestion(target.name),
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

ParsedCommand _clarifyGroup(List<Device> home, List<String> tokens,
    {required bool on}) {
  final members = _classMembers(home, tokens);
  final cls = _classWord(home, tokens);
  return ParsedCommand(
    // Capture #17 (observation 3): the action the customer already
    // spoke (`turn on socket`) must SURVIVE the question. The
    // assistant stores it in the pending round, and the answer
    // `socket five` executes `Socket 5 on.` directly instead of
    // asking "on or off?" a second time.
    action: on ? VoiceAction.turnOn : VoiceAction.turnOff,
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

/// All members of a class for a GROUP command (`turn on all sockets`).
///
/// Capture #24 (20:21:27 `turn on all socket` → 7 targets, `Tv soket`
/// skipped; customer: "when I say turn on/off all socket the assistant
/// skips Tv soket"): class membership matched only the FIRST word of the
/// name (`socket …`). A member named with a modifier (`bedroom light`) or
/// with the class word spelled as it sounds (`Tv soket` — `soket` is `skt`,
/// the same phonetic key as `socket`) was left out while the assistant
/// said "all". Group execution (and an `all` answer in a round) uses this
/// wider membership; the "Which one?" option list keeps the numbered range.
List<String> classGroupMembers(List<Device> home, String cls) {
  final targetKey = phoneticKey(cls);
  final members = <String>[];
  for (final d in home) {
    for (final w in d.nameTokens) {
      if (RegExp(r'^\d+$').hasMatch(w)) continue;
      final s = _singularize(w);
      if (s == cls || (w.length >= 4 && phoneticKey(w) == targetKey)) {
        members.add(d.name);
        break;
      }
    }
  }
  return members.isNotEmpty ? members : _classMembers(home, [cls]);
}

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
