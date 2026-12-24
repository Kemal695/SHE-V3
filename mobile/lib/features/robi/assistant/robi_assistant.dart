/// The assistant session — the layer that makes Robi feel like one assistant
/// rather than a parser.
///
/// Capture #7 listed four failures the customer hit in ten minutes. Two were
/// grammar (fixed in `nlu/`), one was telemetry (fixed in `wake/`), and the
/// rest were conversation: a clarification that did not survive its answer, a
/// report repeated verbatim, a command executed when the device was already in
/// that state. This file owns that conversation state.
///
/// What it adds on top of [RobiNluV4.parse]:
///
/// 1. **The clarification round** ([ClarificationSession]): `socket` ->
///    `which socket?` -> `socket two` -> `on or off?` -> `on` executes.
/// 2. **Pronouns**: `turn it off` refers to the device the customer just
///    named. No more "I heard 'turn it off' but didn't understand it".
/// 3. **Idempotent commands**: `turn on socket two` when Socket 2 is already
///    on answers "Socket 2 is already on" instead of queueing a no-op.
/// 4. **No verbatim repeat**: the same whole-home report twice in 30 seconds
///    gets "Nothing has changed since I last checked", not 24 device names.
/// 5. **Short confirmations**: an execution speaks one short line
///    (`Socket 2 on.`), which is what makes an assistant feel responsive
///    instead of silent.
library;

import '../nlu_v4/clarification.dart';
import '../nlu_v4/model.dart';
import '../nlu_v4/nlu.dart';
import '../nlu_v4/status_report.dart' as status;

/// What the app should do with one user turn.
class AssistantTurn {
  const AssistantTurn({
    required this.command,
    required this.spoken,
    required this.layer,
    this.rewritten = false,
  });

  /// The final command: speak [spoken], and execute when
  /// `command.decision == Decision.execute`.
  final ParsedCommand command;

  /// The line to speak. Null means stay silent.
  final String? spoken;

  /// Which layer produced the answer (`grammar`, `status`, `clarification`,
  /// `assistant`, ...).
  final String layer;

  /// True when the assistant rewrote the utterance (pronoun or clarification)
  /// before parsing — the JSONL row should say so.
  final bool rewritten;

  bool get execute => command.decision == Decision.execute;

  @override
  String toString() => 'AssistantTurn(${command.action.name}, '
      '${command.decision.name}, layer=$layer, speak=${spoken ?? '-'})';
}

class RobiAssistant {
  RobiAssistant({
    required List<Device> home,
    RobiNluV4? nlu,
    ClarificationSession? clarifications,
    this.repeatWindow = const Duration(seconds: 30),
    DateTime Function()? now,
  }) {
    // The assistant owns its copy: an executed command is applied to it at
    // once, so the report that follows a turn-on is truthful even before
    // the backend round-trip lands (capture #5/#6: "None is on" 24 s after
    // Socket 2 was switched on).
    _home = List.of(home);
    this.nlu = nlu ?? RobiNluV4(_home);
    this.clarifications =
        clarifications ?? ClarificationSession(home: _home);
    _now = now ?? DateTime.now;
  }

  late final List<Device> _home;

  /// The assistant's view of the home. Refresh it from the live providers
  /// with [syncHome] whenever the app has fresher state.
  List<Device> get home => List.unmodifiable(_home);

  late final RobiNluV4 nlu;
  late final ClarificationSession clarifications;

  /// How long an identical whole-home report stays "already answered".
  final Duration repeatWindow;
  late final DateTime Function() _now;

  List<String> lastDevices = const [];
  String? _lastReport;
  DateTime? _lastReportAt;
  bool _hintSpoken = false;

  /// True while a question is waiting for its answer.
  bool get awaitingAnswer => clarifications.isOpen;

  /// Handles one utterance and returns what to do.
  AssistantTurn handle(String utterance, {bool fromWake = false}) {
    final trimmed = utterance.trim();
    if (trimmed.isEmpty) {
      return AssistantTurn(
        command: ParsedCommand.reject(trimmed),
        spoken: null,
        layer: 'assistant',
      );
    }

    var text = _resolvePronouns(trimmed);
    final rewritten = text != trimmed;

    // 1. An open clarification gets the first chance to answer.
    if (clarifications.isOpen) {
      final answered = clarifications.answer(text);
      if (answered != null) {
        if (answered.decision == Decision.execute) {
          // Same contract as the direct path below: an executed command
          // is applied to the assistant's copy of the home at once, so
          // the report that follows the round is truthful (capture
          // #5/#6 class: `socket` -> `socket two` -> `on` said
          // "Socket 2 on." and the next `what is on` answered
          // "Nothing is on.").
          if (_isPowerAction(answered.action)) {
            _applyLocally(answered);
          }
          lastDevices = List<String>.from(answered.devices);
          clarifications.clear();
        }
        return AssistantTurn(
          command: answered,
          spoken: answered.spoken ??
              (answered.decision == Decision.execute
                  ? _confirmation(answered)
                  : null),
          layer: 'clarification',
          rewritten: true,
        );
      }
    }

    // 2. Normal parse.
    final command = nlu.parse(text);

    // 2a. A status report is not read twice in half a minute. This runs
    //     before the execute branch because v4 models a report as
    //     `execute` (the app refreshes state and speaks) — the repeat
    //     short-circuits the second reading only. A REFRESH
    //     (`update my home status`, capture #13) is exempt: the customer
    //     explicitly asked for the state again, so the fresh line is
    //     always spoken.
    if (command.layer == 'status' &&
        command.action != VoiceAction.refreshHome &&
        command.spoken != null) {
      final now = _now();
      final repeat = _lastReport == command.spoken &&
          _lastReportAt != null &&
          now.difference(_lastReportAt!) < repeatWindow;
      _lastReport = command.spoken;
      _lastReportAt = now;
      if (repeat) {
        const short = 'Nothing has changed since I last checked.';
        return AssistantTurn(
          command: ParsedCommand(
            action: command.action,
            devices: command.devices,
            decision: Decision.respond,
            confidence: command.confidence,
            spoken: short,
            layer: 'assistant',
          ),
          spoken: short,
          layer: 'assistant',
          rewritten: rewritten,
        );
      }
    }

    if (command.decision == Decision.clarify) {
      _ask(command);
      return AssistantTurn(
        command: command,
        spoken: command.spoken,
        layer: command.layer,
        rewritten: rewritten,
      );
    }

    if (command.decision == Decision.execute) {
      // Capture #16, 12:15:04–12:15:35: `is Socket 3` (and four more
      // state questions) reached the execute branch with NO spoken
      // line, fell through to `_confirmation`, and the app answered
      // "Done." — the customer asked a question and was told a
      // switch happened. A state question with no spoken line is a
      // question: answer it from the assistant's live copy of the
      // home. (The status layer sets its own `spoken` and keeps its
      // execute contract — only the BARE state question is answered
      // here.)
      if (command.action == VoiceAction.queryState &&
          command.spoken == null) {
        final stateAnswer = _stateAnswer(command);
        if (stateAnswer != null) {
          // v10 (capture #17): answering an interjected state question
          // does NOT close an open round. The question guard in the
          // clarification session already counted the miss — the
          // customer asked "is socket 2 on?" mid-round, gets their
          // answer, and their pending on/off question is still live
          // for the bare `on` that follows. The round retires on its
          // own after the second miss.
          return AssistantTurn(
            command: ParsedCommand(
              action: command.action,
              devices: command.devices,
              decision: Decision.respond,
              confidence: command.confidence,
              spoken: stateAnswer,
              layer: command.layer,
            ),
            spoken: stateAnswer,
            layer: command.layer,
            rewritten: rewritten,
          );
        }
      }
      clarifications.clear();
      final already = _alreadyInState(command);
      if (already != null) {
        return AssistantTurn(
          command: ParsedCommand(
            action: command.action,
            devices: command.devices,
            decision: Decision.respond,
            confidence: command.confidence,
            spoken: already,
            layer: 'assistant',
          ),
          spoken: already,
          layer: 'assistant',
          rewritten: rewritten,
        );
      }
      // Only a power action remembers its targets: a status report names
      // every device, and "turn it off" must not mean all 24.
      if (_isPowerAction(command.action)) {
        _applyLocally(command);
        lastDevices = List<String>.from(command.devices);
      }
      return AssistantTurn(
        command: command,
        spoken: command.spoken ?? _confirmation(command),
        layer: command.layer,
        rewritten: rewritten,
      );
    }

    if (command.decision == Decision.execute ||
        (command.decision == Decision.respond &&
            _isPowerAction(command.action))) {
      // v10: only a command that ACTED (or was idempotently answered
      // as already-in-state) retires an open round. A question, a
      // report, a conversational reply — those are interjections; the
      // clarification session's own miss counter decides when the
      // round dies (capture #17: the round died at every question and
      // the customer's answer then landed on nothing).
      clarifications.clear();
    }

    // A rejected utterance gets one helpful hint per session — SHORT:
    // capture #17, 16:16:45, the customer's own ask ("update me in
    // short and precise way") applies to the failure line too. The
    // v6 line pitched every capability ("I can switch lights and
    // sockets, or tell you what's on. Try 'turn on socket two'.") —
    // two sentences at the exact moment the customer least wants
    // them. One example is enough.
    if (command.decision == Decision.reject && !_hintSpoken) {
      _hintSpoken = true;
      const hint = " Try 'turn on socket two'.";
      return AssistantTurn(
        command: ParsedCommand(
          action: command.action,
          devices: command.devices,
          decision: Decision.reject,
          confidence: command.confidence,
          spoken: '${command.spoken}$hint',
          layer: command.layer,
        ),
        spoken: '${command.spoken}$hint',
        layer: 'assistant',
        rewritten: rewritten,
      );
    }

    return AssistantTurn(
      command: command,
      spoken: command.spoken,
      layer: command.layer,
      rewritten: rewritten,
    );
  }

  /// Ends the conversation (app backgrounded, screen closed). Keeps
  /// [lastDevices] — "turn it off" after reopening still refers to something —
  /// but drops an unanswered question.
  void endSession() {
    clarifications.clear();
    _lastReport = null;
    _lastReportAt = null;
  }

  // --- helpers ----------------------------------------------------------

  void _ask(ParsedCommand command) {
    final devices = command.devices;
    String? classWord;
    if (devices.length > 1) {
      final firstTokens = devices
          .map((d) => d.toLowerCase().split(RegExp(r'\s+')).first)
          .toSet();
      if (firstTokens.length == 1) classWord = firstTokens.first;
    }
    clarifications.ask(PendingClarification(
      devices: devices,
      action: command.action,
      question: command.spoken ?? 'Which one?',
      classWord: classWord,
    ));
    // Capture #18: while `Socket 4 — on, off, or status?` is open, a
    // pronoun answer (`is it on`, `turn it on`, `what about it`) must
    // resolve to the device being asked about. lastDevices is the
    // pronoun target, so it moves to the pending device when the
    // question names exactly one.
    if (devices.length == 1) {
      lastDevices = List<String>.from(devices);
    }
  }

  /// The spoken answer for a state question, from the assistant's
  /// live copy of the home. Capture #16 proof rows (home state at the
  /// time: Socket 4, Socket 6, Socket 7 on; Socket 2, Socket 3 off):
  ///
  /// * `is Socket 3`      -> `Socket 3 is off.`   (was: `Done.`)
  /// * `is okay too on`   -> `Socket 2 is on.`    (was: `Done.`)
  /// * `is socket for`    -> `Socket 4 is on.`    (was: `Done.`)
  /// * `is socket6`       -> `Socket 6 is on.`    (was: `Done.`)
  ///
  /// Returns null for non-state commands. A device the home does not
  /// have gets the honest gap line, never a fabricated state.
  String? _stateAnswer(ParsedCommand command) {
    if (command.action != VoiceAction.queryState) return null;
    final targets = <Device>[];
    for (final name in command.devices) {
      final matches = _home.where((d) => d.name == name);
      if (matches.isEmpty) {
        return _missingDeviceLine(name);
      }
      targets.add(matches.first);
    }
    if (targets.isEmpty) return null;
    if (targets.length == 1) {
      final d = targets.first;
      return '${d.name} is ${d.isOn ? 'on' : 'off'}.';
    }
    // A class question (`what about the sockets` shape that reached
    // here with several devices): summarise, do not list 21 names.
    final on = targets.where((d) => d.isOn).toList();
    if (on.isEmpty) return 'None of the ${targets.length} is on.';
    if (on.length == targets.length) {
      return 'All ${targets.length} are on.';
    }
    return '${on.length} of ${targets.length} are on: '
        '${naturalPreview(on.map((d) => d.name).toList())}. '
        '${targets.length - on.length} '
        '${targets.length - on.length == 1 ? 'is' : 'are'} off.';
  }

  /// `I don't have a Light 1. I have Light 2, Light 3, ...` — the
  /// honest gap answer, already proven on device in capture #16
  /// (12:22:46 `is a light one on`).
  String _missingDeviceLine(String name) {
    final cls = name.toLowerCase().split(RegExp(r'\s+')).first;
    final members = _home
        .where((d) => d.nameTokens.first == cls)
        .map((d) => d.name)
        .toList();
    if (members.isEmpty) {
      return 'I don\'t have a device called $name.';
    }
    return 'I don\'t have a $name. I have ${spokenList(members)}.';
  }

  /// Replaces `it` / `that` / `them` with the devices the customer just named.
  String _resolvePronouns(String utterance) {
    if (lastDevices.isEmpty) return utterance;
    final target = lastDevices.join(' and ');
    var text = utterance;

    // `turn it off` -> `turn off <device>` (the grammar's verb-first shape).
    text = text.replaceAllMapped(
      RegExp(r'\b(turn|switch|put)\s+it\s+(on|off)\b', caseSensitive: false),
      (m) => '${m[1]} ${m[2]} $target',
    );
    // `it on` / `that off` -> `<device> on` / `<device> off`.
    text = text.replaceAllMapped(
      RegExp(r'\b(it|that)\s+(on|off)\b', caseSensitive: false),
      (m) => '$target ${m[2]}',
    );
    // A bare `it` / `that` / `them` in a short utterance — but ONLY
    // in a command shape (a power verb or an on/off word).
    // Capture #16 probe: `\b(it)\b` also matched the `it` of `it's`
    // (the apostrophe is a word boundary), so right after a power
    // command every `it's okay to ...` utterance was rewritten to
    // `<last device>'s okay to ...` and parsed as the LAST device.
    // The lookahead refuses the `it` of `it's`/`its`.
    // Capture #17: `suck it three` (the garbled "socket three") has a
    // bare `it` that is part of the CLASS SOUND, not a pronoun — the
    // rewrite turned it into `suck Socket 6 three` and the customer's
    // "three" was lost to the last device. A verbless, on/off-less
    // utterance keeps its sounds; `turn it off`, `switch it on`,
    // `turn them on` keep their pronouns.
    final commandShaped =
        RegExp(r'\b(turn|switch|put|set|dim|make)\b|\b(on|off)\b',
                caseSensitive: false)
            .hasMatch(text);
    if (commandShaped &&
        RegExp(r"\b(it|that|them)\b(?!['\u2019]?s\b)",
                caseSensitive: false)
            .hasMatch(text)) {
      text = text.replaceAllMapped(
        RegExp(r"\b(it|that|them)\b(?!['\u2019]?s\b)",
            caseSensitive: false),
        (_) => target,
      );
    }
    return text;
  }

  /// "Socket 2 is already on." — or null when the command should execute.
  String? _alreadyInState(ParsedCommand command) {
    final want = command.action == VoiceAction.turnOn ||
        command.action == VoiceAction.turnOnGroup;
    final isOffCommand = command.action == VoiceAction.turnOff ||
        command.action == VoiceAction.turnOffGroup;
    if (!want && !isOffCommand) return null;

    final targets = <Device>[];
    for (final name in command.devices) {
      final matches = _home.where((d) => d.name == name);
      if (matches.isEmpty) return null;
      targets.add(matches.first);
    }

    final allThere = targets.every((d) => d.isOn == want);
    if (!allThere) return null;

    if (targets.length == 1) {
      return '${targets.first.name} is already ${want ? 'on' : 'off'}.';
    }
    return 'All ${targets.length} are already ${want ? 'on' : 'off'}.';
  }

  /// Applies an executed command to the assistant's copy of the home, so the
  /// next report and the next idempotency check see the change immediately.
  void _applyLocally(ParsedCommand command) {
    final on = command.action == VoiceAction.turnOn ||
        command.action == VoiceAction.turnOnGroup;
    final off = command.action == VoiceAction.turnOff ||
        command.action == VoiceAction.turnOffGroup;
    if (!on && !off) return;
    for (var i = 0; i < _home.length; i++) {
      final d = _home[i];
      if (!command.devices.contains(d.name)) continue;
      _home[i] = Device(d.name, isOn: on, brightness: d.brightness);
    }
  }

  /// Replaces the assistant's home with fresher state from the app's live
  /// providers. Call it after a backend refresh, not before every utterance.
  void syncHome(List<Device> fresh) {
    _home
      ..clear()
      ..addAll(fresh);
  }

  /// The whole-home status line for the CURRENT home. The app speaks
  /// this after executing a `refreshHome` turn: refresh the device
  /// providers, `syncHome(fresh)`, then say THIS line instead of the
  /// turn's `spoken` (which was built before the refresh). Capture #13:
  /// `update my home status` must read the LIVE state, not the snapshot
  /// the assistant had when the sentence started.
  String statusReport() => status.homeStatusReport(_home);

  /// The live state line for one device — the STATUS option of the
  /// clarification round, for the app that refreshes before speaking
  /// (capture #18's "update the real time status" contract):
  ///
  /// ```dart
  /// final turn = assistant.handle(transcript);   // status answer
  /// final fresh = await devices.refresh();
  /// assistant.syncHome(fresh);
  /// await ttsRouter.speak(assistant.deviceStateLine(turn.command.devices));
  /// ```
  ///
  /// Falls back to the turn's own spoken line when the devices are
  /// unknown.
  String deviceStateLine(List<String> names) {
    final targets = <Device>[];
    for (final name in names) {
      final matches = _home.where((d) => d.name == name);
      if (matches.isEmpty) return "I don't have a $name.";
      targets.add(matches.first);
    }
    if (targets.length == 1) {
      return '${targets.first.name} is ${targets.first.isOn ? 'on' : 'off'}.';
    }
    final on = targets.where((d) => d.isOn).length;
    return '${names.length} devices, $on on.';
  }

  static bool _isPowerAction(VoiceAction action) =>
      action == VoiceAction.turnOn ||
      action == VoiceAction.turnOff ||
      action == VoiceAction.turnOnGroup ||
      action == VoiceAction.turnOffGroup ||
      action == VoiceAction.setBrightness;

  String _confirmation(ParsedCommand command) {
    switch (command.action) {
      case VoiceAction.turnOn:
      case VoiceAction.turnOff:
        // v11 (capture #20: "I can't turn on and off two devices at
        // once"): a list command confirms every target in one short
        // line — `Socket 2 and Light 3 on.` — in the order the
        // customer SAID them; a long list falls back to the sorted
        // natural preview ("Light 2 to Light 4").
        final on = command.action == VoiceAction.turnOn;
        final names = command.devices;
        final String list;
        if (names.length == 1) {
          list = names.first;
        } else if (names.length <= 3) {
          list =
              '${names.sublist(0, names.length - 1).join(', ')} '
              'and ${names.last}';
        } else {
          list = spokenList(names);
        }
        return '$list ${on ? 'on' : 'off'}.';
      // Capture #16: this `default` arm is where `is Socket 3` became
      // "Done." — a state question must never confirm a switch. The
      // interception in `handle` answers it earlier; this arm is the
      // belt-and-braces for any path that still reaches it.
      case VoiceAction.queryState:
        return _stateAnswer(command) ??
            'Which device do you mean?';
      case VoiceAction.turnOnGroup:
      case VoiceAction.turnOffGroup:
        final on = command.action == VoiceAction.turnOnGroup;
        return command.devices.length == 1
            ? '${command.devices.first} ${on ? 'on' : 'off'}.'
            : '${on ? 'On' : 'Off'}: ${command.devices.length} devices.';
      case VoiceAction.setBrightness:
        return '${command.devices.first} set.';
      default:
        return 'Done.';
    }
  }
}
