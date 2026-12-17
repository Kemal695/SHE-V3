// =============================================================================
// SHE V3 — Shared command brain (Plan §4 unified pipeline)
// =============================================================================
// Both entry points (the manual FAB / voice screen and the native wake word)
// call [HandleUtterance.handleUtterance]. It is the single place that decides
// whether to execute, and it keeps one clarification/confirmation dialogue open
// across utterances (the spec's "shared command brain").
//
// Order (Plan §4): control intents -> normalize (in the NLU) -> parse ->
// resolve -> safety policy -> execute (via CommandExecutor).
//
// DIALOGUE, NOT A REMOTE CONTROL
// ------------------------------
// A clarification is only useful if the ANSWER is understood. Robi asks "Which
// one — Light 1, Light 2?" and then used to hand "light 1" to the full command
// parser, which saw no verb and answered "I did not understand". The answer is
// now resolved against the open question (see clarification_resolver.dart):
// a bare name, an ordinal ("the second one"), "the other one", a bare level or
// a user group all fill the missing field, and the action is preserved.
//
// The outcome also says whether a question is open (`awaitingAnswer`), so the
// UI can keep the microphone warm instead of making the user tap again — the
// "continued conversation" behaviour people expect from a voice assistant.
// =============================================================================

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../data/semantic_intent_resolver.dart';
import '../data/voice_diagnostics.dart';
import '../data/amharic_normalizer.dart';
import '../domain/command_nlu.dart';
import '../domain/command_safety_policy.dart';
import '../domain/assistant_intelligence.dart';
import '../domain/clarification_resolver.dart';
import '../domain/control_intents.dart';
import '../domain/voice_command.dart';
import '../domain/command_result.dart';
import 'voice_session.dart';
import 'command_executor.dart';
import '../../../core/logging/app_logger.dart';

/// Everything a surface needs to render the outcome of one utterance.
///
/// [awaitingAnswer] is true when Robi just asked a question and is waiting for
/// the answer; [candidates] are the labels it offered (for chips).
typedef UtteranceOutcome = ({
  VoiceIntent intent,
  String message,
  List<String> suggestions,
  bool awaitingAnswer,
  List<String> candidates,
});

class HandleUtterance {
  final Ref ref;
  final CommandExecutor executor;

  HandleUtterance(this.ref, this.executor);

  /// Cloud fallback for the phrasings the grammar does not know.
  late final SemanticIntentResolver _semantic = SemanticIntentResolver(ref);

  /// Dialogue state. A pending confirmation is tied to the stored transcript
  /// (re-read at execution time, so a rename cannot send a command to the
  /// wrong channel) and to a transaction id owned by [_session].
  VoiceSession? _session;
  String? _pendingTranscript;

  /// The interpretation that produced the open question. Kept so an answer can
  /// be merged into it without re-parsing the original sentence (which would
  /// lose implied devices and the ambiguity candidates).
  NluResult? _pendingResult;

  /// What the user just talked about, so "turn it off" can follow
  /// "turn on the bedroom light". See AssistantMemory.
  // ignore: prefer_final_fields
  AssistantMemory _memory = const AssistantMemory();

  /// The last executed, invertible action — what "undo" reverses. One slot,
  /// short TTL, cleared after use: undo is a convenience, not a history.
  VoiceIntent? _lastAction;
  DateTime? _lastActionAt;

  void _expireIfStale() {
    final s = _session;
    if (s == null) return;
    s.tick();
    if (!s.isOpen) _clearDialogue();
  }

  void _clearDialogue() {
    _session = null;
    _pendingTranscript = null;
    _pendingResult = null;
  }

  VoiceIntent _toIntent(NluResult r) => VoiceIntent(
        action: r.action,
        devices: r.devices,
        group: r.group,
        sceneId: r.sceneId,
        deviceGroup: r.deviceGroup,
        automation: r.automation,
        locked: r.locked,
        fromCustom: r.fromCustom,
        level: r.level,
        confidence: r.confidence,
      );

  UtteranceOutcome _outcome({
    required VoiceIntent intent,
    required String message,
    List<String> suggestions = const [],
    bool awaitingAnswer = false,
    List<String> candidates = const [],
  }) =>
      (
        intent: intent,
        message: message,
        suggestions: suggestions,
        awaitingAnswer: awaitingAnswer,
        candidates: candidates,
      );

  List<String> _candidateLabels(NluResult r) =>
      r.candidates.map((c) => c.device.label).toList(growable: false);

  /// Interpret [transcript], decide whether it is safe to run, and either run
  /// it or ask a question. Returns the same shape the UI already consumes.
  Future<UtteranceOutcome> handleUtterance(
    String transcript, {
    required String homeId,
    required bool latinDeviceTokens,
    required bool amharic,
  }) async {
    _expireIfStale();

    appLogger.d('Voice: heard "${transcript.replaceAll("\n", " ")}" '
        '(amharic=$amharic, latinTokens=$latinDeviceTokens)');
    VoiceLog.log('heard="$transcript" amharic=$amharic '
        'latinTokens=$latinDeviceTokens');

    final speaksEthiopic = transcript.trim().isNotEmpty &&
        amharicNormalizer.containsEthiopic(transcript);
    // The am-ET recognizer frequently injects stray Ethiopic characters
    // (punctuation like ።, or transliterated fragments) into an English
    // utterance. The previous `effectiveLatin = latinDeviceTokens ||
    // !speaksEthiopic` therefore flipped to FALSE the moment any Ethiopic crept
    // in, which disabled English question-word / verb / device-token detection —
    // so "is soket 2 on" (which the device matcher DOES resolve to Socket 2)
    // fell through to `unknown`. Re-enable Latin parsing whenever the transcript
    // still contains Latin letters, so a mixed/English utterance is never
    // silently downgraded to Amharic-only parsing. Amharic verbs/words are still
    // detected via the `amharic` flag, so this does not weaken genuine Amharic.
    final hasLatin = transcript.trim().isNotEmpty &&
        amharicNormalizer.containsLatin(transcript);
    final effectiveLatin =
        latinDeviceTokens || !speaksEthiopic || hasLatin;

    // ---- 1. Is this a reply to an open question? -------------------------
    final session = _session;
    final pending = _pendingTranscript;
    if (session != null && pending != null && session.isOpen) {
      final match = controlIntentClassifier.classify(
        transcript,
        expecting: session.expectation,
      );
      final step = session.onControl(
        match,
        transactionId: session.transactionId,
      );

      switch (step) {
        case SessionStep.cancelled:
          _clearDialogue();
          return _outcome(
            intent: const VoiceIntent.unknown(),
            message: 'Cancelled — nothing was changed.',
          );

        case SessionStep.execute:
          // A "yes" to a confirmation. Execute the interpretation that was
          // actually proposed — including any implied device — rather than
          // re-parsing the old transcript.
          final proposed = _pendingResult;
          _clearDialogue();
          if (proposed == null) {
            return _outcome(
              intent: const VoiceIntent.unknown(),
              message: 'Sorry, that question has expired.',
            );
          }
          final execT0 = DateTime.now();
          final result = await executor.executeIntent(
            _toIntent(proposed),
            homeId: homeId,
          );
          VoiceDiagnostics.traceStage(
            'execute',
            durationMs: DateTime.now().difference(execT0).inMilliseconds,
          );
          _rememberAction(result);
          return _outcome(
            intent: result.intent,
            message: result.message,
            suggestions: followUpSuggestions(result.intent),
          );

        case SessionStep.notUnderstood:
          return _outcome(
            intent: const VoiceIntent.unknown(),
            message: session.currentQuestion ?? 'Sorry, can you say that again?',
            awaitingAnswer: true,
            candidates: _candidateLabels(_pendingResult ?? const NluResult.empty()),
          );

        case SessionStep.interpret:
          // Either a correction ("no, the other room") or a plain answer to an
          // open clarification. Both are slot fills, not fresh commands.
          if (session.awaitingClarification) {
            return _answerAndAct(
              match.correctionText ?? transcript,
              homeId: homeId,
              latinDeviceTokens: effectiveLatin,
              amharic: amharic,
            );
          }
          return _decideAndAct(
            match.correctionText ?? transcript,
            homeId: homeId,
            latinDeviceTokens: effectiveLatin,
            amharic: amharic,
          );

        default:
          break;
      }
    }

    // ---- 2. Undo, outside any dialogue -----------------------------------
    // "undo that" is a control intent in the spec (§6.1) and must not be parsed
    // as a device command. With no session open it still reverses the last
    // invertible action.
    final standalone = controlIntentClassifier.classify(transcript);
    if (standalone.intent == ControlIntent.undo) {
      return _undo(homeId: homeId);
    }

    // ---- 3. A fresh command ----------------------------------------------
    return _decideAndAct(
      transcript,
      homeId: homeId,
      latinDeviceTokens: effectiveLatin,
      amharic: amharic,
    );
  }

  /// Resolve a bare answer against the question that is open, then act on the
  /// merged interpretation.
  Future<UtteranceOutcome> _answerAndAct(
    String answer, {
    required String homeId,
    required bool latinDeviceTokens,
    required bool amharic,
  }) async {
    final pending = _pendingResult;
    if (pending == null) {
      return _decideAndAct(
        answer,
        homeId: homeId,
        latinDeviceTokens: latinDeviceTokens,
        amharic: amharic,
      );
    }
    final ctx = await executor.loadContext(homeId);
    final resolution = resolveClarificationAnswer(
      answer: answer,
      pending: pending,
      devices: ctx.devices,
      scenes: ctx.scenes,
      groups: ctx.groups,
      automations: ctx.automations,
      customCommands: ctx.customCommands,
      candidates: pending.candidates,
      latinDeviceTokens: latinDeviceTokens,
      amharic: amharic,
    );
    VoiceLog.log('clarify: answer="$answer" -> ${resolution.source} '
        'target=${resolution.result.deviceLabels}');

    if (!resolution.namedTarget) {
      // The grammar could not place the answer. Before re-asking, give the
      // semantic fallback one chance to resolve it ("the blue one", "the one in
      // the back"). It only answers with catalogue ids.
      final semantic = await _semantic.resolve(
        transcript: answer,
        hypotheses: const [],
        ctx: ctx,
        language: pending.language,
        amharic: amharic,
      );
      if (semantic != null) {
        return _actOnResult(
          semantic,
          homeId: homeId,
          latinDeviceTokens: latinDeviceTokens,
        );
      }
      // The answer did not resolve the field. Re-ask once (the session owns the
      // retry budget) instead of pretending the user said a new command.
      _session?.onUnusableAnswer();
      return _outcome(
        intent: _toIntent(pending),
        message: _session?.currentQuestion ??
            'Which one — ${_candidateLabels(pending).join(', ')}?',
        awaitingAnswer: true,
        candidates: _candidateLabels(pending),
      );
    }
    return _actOnResult(
      resolution.result,
      homeId: homeId,
      latinDeviceTokens: latinDeviceTokens,
    );
  }

  /// Choose the hypothesis that parses best out of everything the recognizer
  /// offered for one utterance.
  ///
  /// The top hypothesis is often mangled while a lower-ranked one is usable —
  /// measured on the LE6:
  ///
  ///   alternates=["turn on second one socket sock",
  ///               "turn on socket one socket to sock", …]
  ///
  /// Only the second yields a device list. Ranking: a known parse always beats
  /// an unknown one, then confidence decides, with explicit device targets
  /// preferred over a blanket group action ("socket 1 and 2" over "all sockets").
  Future<String> bestHypothesis(
    List<String> hypotheses, {
    required String homeId,
    required bool latinDeviceTokens,
    required bool amharic,
  }) async {
    if (hypotheses.length <= 1) {
      return hypotheses.isEmpty ? '' : hypotheses.first;
    }
    final ctx = await executor.loadContext(homeId);
    var best = hypotheses.first;
    var bestScore = -1.0;
    for (final h in hypotheses) {
      if (h.trim().isEmpty) continue;
      // Same Latin-eligibility rule as the entry point below: a transcript that
      // still contains Latin letters must be parsed with Latin tokens, even in
      // Amharic mode, so the am-ET model's stray Ethiopic does not downgrade it
      // to unknown. Without this, the alternates of an English query in Amharic
      // mode all score 0 and the recognizer's top guess (often garbled) wins.
      final hSpeaksEthiopic =
          h.trim().isNotEmpty && amharicNormalizer.containsEthiopic(h);
      final hHasLatin =
          h.trim().isNotEmpty && amharicNormalizer.containsLatin(h);
      final hLatin = latinDeviceTokens || !hSpeaksEthiopic || hHasLatin;
      final r = commandNlu.interpret(
        h,
        devices: ctx.devices,
        scenes: ctx.scenes,
        groups: ctx.groups,
        automations: ctx.automations,
        customCommands: ctx.customCommands,
        latinDeviceTokens: hLatin,
        amharic: amharic,
      );
      var score = r.action == VoiceAction.unknown ? 0.0 : r.confidence;
      if (r.action != VoiceAction.unknown) {
        // A named target beats a blanket group action, and a longer target list
        // is more specific than a shorter one — measured against the real
        // alternates of "turn on socket 1 socket 2 and light 1":
        //   "turn on second one socket sock"     -> all sockets   (0.80)
        //   "turn on socket one socket sock"     -> Socket 1      (0.83)
        //   "turn on socket one socket to sock"  -> Socket 1 + 2  (0.84)  <- wins
        score += 0.01 * r.devices.length;
        if (r.action == VoiceAction.turnAllOn ||
            r.action == VoiceAction.turnAllOff) {
          score -= 0.05;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        best = h;
      }
    }
    if (best != hypotheses.first) {
      VoiceLog.log(
          'best hypothesis="$best" chosen over "${hypotheses.first}"');
    }
    return best;
  }

  Future<UtteranceOutcome> _decideAndAct(
    String transcript, {
    required String homeId,
    required bool latinDeviceTokens,
    required bool amharic,
  }) async {
    final ctx = await executor.loadContext(homeId);
    final t0 = DateTime.now();
    final result = commandNlu.interpret(
      transcript,
      devices: ctx.devices,
      scenes: ctx.scenes,
      groups: ctx.groups,
      automations: ctx.automations,
      customCommands: ctx.customCommands,
      latinDeviceTokens: latinDeviceTokens,
      amharic: amharic,
    );
    VoiceDiagnostics.traceStage(
      'parse',
      durationMs: DateTime.now().difference(t0).inMilliseconds,
    );
    // The grammar missed (or is unsure). One bounded cloud attempt covers the
    // long tail of natural phrasing; on any failure the grammar result stands
    // and the user gets the normal teaching fallback.
    var effective = result;
    if (result.isUnknown || result.confidence < commandSafetyPolicy.clarifyFloor) {
      final semantic = await _semantic.resolve(
        transcript: transcript,
        hypotheses: const [],
        ctx: ctx,
        language: result.language,
        amharic: amharic,
      );
      if (semantic != null) effective = semantic;
    }
    // Assistant memory: "turn it off" right after "turn on the bedroom light"
    // inherits the bedroom light. Only a target-less control parse inherits —
    // an ambiguous or unknown parse must not silently act on a stale device.
    if (effective.devices.isEmpty && !effective.isAmbiguous && !effective.isUnknown) {
      final implied = _memory.resolveImpliedTarget(_toIntent(effective));
      if (implied.devices.isNotEmpty) {
        effective = effective.withImpliedDevices(implied.devices);
        VoiceLog.log('memory: implied target '
            '${effective.devices.map((d) => d.label).join(' + ')}');
      }
    }
    return _actOnResult(
      effective,
      homeId: homeId,
      latinDeviceTokens: latinDeviceTokens,
    );
  }

  /// Run the safety policy on an interpretation and execute / ask / refuse.
  Future<UtteranceOutcome> _actOnResult(
    NluResult result, {
    required String homeId,
    required bool latinDeviceTokens,
  }) async {
    final decision = commandSafetyPolicy.decide(result);

    // Log EVERY target, not just the first: a multi-device command that only
    // acted on some of them is indistinguishable from a parse that only found
    // one, and the log is the only place that difference is visible.
    final targets = result.devices.map((d) => d.label).join(' + ');
    VoiceLog.log('action=${result.action} '
        'devices=[${targets.isEmpty ? '-' : targets}] '
        'group=${result.group} scene=${result.sceneId != null} '
        'confidence=${result.confidence.toStringAsFixed(2)} '
        'ambiguous=${result.isAmbiguous} '
        'decision=${decision.decision} reason="${decision.reason}"');

    switch (decision.decision) {
      case Decision.execute:
        _clearDialogue();
        final execT0 = DateTime.now();
        final cmd = await executor.executeIntent(
          _toIntent(result),
          homeId: homeId,
        );
        VoiceDiagnostics.traceStage(
          'execute',
          durationMs: DateTime.now().difference(execT0).inMilliseconds,
        );
        // Remember what this command was about, and offer the next sensible
        // thing to say — the two halves of acting like an assistant.
        _memory = _memory.rememberIntent(cmd.intent);
        _rememberAction(cmd);
        return _outcome(
          intent: cmd.intent,
          message: cmd.message,
          suggestions: followUpSuggestions(cmd.intent),
        );

      case Decision.clarify:
        final session = VoiceSession(
          transactionId: 'tx-${DateTime.now().microsecondsSinceEpoch}',
        );
        session.begin();
        if (result.isAmbiguous) {
          session.askClarification(
            ClarifyField.device,
            decision.question ?? 'Which one?',
          );
        } else if (result.isUnknown && result.devices.isNotEmpty) {
          // A bare device name: the question is "on or off?" — a VALUE
          // answer, not a yes/no confirmation, so "on" fills the action slot
          // instead of authorising a pending one.
          session.askClarification(
            ClarifyField.action,
            decision.question ?? 'On or off?',
          );
        } else {
          session.askConfirmation(
            decision.question ?? 'Did you mean that?',
          );
        }
        _session = session;
        _pendingTranscript = result.transcript;
        _pendingResult = result;
        return _outcome(
          intent: _toIntent(result),
          message: decision.question ?? 'Did you mean that?',
          awaitingAnswer: true,
          candidates: _candidateLabels(result),
        );

      case Decision.reject:
        _clearDialogue();
        final intent = _toIntent(result);
        final message = intent.isUnknown
            ? assistantFallback(transcript: result.transcript)
            : decision.reason;
        return _outcome(intent: intent, message: message);
    }
  }

  // ---- Undo ----------------------------------------------------------------

  /// Reverse the last invertible action ("undo that").
  ///
  /// Only on/off actions are reversible with the data we keep: a brightness
  /// change has no stored previous level, and a scene/automation is not a
  /// single compensating command. That is stated plainly rather than guessed.
  Future<UtteranceOutcome> _undo({required String homeId}) async {
    final last = _lastAction;
    final at = _lastActionAt;
    if (last == null ||
        at == null ||
        DateTime.now().difference(at) > AssistantMemory.ttl) {
      return _outcome(
        intent: const VoiceIntent.unknown(),
        message: 'There is nothing to undo.',
      );
    }
    final inverse = _inverseOf(last);
    _lastAction = null;
    _lastActionAt = null;
    if (inverse == null) {
      return _outcome(
        intent: const VoiceIntent.unknown(),
        message: 'I can only undo the last on or off action.',
      );
    }
    final cmd = await executor.executeIntent(inverse, homeId: homeId);
    return _outcome(
      intent: cmd.intent,
      message: 'Undone — ${cmd.message}',
      suggestions: followUpSuggestions(cmd.intent),
    );
  }

  VoiceIntent? _inverseOf(VoiceIntent intent) {
    final action = switch (intent.action) {
      VoiceAction.turnOn => VoiceAction.turnOff,
      VoiceAction.turnOff => VoiceAction.turnOn,
      VoiceAction.turnAllOn => VoiceAction.turnAllOff,
      VoiceAction.turnAllOff => VoiceAction.turnAllOn,
      VoiceAction.turnOnGroup => VoiceAction.turnOffGroup,
      VoiceAction.turnOffGroup => VoiceAction.turnOnGroup,
      _ => null,
    };
    if (action == null) return null;
    return VoiceIntent(
      action: action,
      devices: intent.devices,
      group: intent.group,
      sceneId: intent.sceneId,
      deviceGroup: intent.deviceGroup,
      automation: intent.automation,
      locked: intent.locked,
      fromCustom: intent.fromCustom,
      level: intent.level,
      confidence: intent.confidence,
    );
  }

  /// Keep the last successful, invertible action for "undo". A rejected or
  /// cancelled command never becomes undoable.
  void _rememberAction(CommandResult result) {
    if (result.status == CommandStatus.rejected ||
        result.status == CommandStatus.cancelled) {
      return;
    }
    if (_inverseOf(result.intent) == null) return;
    _lastAction = result.intent;
    _lastActionAt = DateTime.now();
  }
}
