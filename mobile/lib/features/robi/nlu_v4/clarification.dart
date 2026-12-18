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

    // 1. A bare action answers an on/off question.
    final bare = _bareAction(tokens);
    if (bare != null) {
      final target = _singleTarget(p);
      if (target == null) {
        _misses++;
        if (_misses >= maxMisses) {
          clear();
          return null;
        }
        return _reask(p);
      }
      return _execute(target, bare, layer: 'clarification');
    }

    // 2. `all` / `all lights` / `every light` -> the whole class.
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

    // 3. An ordinal or a device name picks a member: `the second one`,
    //    `light five`, `socket two`. The action is only known when the
    //    pending question had one; otherwise this is the `which socket?`
    //    round and the answer still needs on/off.
    final picked = _ordinalTarget(tokens, p) ?? _deviceTarget(tokens);
    if (picked != null) {
      if (p.action == VoiceAction.unknown) {
        // `which socket?` -> `socket two` -> still needs on/off.
        pending = PendingClarification(
          devices: [picked],
          action: VoiceAction.unknown,
          question: '$picked — on or off?',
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
      return _execute(picked, _single(p.action), layer: 'clarification');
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

  /// `on`, `off`, `yes`, `no`, `turn it on`, `switch it off`.
  ///
  /// Capture #8 heard the customer's "on" as `on on I said on`. The recogniser
  /// echoes words and adds fillers; a short answer whose only meaningful
  /// tokens are on/off must still resolve the pending command. Requiring an
  /// exact string was how a correct answer got dropped.
  VoiceAction? _bareAction(List<String> tokens) {
    final joined = tokens.join(' ');
    const fillers = {'i', 'said', 'please', 'the'};
    final words = tokens.where((t) => !fillers.contains(t)).toList();
    if (words.isNotEmpty && words.every((w) => w == 'on')) {
      return VoiceAction.turnOn;
    }
    if (words.isNotEmpty && words.every((w) => w == 'off')) {
      return VoiceAction.turnOff;
    }
    if (words.length == 1 &&
        const {'yes', 'yeah', 'yep', 'okay', 'ok'}.contains(words.first)) {
      return VoiceAction.turnOn;
    }
    if (words.length == 1 && const {'no', 'nope'}.contains(words.first)) {
      return VoiceAction.turnOff;
    }
    if (RegExp(r'^(turn|switch|put)\s+it\s+(on|off)$').hasMatch(joined) ||
        RegExp(r'^(turn|switch|put)\s+(on|off)\s+it$').hasMatch(joined)) {
      return joined.endsWith('on') ? VoiceAction.turnOn : VoiceAction.turnOff;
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
    int? n;
    for (final token in tokens) {
      final parsed = _ordinal(token) ?? numberFor(token);
      if (parsed != null) {
        n = parsed;
        break;
      }
    }
    if (n == null) return null;
    for (final name in p.devices) {
      final words = name.toLowerCase().split(RegExp(r'\s+'));
      if (words.isNotEmpty && int.tryParse(words.last) == n) return name;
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
