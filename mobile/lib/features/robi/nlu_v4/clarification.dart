/// The clarification round — capture #7, item 2.
///
/// The customer said `socket`; Robi asked `which socket?`; the customer said
/// `socket two`; Robi asked `Socket 2 — on or off?`; the customer said `on` —
/// and the app dropped it, because `on` on its own is not a command. The log
/// for the whole capture contains **no** `heard="on"` row: the answer was
/// spoken, mis-transcribed or simply not matched, and the pending turn-on was
/// lost.
///
/// Two rules fix it, and both are about treating a clarification as a
/// conversation rather than a failed parse:
///
/// 1. **The answer round stays open.** After a question, a bare `on`, `off`,
///    `yes`, `no`, `turn it on`, an ordinal (`the second one`), a class
///    (`all lights`) or a device name all resolve the pending intent.
/// 2. **A different device does not cancel the action.** If the pending
///    question was `Socket 2 — on or off?` and the customer answers
///    `socket three`, the action survives and the target changes. Clearing
///    the intent on any non-matching answer is how a two-step command turns
///    into three dead ends.
library;

import 'grammar.dart';
import 'model.dart';
import 'phonetics.dart';

/// What the assistant is waiting for.
class PendingClarification {
  const PendingClarification({
    required this.devices,
    required this.action,
    required this.question,
    this.classWord,
  });

  /// One device when the question was `X — on or off?`; the candidates when
  /// the question was `Which one — ...?`.
  final List<String> devices;

  /// The action the customer asked for, or [VoiceAction.unknown] when only a
  /// device was named (`socket` -> `which socket?` -> `socket two` -> `on or
  /// off?`).
  final VoiceAction action;

  /// The line that was spoken, for the log and for re-asking.
  final String question;

  /// `light` when the question was `Which light?` — the answer `all` then
  /// means the whole class.
  final String? classWord;

  bool get isSingleDevice => devices.length == 1;
}

class ClarificationSession {
  ClarificationSession({required this.home, this.maxMisses = 2});

  final List<Device> home;

  /// How many non-answers the round survives before it gives up and lets the
  /// utterance be a new topic. Two is one retry plus one chance to hear a
  /// different device.
  final int maxMisses;

  PendingClarification? pending;
  int _misses = 0;

  /// True when the next utterance should be tried as an answer first.
  bool get isOpen => pending != null;

  void ask(PendingClarification question) {
    pending = question;
    _misses = 0;
  }

  void clear() {
    pending = null;
    _misses = 0;
  }

  /// Feeds the next utterance. Returns the resolved command, or null when the
  /// utterance is a new topic (the caller then parses it normally).
  ParsedCommand? answer(String utterance) {
    final p = pending;
    if (p == null) return null;

    final tokens = normalise(utterance);
    if (tokens.isEmpty) return null;

    // A full command is a new topic, never an answer: `turn off socket
    // three` said while `Socket 2 — on or off?` is pending must turn OFF
    // Socket 3, not retarget the pending turn-on.
    if (RegExp(r'\b(turn|switch|put)\s+(on|off)\b').hasMatch(tokens.join(' '))) {
      clear();
      return null;
    }

    // A QUESTION is a new topic — but it does not kill the round.
    // Capture #17 16:21:46: with "Did you mean the socket?" pending,
    // the customer asked `he's like three on` ("is light 3 on?") and
    // the answer path ate it as `Socket 3 + on` and EXECUTED a
    // turn-on — wrong class, wrong intent. Question starters now
    // include the contraction mishears of `is` (`its`, `hes`, `his` —
    // the aliases rewrite them to `is` anyway, this is belt and
    // braces for utterances past the alias length gate). The round
    // STAYS OPEN (the question is answered by the normal parse, the
    // customer may come back); a second interjection in a row spends
    // the last miss and the round retires quietly.
    if (_isQuestionForm(tokens)) {
      _misses++;
      if (_misses >= maxMisses) clear();
      return null;
    }

    // A correction opener (`no …`, `wait …`) on a longer utterance is
    // the customer disputing state, not answering — capture #17
    // 16:19:41 `no it's okay too isn't on not on` ("no, socket 2
    // isn't on"). normalise() already strips the marker when a
    // question follows; the bare `no` STAYS an answer (rule 0 and
    // _bareAction own it).
    if (tokens.first == 'no' && tokens.length > 1) {
      _misses++;
      if (_misses >= maxMisses) clear();
      return null;
    }

    // 0. A pending GROUP confirmation answers with yes / no — capture
    //    #13: `turn on all device` asks "Turn on all 24 devices — are
    //    you sure?" and `yes` executes, `no` cancels. This rule runs
    //    BEFORE the bare on/off words on purpose: `yes` must never be
    //    read as `on`, and `no` must never be read as `off`.
    if (p.action == VoiceAction.turnOnGroup ||
        p.action == VoiceAction.turnOffGroup) {
      final affirmed = _affirmative(tokens);
      if (affirmed != null) {
        if (affirmed) {
          clear();
          return ParsedCommand(
            action: p.action,
            devices: p.devices,
            decision: Decision.execute,
            confidence: 0.85,
            layer: 'clarification',
          );
        }
        clear();
        return ParsedCommand(
          action: VoiceAction.unknown,
          devices: const [],
          decision: Decision.respond,
          confidence: 0.90,
          spoken: 'Cancelled.',
          layer: 'clarification',
        );
      }
    }

    // 1. `all` / `all lights` / `every light` -> the whole class.
    final all = _allTarget(tokens, p);
    if (all != null) {
      final action = p.action == VoiceAction.turnOffGroup
          ? VoiceAction.turnOffGroup
          : p.action == VoiceAction.turnOnGroup
              ? VoiceAction.turnOnGroup
              : (tokens.contains('off')
                  ? VoiceAction.turnOffGroup
                  : VoiceAction.turnOnGroup);
      return ParsedCommand(
        action: action,
        devices: all,
        decision: Decision.execute,
        confidence: 0.85,
        layer: 'clarification',
      );
    }

    // 2. A named target answers the round: an ordinal (`the second one`,
    //    `light five`) or a device name (`socket two`). The ordinal now
    //    searches the WHOLE home, not just the pending candidates — capture
    //    #8: with `Light 4 — on or off?` pending, the customer answered
    //    `light one` and got the Light 4 question again, because 1 was not
    //    a pending member. A named target that the home does not have is
    //    step 3.
    final picked = _ordinalTarget(tokens, p) ?? _deviceTarget(tokens);
    final explicitAction = _bareAction(tokens);
    if (picked != null) {
      // The customer's LAST spoken word wins: an on/off word in the
      // same breath resolves the action directly (`light five on` is
      // one step, not two), and OVERRIDES the pending action — capture
      // #17: `turn on socket` -> "Which socket?" -> `socket five off`
      // must turn OFF, not inherit the earlier turn-on. Without an
      // on/off word, the pending action (v10: the grammar now carries
      // it) executes — that is observation 3's fix.
      final action = explicitAction ??
          (p.action != VoiceAction.unknown ? _single(p.action) : null);
      if (action != null) {
        return _execute(picked, action, layer: 'clarification');
      }
      // `which socket?` -> `socket two` -> still needs on/off. The
      // action (there was none to carry) stays unknown; a LATER
      // on/off answer resolves it.
      pending = PendingClarification(
        devices: [picked],
        action: VoiceAction.unknown,
        question: '$picked — on or off?',
        classWord: p.classWord,
      );
      _misses = 0;
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: [picked],
        decision: Decision.clarify,
        confidence: 0.82,
        spoken: '$picked — on or off?',
        layer: 'clarification',
      );
    }

    // 3. A class + a number the home does not have. Capture #8: the
    //    customer chose `light one` twice; this home's lights start at
    //    Light 2. The honest answer names the gap, and the round goes back
    //    to the class question — it does NOT re-ask about the device they
    //    just rejected.
    final missing = _missingInstance(tokens, p);
    if (missing != null) return missing;

    // 4. A bare action answers an on/off question — including a
    //    frustrated one. Capture #8, 15:14:35: the customer answered
    //    `on on I said on` and the round rejected it with "I did not
    //    understand that", exactly when they were most explicit.
    if (explicitAction != null) {
      final target = _singleTarget(p);
      if (target == null) {
        _misses++;
        if (_misses >= maxMisses) {
          clear();
          return null;
        }
        return _reask(p);
      }
      return _execute(target, explicitAction, layer: 'clarification');
    }

    // 5. Not an answer: a new topic, or noise. Keep the round open for
    //    [maxMisses] tries, then give up.
    _misses++;
    if (_misses >= maxMisses) {
      clear();
      return null;
    }
    return _reask(p);
  }

  // --- helpers ----------------------------------------------------------

  ParsedCommand _execute(String device, VoiceAction action,
      {required String layer}) {
    clear();
    return ParsedCommand(
      action: action,
      devices: [device],
      decision: Decision.execute,
      confidence: 0.85,
      layer: layer,
    );
  }

  ParsedCommand _reask(PendingClarification p) => ParsedCommand(
        action: VoiceAction.unknown,
        devices: p.devices,
        decision: Decision.clarify,
        confidence: 0.70,
        spoken: p.question,
        layer: 'clarification',
      );

  String? _singleTarget(PendingClarification p) =>
      p.isSingleDevice ? p.devices.first : null;

  /// `on`, `off`, `yes`, `no`, `turn it on`, `switch it off` — and the
  /// frustrated real-world forms capture #8 heard: `on on I said on`,
  /// `I said on`, `just on`. Any SHORT utterance containing exactly one of
  /// on/off is that word's answer.
  VoiceAction? _bareAction(List<String> tokens) {
    final joined = tokens.join(' ');
    if (joined == 'on' || joined == 'on please' || joined == 'yes' ||
        joined == 'yeah' || joined == 'yep') {
      return VoiceAction.turnOn;
    }
    if (joined == 'off' || joined == 'off please' || joined == 'no' ||
        joined == 'nope') {
      return VoiceAction.turnOff;
    }
    if (RegExp(r'^(turn|switch|put)\s+it\s+(on|off)$').hasMatch(joined) ||
        RegExp(r'^(turn|switch|put)\s+(on|off)\s+it$').hasMatch(joined)) {
      return joined.endsWith('on') ? VoiceAction.turnOn : VoiceAction.turnOff;
    }
    if (tokens.length <= 6) {
      final on = tokens.contains('on');
      final off = tokens.contains('off');
      if (on != off) return on ? VoiceAction.turnOn : VoiceAction.turnOff;
    }
    return null;
  }

  /// True when the utterance is question-shaped: it opens with a
  /// question starter — [questionStarters] from grammar.dart, which
  /// supersedes this file's old `_newTopicWords` set by adding the
  /// contraction mishears of `is` (`its`, `hes`, `his`) that capture
  /// #17 logged at 16:18:54 and 16:21:46. Aliases rewrite the
  /// contraction forms to `is` before this runs; the raw-token check
  /// catches the rest.
  bool _isQuestionForm(List<String> tokens) {
    if (tokens.isEmpty) return false;
    return questionStarters.contains(tokens.first);
  }

  /// `yes`-family -> true, `no`-family -> false, anything else -> null.
  /// Used ONLY for pending group confirmations, where the answer is a
  /// decision, not a state.
  bool? _affirmative(List<String> tokens) {
    final joined = tokens.join(' ');
    if (tokens.length > 4) return null;
    if (const [
      'yes', 'yeah', 'yep', 'sure', 'ok', 'okay', 'confirm',
      'do it', 'go ahead', 'please do', 'yes do', 'yes do it',
      'yes turn them on', 'yes turn them off', 'yes please',
    ].contains(joined)) {
      return true;
    }
    if (const [
      'no', 'nope', 'no thanks', 'cancel', 'stop', 'stop it',
      'dont', 'do not', 'never mind', 'nevermind', 'no do not',
      'dont do it',
    ].contains(joined)) {
      return false;
    }
    return null;
  }

  /// A class word + a number the home does not have (`light one` when the
  /// lights start at Light 2). Names the gap and re-opens the class
  /// question.
  ParsedCommand? _missingInstance(List<String> tokens, PendingClarification p) {
    for (var i = 0; i + 1 < tokens.length; i++) {
      final n = _ordinal(tokens[i + 1]) ?? numberFor(tokens[i + 1]);
      if (n == null) continue;
      final cls = singularizeWord(tokens[i]);
      final members = home
          .where((d) => d.nameTokens.first == cls)
          .map((d) => d.name)
          .toList();
      if (members.isEmpty) continue;
      final exists = home.any((d) =>
          d.nameTokens.length == 2 && int.tryParse(d.nameTokens[1]) == n);
      if (exists) continue;

      final display = cls[0].toUpperCase() + cls.substring(1);
      final question =
          'Which $cls? Say "all ${cls}s" for every one, or one of '
          '${spokenList(members)}.';
      pending = PendingClarification(
        devices: members,
        // v10: the action the customer already spoke survives the
        // gap answer — `turn on socket` -> `socket one` (missing) ->
        // `socket four` executes the original turn-on.
        action: p.action,
        question: question,
        classWord: cls,
      );
      _misses = 0;
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: const [],
        decision: Decision.clarify,
        confidence: 0.60,
        spoken: "I don't have a $display $n. I have ${spokenList(members)}.",
        layer: 'clarification',
      );
    }
    return null;
  }

  /// A group action collapses to a single-device action when the answer
  /// names one device.
  VoiceAction _single(VoiceAction action) =>
      action == VoiceAction.turnOnGroup
          ? VoiceAction.turnOn
          : action == VoiceAction.turnOffGroup
              ? VoiceAction.turnOff
              : action;

  List<String>? _allTarget(List<String> tokens, PendingClarification p) {
    final joined = tokens.join(' ');
    if (!RegExp(r'\b(all|every)\b').hasMatch(joined)) return null;
    final cls = p.classWord;
    if (cls != null) {
      return home
          .where((d) => d.nameTokens.first == cls)
          .map((d) => d.name)
          .toList();
    }
    return p.devices.isNotEmpty ? List<String>.from(p.devices) : null;
  }

  /// `the second one`, `number three`, `light five`, `socket two`.
  String? _ordinalTarget(List<String> tokens, PendingClarification p) {
    // Capture #16 (12:17:50 – 12:18:02): the customer answered
    // “Socket 3 — on or off?” and the recogniser emitted the bare
    // digits `93` — three times. `numberFor("93")` is 93, no device
    // ends in 93, so the round missed twice and DIED, exactly when
    // the customer kept answering. A bare multi-digit token in an
    // answer round is a garbled spoken number (`seven` -> `97`);
    // its TRAILING digit is the instance the customer meant. The
    // whole-number scan below stays for everything else.
    for (var i = tokens.length - 1; i >= 0; i--) {
      final t = tokens[i];
      if (t.length >= 2 && RegExp(r'^\d+$').hasMatch(t)) {
        final n = int.parse(t[t.length - 1]);
        for (final name in p.devices) {
          final words = name.toLowerCase().split(RegExp(r'\s+'));
          if (words.isNotEmpty && int.tryParse(words.last) == n) {
            return name;
          }
        }
        // Not among the pending members: fall through to the normal
        // scans rather than guess.
        break;
      }
    }
    int? n;
    String? cls;
    for (var i = 0; i < tokens.length; i++) {
      final parsed = _ordinal(tokens[i]) ?? numberFor(tokens[i]);
      if (parsed != null) {
        n = parsed;
        if (i > 0) cls = singularizeWord(tokens[i - 1]);
        break;
      }
    }
    if (n == null) return null;
    // The pending members first; then the whole home, preferring the
    // class the customer named. The customer may change the target
    // mid-answer (`light three` while a Light 4 question is open) —
    // refusing a device because it was not the one the assistant asked
    // about is how a round gets stuck. Without the class preference,
    // `socket three` would land on Light 3 (first device ending in 3).
    for (final name in p.devices) {
      final words = name.toLowerCase().split(RegExp(r'\s+'));
      if (words.isNotEmpty && int.tryParse(words.last) == n) return name;
    }
    if (cls != null) {
      for (final d in home) {
        final words = d.nameTokens;
        if (words.length >= 2 &&
            words.first == cls &&
            int.tryParse(words.last) == n) {
          return d.name;
        }
      }
    }
    for (final d in home) {
      final words = d.nameTokens;
      if (words.length >= 2 && int.tryParse(words.last) == n) return d.name;
    }
    return null;
  }

  String? _deviceTarget(List<String> tokens) {
    final r = resolveExact(home, tokens, 0);
    if (r != null) return r.device.name;
    for (var i = 1; i < tokens.length; i++) {
      final r = resolveExact(home, tokens, i);
      if (r != null) return r.device.name;
    }
    return null;
  }

  static const Map<String, int> _ordinals = {
    'first': 1,
    'second': 2,
    'third': 3,
    'fourth': 4,
    'fifth': 5,
    'sixth': 6,
    'seventh': 7,
    'eighth': 8,
    'ninth': 9,
    'tenth': 10,
    'eleventh': 11,
    'twelfth': 12,
  };

  int? _ordinal(String token) => _ordinals[token];
}
