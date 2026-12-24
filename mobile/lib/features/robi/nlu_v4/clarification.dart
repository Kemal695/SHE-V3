/// The clarification round — capture #7 item 2, finished for capture #18.
///
/// Capture #18 (18:22–18:26, 30 sessions) is the answer round's
/// autopsy. The questions were asked FIVE times and not one answer
/// completed the round:
///
/// ```
/// 18:23:13 `he is socket for`   -> `Socket 4 — on or off?`     (asked)
/// 18:23:20 `it's okay for phone`-> `Socket 4 is off.`          (grammar
///             answered the state question; the pending round died)
/// 18:24:58 `93`                 -> `Light 2 — on or off?`
/// 18:25:02 `84`                 -> `I heard '84' but didn't
///                                  understand it.`             (reject)
/// 18:26:01 `turn on light`      -> `Which light? ...`
/// 18:26:07 `turn on lights`     -> `Which light? ...`          (loop)
/// ```
///
/// Three defects, all in the answer path:
///
/// 1. **The accent normalisation ate the answer.** The query fixes
///    (captures #16/#17) rewrite `it's okay for phone` into `is
///    socket four on` — a QUESTION. The answer round then called the
///    question a new topic and dropped the pending intent: the
///    customer answered, and Robi changed the subject.
/// 2. **`on` / `off` / `status` were not answers.** A bare `on` said
///    straight after `on or off?` matched no grammar shape and a
///    garbled `84` reached the reject layer.
/// 3. **The question hid the third option.** The customer's own words
///    (capture #18): "when I say socket 4 I want it to ask me turn
///    on/off or do you want know the status then must execute my
///    command either turn on/off or update the real time status."
///
/// The round now resolves the next utterance IN THE CONTEXT of the
/// question that is open — raw tokens first (accent-alias-proof),
/// normalised tokens second:
///
/// * pending `Socket 4 — on, off, or status?`: `on`, `turn on`,
///   `own` execute; `off`, `of` execute; `status`, `is it on`, or a
///   question form about Socket 4 answers the state from the live
///   home; a full command naming a device is a new topic; a garble
///   re-asks — never rejects.
/// * pending `Which light?`: a number, a device name, `all lights`
///   all resolve; a repeated PLURAL command (`turn on lights`) means
///   the whole class, ending the 18:26 ask-ask loop.
/// * pending `Turn on what?` (bare `turn on`): `lights`/`sockets`
///   picks the class, `all` confirms the whole home, a device name
///   executes immediately.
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

  /// One device when the question was `X — on, off, or status?`; the
  /// candidates when the question was `Which one — ...?`; EMPTY when
  /// the question was `Turn on what?` (the class round).
  final List<String> devices;

  /// The action the customer asked for, or [VoiceAction.unknown] when
  /// only a device was named.
  final VoiceAction action;

  /// The line that was spoken, for the log and for re-asking.
  final String question;

  /// `light` when the question was `Which light?` — the answer `all`
  /// then means the whole class.
  final String? classWord;

  bool get isSingleDevice => devices.length == 1;

  /// The `X — on, off, or status?` round: one device, action unknown.
  bool get asksOnOffStatus => isSingleDevice && action == VoiceAction.unknown;
}

class ClarificationSession {
  ClarificationSession({required this.home, this.maxMisses = 2});

  final List<Device> home;

  /// How many non-answers the round survives before it gives up with
  /// a helpful line (never a reject — capture #18 18:25:02: `84` got
  /// "I heard '84' but didn't understand it." and the round died with
  /// an error tone).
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

  /// Feeds the next utterance. Returns the resolved command, or null
  /// when the utterance is a new topic (the caller then parses it
  /// normally).
  ParsedCommand? answer(String utterance) {
    final p = pending;
    if (p == null) return null;

    // RAW tokens: lowercase, punctuation gone — nothing else. The
    // accent aliases (`its okay` -> `is socket`) run in normalise();
    // scanning them here is how capture #18's answers were eaten.
    final raw = _expandSquishes(_rawTokens(utterance));
    if (raw.isEmpty) return null;
    final norm = _expandSquishes(normalise(utterance));
    if (norm.isEmpty) return null;

    // 0. A pending GROUP confirmation answers with yes / no — capture
    //    #13: `turn on all device` asks "Turn on all 24 devices — are
    //    you sure?" and `yes` executes, `no` cancels. This rule runs
    //    BEFORE the bare on/off words on purpose: `yes` must never be
    //    read as `on`, and `no` must never be read as `off`.
    if (p.action == VoiceAction.turnOnGroup ||
        p.action == VoiceAction.turnOffGroup) {
      final affirmed = _affirmative(raw);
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

    // 1. The class round: `turn on` asked "Turn on what?"
    if (p.devices.isEmpty) return _answerWhichClass(p, raw, norm);

    // 2. The on/off/status round: `Socket 4 — on, off, or status?`
    if (p.asksOnOffStatus) return _answerOnOffStatus(p, raw, norm);

    // 3. The device round: `Which light?` / `Which socket?`
    return _answerWhichDevice(p, raw, norm);
  }

  // --- round 1: `Turn on what?` ---------------------------------------

  ParsedCommand? _answerWhichClass(
      PendingClarification p, List<String> raw, List<String> norm) {
    // Any full command replaces the round — the grammar executes it.
    if (_hasPowerVerb(norm)) {
      clear();
      return null;
    }

    // A bare class word (or its plural) picks the class — checked
    // BEFORE `all` so `all lights` is the LIGHT class, not the whole
    // home. Plural means the whole class right away; singular opens
    // the which-one round.
    if (norm.length <= 2) {
      final word = norm.last;
      final singular = singularizeWord(word);
      final members =
          home.where((d) => d.nameTokens.first == singular).toList();
      if (members.isNotEmpty) {
        if (word != singular) {
          // `sockets` — plural: the whole class.
          return _executeGroup(
            p.action == VoiceAction.turnOff
                ? VoiceAction.turnOffGroup
                : VoiceAction.turnOnGroup,
            members.map((d) => d.name).toList(),
          );
        }
        final names = members.map((d) => d.name).toList();
        if (names.length == 1) {
          return _execute(names.first, p.action);
        }
        final question =
            'Which $singular? Say "all ${singular}s" for every one, '
            'or one of ${spokenList(names)}.';
        pending = PendingClarification(
          devices: names,
          action: p.action,
          question: question,
          classWord: singular,
        );
        _misses = 0;
        return ParsedCommand(
          action: VoiceAction.unknown,
          devices: names,
          decision: Decision.clarify,
          confidence: 0.82,
          spoken: question,
          layer: 'clarification',
        );
      }
    }

    // `all` / `everything` / `all devices` -> the whole-home
    // confirmation (the grammar's `turn on all devices` shape).
    final joined = norm.join(' ');
    if (RegExp(r'\b(all|every)\b').hasMatch(joined)) {
      final members = home.map((d) => d.name).toList();
      pending = PendingClarification(
        devices: members,
        action: p.action == VoiceAction.turnOff
            ? VoiceAction.turnOffGroup
            : VoiceAction.turnOnGroup,
        question:
            'Turn ${p.action == VoiceAction.turnOff ? 'off' : 'on'} all '
            '${home.length} devices — are you sure?',
      );
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: const [],
        decision: Decision.clarify,
        confidence: 0.80,
        spoken: pending!.question,
        layer: 'clarification',
      );
    }

    // A device name executes the verb on it directly.
    final picked = _deviceTarget(norm);
    if (picked != null) {
      return _execute(picked, p.action);
    }

    return _miss(p);
  }

  // --- round 2: `Socket 4 — on, off, or status?` -----------------------

  ParsedCommand? _answerOnOffStatus(
      PendingClarification p, List<String> raw, List<String> norm) {
    final device = p.devices.first;
    final named = _deviceTarget(norm);
    final joinedRaw = raw.join(' ');

    // A whole-home request is a new topic, whatever else it contains
    // (`update my home status` while a question is open).
    if (_wholeHomeWords.any(norm.contains)) {
      clear();
      return null;
    }

    // a. The status option — said straight, as a pronoun question, or
    //    with another device named (`check socket five`).
    final itQuestion =
        RegExp(r'^(is|are|whats|what)\s+(it|that)\b').hasMatch(joinedRaw) ||
            RegExp(r'\bis\s+it\s+(on|off)\b').hasMatch(joinedRaw);
    if (_statusWords.any(raw.contains) || itQuestion) {
      return _stateAnswer(named ?? device);
    }

    // b. A full command naming a device is a new topic, never an
    //    answer: `turn off socket three` said while `Socket 4 — on,
    //    off, or status?` is pending must turn OFF Socket 3, not
    //    retarget the pending round.
    if (_hasPowerVerb(norm) && named != null) {
      clear();
      return null;
    }

    // c. A question form is a new topic — UNLESS it is about the
    //    pending device, when it is the status option said with an
    //    accent (`it's okay for phone` = "is socket four on": the
    //    normaliser turns it into `is socket four ...`). Answering the
    //    state and closing the round beats dropping the round on the
    //    floor, which is what capture #18 recorded five times.
    //    v11 (capture #20 13:08:10): a question about a DIFFERENT device
    //    (`tell me we suck it is on`) is an INTERJECTION — it must never
    //    execute a switch, and it costs a miss while the round survives
    //    (capture #17's contract), not a hard clear.
    if (_questionWords.contains(norm.first)) {
      if (named == device) return _stateAnswer(device);
      return _interjection();
    }

    // d. A LIST answer answers the round in one breath (`socket two and
    //    three` with a carried action — v11 capture #20 "two devices at
    //    once"). Checked before the bare on/off answer so a list + bare
    //    verb resolves the whole list.
    final list = _listTargets(norm);
    if (list != null && list.length > 1) {
      final act = _answerAction(raw);
      if (act != null) return _executeList(list, act);
      final question = '${spokenList(list)} — on, off, or status?';
      pending = PendingClarification(
        devices: list,
        action: VoiceAction.unknown,
        question: question,
      );
      _misses = 0;
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: list,
        decision: Decision.clarify,
        confidence: 0.82,
        spoken: question,
        layer: 'clarification',
      );
    }

    // e. The on/off answer — bare words, bare power verbs, and the
    //    accent forms the recogniser actually produced (`own`).
    //    v11 (capture #20 13:12:31): a bare `turn on` passes through to
    //    the round (it is NOT a new-topic power command); a bare verb +
    //    a DIFFERENT class (`turn on socket` during a Light round) is a
    //    mind change and opens the socket class round.
    final act = _answerAction(raw);
    if (act != null) {
      final otherClass = _otherClassWord(norm, device);
      if (otherClass != null) return _classRound(otherClass, act);
      return _execute(device, act);
    }

    // e. A bare mention of ANOTHER device retargets the round (v7
    //    rule 2: a different device does not cancel the action).
    if (named != null && named != device) {
      final question = onOffStatusQuestion(named);
      pending = PendingClarification(
        devices: [named],
        action: VoiceAction.unknown,
        question: question,
      );
      _misses = 0;
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: [named],
        decision: Decision.clarify,
        confidence: 0.82,
        spoken: question,
        layer: 'clarification',
      );
    }

    // e2. A class + a number the home does not have (`light one`
    //     while this home's lights start at Light 2 — capture #8
    //     15:14:22): name the gap and re-open the class question.
    final missing = _missingInstance(norm, p);
    if (missing != null) return missing;

    // f. Garble (`84`, `93`) or an echo of the device — re-ask.
    return _miss(p);
  }

  // --- round 3: `Which light?` -----------------------------------------

  ParsedCommand? _answerWhichDevice(
      PendingClarification p, List<String> raw, List<String> norm) {
    // a. A CLEAN question is a new topic — checked on RAW tokens so
    //    the accent aliases cannot fake it (they rewrite `its` ->
    //    `is` only inside normalise). `is socket five on` asked while
    //    `Which light?` is open is the customer changing the subject.
    if (_questionWords.contains(raw.first)) {
      clear();
      return null;
    }
    // v10 win (capture #17 16:21:46): an accent question about a DIFFERENT
    // device/class (`he's like three on` = "is light 3 on?" while a
    // which-SOCKET round is open) normalises to `is light three on` and
    // must be answered as a new topic, never executed as `Light 3 on`
    // against the open round. An accent answer naming a PENDING candidate
    // (`it's okay too` -> Socket 2) still falls through to step e.
    if (questionStarters.contains(norm.first)) {
      final named = _deviceTarget(norm);
      if (named == null || !p.devices.contains(named)) {
        return _interjection();
      }
    }

    // b. A full command naming a device is a new topic.
    if (_hasPowerVerb(norm) && _deviceTarget(norm) != null) {
      clear();
      return null;
    }

    // c. A repeated PLURAL command means the whole class — capture
    //    #18 18:26:01 -> 18:26:07: `turn on light` asked, `turn on
    //    lights` asked the SAME question again. The plural is the
    //    customer saying "all of them".
    final plural = _pluralClassAction(p, norm);
    if (plural != null) {
      return _executeGroup(plural.$1, plural.$2);
    }

    // d. `all` / `all lights` / `every light` -> the whole class.
    // v11.2 (capture #24 20:25:20): `turn on all socket` while a
    // `Which light?` round is open used to ignore the class word and switch
    // all 15 LIGHTS. An `all <class>` naming a DIFFERENT class is a mind
    // change — never a target switch to the open class.
    // Check the RAW tokens: normalise() rewrites accent answers such as
    // `okay 7` -> `socket 7`, which would otherwise look like a mind
    // change to sockets and abort a Light round (capture #18 18:24:28).
    final namedCls = _namedClassIn(raw);
    final otherClass = namedCls != null &&
        p.classWord != null &&
        namedCls != p.classWord;
    if (otherClass) {
      final off = norm.contains('off') || norm.contains('of');
      final on = !off && norm.contains('on');
      if (!off && !on) {
        // `all socket` with no on/off word: let it be a new topic rather
        // than guessing an action on a whole class.
        clear();
        return null;
      }
      return _executeGroup(off ? VoiceAction.turnOffGroup : VoiceAction.turnOnGroup,
          classGroupMembers(home, namedCls));
    }
    final all = _allTarget(norm, p);
    if (all != null) {
      final action = p.action == VoiceAction.turnOffGroup
          ? VoiceAction.turnOffGroup
          : p.action == VoiceAction.turnOnGroup
              ? VoiceAction.turnOnGroup
              : p.action == VoiceAction.turnOff
                  ? VoiceAction.turnOffGroup
                  : p.action == VoiceAction.turnOn
                      ? VoiceAction.turnOnGroup
                      : (norm.contains('off')
                          ? VoiceAction.turnOffGroup
                          : VoiceAction.turnOnGroup);
      return _executeGroup(action, all);
    }

    // e0. v11: a LIST answer resolves the which-one round in one breath
    //     (`socket two and three` with a carried action; `socket two and
    //     light three` — capture #20 "two devices at once").
    final list = _listTargets(norm);
    final explicitAction = _answerAction(raw);
    if (list != null && list.length > 1) {
      final action = explicitAction ??
          (p.action != VoiceAction.unknown ? _single(p.action) : null);
      if (action != null) return _executeList(list, action);
      final question = '${spokenList(list)} — on, off, or status?';
      pending = PendingClarification(
        devices: list,
        action: VoiceAction.unknown,
        question: question,
        classWord: p.classWord,
      );
      _misses = 0;
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: list,
        decision: Decision.clarify,
        confidence: 0.82,
        spoken: question,
        layer: 'clarification',
      );
    }

    // e. A named target answers the round: an ordinal (`the second
    //    one`), a device name (`socket two`), an accent number
    //    (`it's okay too` -> Socket 2). A named target that the home
    //    does not have is step f.
    final picked = _ordinalTarget(norm, p) ?? _deviceTarget(norm);
    if (picked != null) {
      // The customer's LAST spoken word wins: an on/off word in the
      // same breath resolves the action directly and OVERRIDES the
      // pending action — capture #17 `turn on socket` -> "Which socket?"
      // -> `socket five off` turns OFF, not inherits the turn-on.
      // Without an on/off word, the carried action (v10/c18) executes.
      final action = explicitAction ??
          (p.action != VoiceAction.unknown ? _single(p.action) : null);
      if (action != null) {
        return _execute(picked, action);
      }
      // `which socket?` -> `socket two` -> still needs on/off/status.
      final question = onOffStatusQuestion(picked);
      pending = PendingClarification(
        devices: [picked],
        action: VoiceAction.unknown,
        question: question,
      );
      _misses = 0;
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: [picked],
        decision: Decision.clarify,
        confidence: 0.82,
        spoken: question,
        layer: 'clarification',
      );
    }

    // f. A class + a number the home does not have. Capture #8: the
    //    customer chose `light one` twice; this home's lights start at
    //    Light 2. The honest answer names the gap, and the round goes
    //    back to the class question.
    final missing = _missingInstance(norm, p);
    if (missing != null) return missing;

    // g. v11: a bare action answers the whole pending list — `socket two
    //    and three` -> "Socket 2 and Socket 3 — on, off, or status?" ->
    //    `turn on` -> both on. Only when the round's action is still
    //    unknown (an on/off/status round): a which-one class round
    //    already carries the action and needs a member, so a bare
    //    `on on I said on` re-asks instead of switching all 15 lights
    //    (capture #8).
    if (explicitAction != null &&
        p.action == VoiceAction.unknown &&
        p.devices.isNotEmpty) {
      return _executeList(List<String>.from(p.devices), explicitAction);
    }

    // h. Not an answer: a new topic, or noise.
    return _miss(p);
  }

  // --- helpers ----------------------------------------------------------

  /// v11 (capture #21): in a short answer breath the recogniser GLUES
  /// words it cannot segment. The deployed build's own rows:
  ///
  /// * 16:28:41 — `online 15` is `on light 15`: the `on` welded to
  ///   `line`. The deployed clarification layer re-asked "Light 15 —
  ///   on, off, or status?" and the customer had to say the whole
  ///   command again.
  /// * 16:34:12 — `Nightfall` is `light four` in one word. The round
  ///   re-asked and the customer gave up ("Never mind").
  ///
  /// The answer vocabulary is tiny, so a CLOSED squish table is safe
  /// here — and only here, inside an open round: none of these words
  /// occurs in a command surface. `line` itself is dropped from
  /// `online` on purpose: the pending number carries the target, the
  /// `on` carries the action, and a stray `line` cannot be mistaken
  /// for a number (numberFor has no such confusion).
  static const Map<String, List<String>> _answerSquishes = {
    'online': ['on'],
    'offline': ['off'],
    'nightfall': ['night', 'four'],
  };

  List<String> _expandSquishes(List<String> tokens) {
    if (!tokens.any(_answerSquishes.containsKey)) return tokens;
    final out = <String>[];
    for (final t in tokens) {
      final sq = _answerSquishes[t];
      if (sq == null) {
        out.add(t);
      } else {
        out.addAll(sq);
      }
    }
    return out;
  }

  ParsedCommand _execute(String device, VoiceAction action) {
    clear();
    return ParsedCommand(
      action: action,
      devices: [device],
      decision: Decision.execute,
      confidence: 0.85,
      layer: 'clarification',
    );
  }

  ParsedCommand _executeGroup(VoiceAction action, List<String> devices) =>
      _executeList(devices, action);

  /// v11: a list answer executes on every target.
  ParsedCommand _executeList(List<String> devices, VoiceAction action) {
    clear();
    return ParsedCommand(
      action: action,
      devices: devices,
      decision: Decision.execute,
      confidence: 0.85,
      layer: 'clarification',
    );
  }

  /// v11 (capture #20 13:08:10): an interjected question about another
  /// device is answered by the normal parse, never executed against the
  /// open round. It costs a miss and the round survives (capture #17's
  /// contract); two interjections retire it quietly.
  ParsedCommand? _interjection() {
    _misses++;
    if (_misses >= maxMisses) clear();
    return null;
  }

  /// v11 (capture #20 13:12:31): `turn on socket` during a Light round
  /// names a DIFFERENT class — a mind change, not a bare answer for the
  /// pending device. Returns that class word when a power verb is
  /// followed by a class word other than [pendingDevice]'s class.
  String? _otherClassWord(List<String> norm, String pendingDevice) {
    final pendingClass =
        singularizeWord(pendingDevice.toLowerCase().split(' ').first);
    for (final t in norm) {
      final cls = singularizeWord(t);
      if (home.any((d) => d.nameTokens.first == cls) && cls != pendingClass) {
        return cls;
      }
    }
    return null;
  }

  /// v11: open the class round for [cls] with the action [act] remembered
  /// (`turn on socket` -> "Which socket? ..." -> `socket five` executes).
  ParsedCommand _classRound(String cls, VoiceAction act) {
    final members = home
        .where((d) => d.nameTokens.first == cls)
        .map((d) => d.name)
        .toList();
    final question = 'Which $cls? Say "all ${cls}s" for every one, '
        'or one of ${spokenList(members)}.';
    pending = PendingClarification(
      devices: members,
      action: act == VoiceAction.turnOff ? VoiceAction.turnOff : VoiceAction.turnOn,
      question: question,
      classWord: cls,
    );
    _misses = 0;
    return ParsedCommand(
      action: VoiceAction.unknown,
      devices: members,
      decision: Decision.clarify,
      confidence: 0.82,
      spoken: question,
      layer: 'clarification',
    );
  }

  /// v11: `socket two and three` / `socket two light three` — the list
  /// answer. Uses [resolveDeviceList] from grammar.dart.
  List<String>? _listTargets(List<String> norm) {
    var start = 0;
    while (start < norm.length && resolveExact(home, norm, start) == null) {
      start++;
    }
    if (start >= norm.length) return null;
    final list = resolveDeviceList(home, norm, start);
    if (list == null || list.devices.isEmpty) return null;
    return list.devices.map((d) => d.name).toList();
  }

  /// The live state line for one device — the STATUS option of the
  /// round, answered from the home the assistant holds (executed
  /// commands are applied locally, and the app can `syncHome(fresh)`
  /// right before speaking for the real-time read).
  ParsedCommand _stateAnswer(String device) {
    clear();
    return _stateCommand(device);
  }

  ParsedCommand _stateCommand(String device) {
    final matches = home.where((d) => d.name == device).toList();
    final line = matches.isEmpty
        ? "I don't have a $device."
        : '$device is ${matches.first.isOn ? 'on' : 'off'}.';
    return ParsedCommand(
      action: VoiceAction.queryState,
      devices: [device],
      decision: Decision.respond,
      confidence: 0.85,
      spoken: line,
      layer: 'clarification',
    );
  }

  /// One miss. Re-asks while [maxMisses] allows; after that the round
  /// ends with a line that tells the customer the three ways to say
  /// it — a give-up is a respond, never a reject (capture #18
  /// 18:25:02: the answer `84` became "I heard '84' but didn't
  /// understand it." and the whole round was lost to an error tone).
  ParsedCommand? _miss(PendingClarification p) {
    _misses++;
    if (_misses >= maxMisses) {
      clear();
      final giveUp = p.asksOnOffStatus
          ? "Let's try that differently. Say '${p.devices.first} on', "
              "'${p.devices.first} off', or 'is ${p.devices.first} on'."
          : 'Never mind — ask me again any time.';
      return ParsedCommand(
        action: VoiceAction.unknown,
        devices: const [],
        decision: Decision.respond,
        confidence: 0.50,
        spoken: giveUp,
        layer: 'clarification',
      );
    }
    return _reask(p);
  }

  ParsedCommand _reask(PendingClarification p) => ParsedCommand(
        action: VoiceAction.unknown,
        devices: p.devices,
        decision: Decision.clarify,
        confidence: 0.70,
        spoken: p.question,
        layer: 'clarification',
      );

  /// `on`, `off`, `turn on`, `turn it on`, `on please` — and the
  /// frustrated real-world forms capture #8 heard: `on on I said on`,
  /// `I said on`, `just on`. Any SHORT utterance containing exactly
  /// one of on/off is that word's answer. `own` is the accent surface
  /// of `on` the recogniser produced in captures #5/#18.
  VoiceAction? _answerAction(List<String> raw) {
    if (raw.length > 5) return null;
    final joined = raw.join(' ');
    if (joined == 'on' || joined == 'on please' || joined == 'own' ||
        joined == 'yes' || joined == 'yeah' || joined == 'yep') {
      return VoiceAction.turnOn;
    }
    if (joined == 'off' || joined == 'off please' || joined == 'of' ||
        joined == 'no' || joined == 'nope') {
      return VoiceAction.turnOff;
    }
    if (RegExp(r'^(turn|switch|put)\s+(it\s+)?(on|own|off|of)(\s+(it|please))?$')
        .hasMatch(joined)) {
      final on = RegExp(r'\b(on|own)\b').hasMatch(joined) &&
          !RegExp(r'\b(off|of)\b').hasMatch(joined);
      if (on) return VoiceAction.turnOn;
      final off = RegExp(r'\b(off|of)\b').hasMatch(joined);
      if (off) return VoiceAction.turnOff;
      return null;
    }
    final on = raw.contains('on') || raw.contains('own');
    final off = raw.contains('off') || raw.contains('of');
    if (on != off) return on ? VoiceAction.turnOn : VoiceAction.turnOff;
    return null;
  }

  /// A power verb (`turn on/off`, `switch on/off`, `put on/off`).
  bool _hasPowerVerb(List<String> norm) =>
      RegExp(r'\b(turn|switch|put)\s+(on|off)\b')
          .hasMatch(norm.join(' '));

  /// A repeated plural class command (`turn on lights` while
  /// `Which light?` is open) — the action said plus the whole pending
  /// class. Returns (group action, member names).
  (VoiceAction, List<String>)? _pluralClassAction(
      PendingClarification p, List<String> norm) {
    for (var i = 0; i + 1 < norm.length; i++) {
      if (norm[i] != 'turn' && norm[i] != 'switch' && norm[i] != 'put') {
        continue;
      }
      if (norm[i + 1] != 'on' && norm[i + 1] != 'off') continue;
      final after = norm.sublist(i + 2);
      if (after.isEmpty || after.length > 2) continue;
      for (final word in after) {
        if (word.length < 5 || !word.endsWith('s')) continue;
        final singular = word.substring(0, word.length - 1);
        final members = home
            .where((d) => d.nameTokens.first == singular)
            .map((d) => d.name)
            .toList();
        if (members.isEmpty) continue;
        // Only the pending class — a different class is a new topic
        // (handled by the caller's full-command escape).
        final pendingClass = p.classWord ??
            (p.devices.isNotEmpty
                ? p.devices.first.toLowerCase().split(' ').first
                : null);
        if (singular != pendingClass) continue;
        return (
          norm[i + 1] == 'on'
              ? VoiceAction.turnOnGroup
              : VoiceAction.turnOffGroup,
          members
        );
      }
    }
    return null;
  }

  /// `yes`-family -> true, `no`-family -> false, anything else -> null.
  /// Used ONLY for pending group confirmations, where the answer is a
  /// decision, not a state.
  bool? _affirmative(List<String> raw) {
    if (raw.length > 4) return null;
    final joined = raw.join(' ');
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

  /// A class word + a number the home does not have (`light one` when
  /// the lights start at Light 2). Names the gap and re-opens the
  /// class question.
  ParsedCommand? _missingInstance(
      List<String> norm, PendingClarification p) {
    for (var i = 0; i + 1 < norm.length; i++) {
      final n = _ordinal(norm[i + 1]) ?? numberFor(norm[i + 1]);
      if (n == null) continue;
      final cls = singularizeWord(norm[i]);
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
        // v10 win: the action the customer already spoke survives the
        // gap answer — `turn on socket` -> `socket one` (missing) ->
        // `socket two` executes the original turn-on.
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

  /// A group action collapses to a single-device action when the
  /// answer names one device.
  VoiceAction _single(VoiceAction action) =>
      action == VoiceAction.turnOnGroup
          ? VoiceAction.turnOn
          : action == VoiceAction.turnOffGroup
              ? VoiceAction.turnOff
              : action;

  List<String>? _allTarget(List<String> norm, PendingClarification p) {
    final joined = norm.join(' ');
    if (!RegExp(r'\b(all|every)\b').hasMatch(joined)) return null;
    final cls = p.classWord ?? _namedClassIn(norm);
    if (cls != null) {
      // v11.2 (capture #24): `all` acts on EVERY member of the class,
      // including `Tv soket` (`soket` = socket) and `bedroom light`.
      return classGroupMembers(home, cls);
    }
    return p.devices.isNotEmpty ? List<String>.from(p.devices) : null;
  }

  /// The class word named in an answer (`all socket` -> `socket`), if it is
  /// a class that exists in this home and is not a filler.
  String? _namedClassIn(List<String> norm) {
    for (final t in norm) {
      final s = singularizeWord(t);
      if (s == 'all' || s == 'every') continue;
      if (home.any((d) => d.nameTokens.isNotEmpty && d.nameTokens.first == s)) {
        return s;
      }
    }
    return null;
  }

  /// `the second one`, `number three`, `light five`, `socket two` —
  /// searched in the pending candidates first, then the whole home
  /// (preferring the class the customer named, so `socket three`
  /// never lands on Light 3).
  String? _ordinalTarget(List<String> norm, PendingClarification p) {
    // Capture #16 (12:17:50 – 12:18:02): a bare multi-digit token in an
    // answer round (`93`, `97`) is a garbled spoken number (`seven` ->
    // `97`); its TRAILING digit is the instance the customer meant. v9
    // win kept through the c18 rewrite — a clean number still wins when
    // present, so this only fires when no ordinal/number word matched.
    for (var i = norm.length - 1; i >= 0; i--) {
      final t = norm[i];
      if (t.length >= 2 && RegExp(r'^\d+$').hasMatch(t)) {
        final n = int.parse(t[t.length - 1]);
        for (final name in p.devices) {
          final words = name.toLowerCase().split(RegExp(r'\s+'));
          if (words.isNotEmpty && int.tryParse(words.last) == n) return name;
        }
        break;
      }
    }
    int? n;
    String? cls;
    for (var i = 0; i < norm.length; i++) {
      final parsed = _ordinal(norm[i]) ?? numberFor(norm[i]);
      if (parsed != null) {
        n = parsed;
        if (i > 0) cls = singularizeWord(norm[i - 1]);
        break;
      }
    }
    if (n == null) return null;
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

  String? _deviceTarget(List<String> norm) {
    final r = resolveExact(home, norm, 0);
    if (r != null) return r.device.name;
    for (var i = 1; i < norm.length; i++) {
      final r = resolveExact(home, norm, i);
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

/// Question openers — checked on RAW tokens (before the accent
/// aliases run) so a garbled answer is never mistaken for a new
/// topic. The normalised check in [_answerOnOffStatus] uses the
/// normalised first token.
const Set<String> _questionWords = {
  'what', 'whats', 'how', 'which', 'tell', 'show', 'give', 'is', 'are',
  'who', 'when', 'where', 'why',
};

/// The status option's words.
const Set<String> _statusWords = {'status', 'stats', 'state', 'check'};

/// Whole-home words — these make an utterance a new topic even when
/// it also contains a status word (`update my home status`).
const Set<String> _wholeHomeWords = {
  'home', 'house', 'everything', 'report', 'update',
};

/// Lowercase, punctuation gone, apostrophes deleted — and NOTHING
/// else: no filler stripping, no accent aliases. The answer round
/// scans these so `it's okay for phone` is still recognisably the
/// customer answering, not a rewritten question.
List<String> _rawTokens(String utterance) => utterance
    .toLowerCase()
    .replaceAll("'", '')
    .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ')
    .split(' ')
    .where((w) => w.isNotEmpty)
    .toList();
