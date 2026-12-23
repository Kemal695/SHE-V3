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

import '../assistant/robi_assistant.dart';
import '../siri/siri_runtime.dart';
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
import '../nlu_v4/model.dart' as v4model;
import '../nlu_v4/nlu.dart' as v4;
import '../../../core/offline/device_snapshot.dart' show readDeviceSnapshot;
import '../../device_detail/device_detail_screen.dart'
    show nodeDeviceParamsProvider;
import '../../device_detail/node_models.dart' show NodeDeviceParamsX;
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

  /// Robi Assistant v5/v6: ONE session for the process. The Siri layer
  /// ([siriRuntimeProvider]) composes the SAME instance, so a clarification
  /// opened by `onUtterance` is answered by the next turn here instead of a
  /// second, empty brain (PORT-SPEC §7).
  RobiAssistant get _assistant => ref.read(robiAssistantProvider);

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

  /// The Siri layer owns the dialogue now: an ender ("stop", "never mind")
  /// or a new topic closes any legacy confirmation still open here.
  void clearDialogue() => _clearDialogue();

  /// Refresh the SHARED assistant's home BEFORE the Siri layer parses an
  /// utterance. SiriSession owns no context provider; without this its
  /// commands resolve against an empty home and its status repeat check sees
  /// stale state. Bounded live reads keep the report truthful (PORT-SPEC §7).
  Future<void> syncAssistantHome(String homeId, {bool live = false}) async {
    final ctx = await executor.loadContext(homeId);
    final snapshot = _v4Home(ctx, homeId);
    final fresh = live ? await _liveV4Home(ctx, snapshot) : null;
    _assistant.syncHome(fresh ?? snapshot);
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
    AssistantTurn? siriTurn,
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

    // PORT-SPEC §7: the Siri layer calls the SHARED assistant once, before
    // this pipeline. Consume that turn instead of calling handle() a second
    // time — two calls would eat the clarification answer and the
    // idempotency check. The legacy confirmation dialogue is closed because
    // the assistant now owns the round.
    if (siriTurn != null) {
      _clearDialogue();
      return _decideAndAct(
        transcript,
        homeId: homeId,
        latinDeviceTokens: effectiveLatin,
        amharic: amharic,
        siriTurn: siriTurn,
      );
    }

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
    AssistantTurn? siriTurn,
  }) async {
    final ctx = await executor.loadContext(homeId);
    // v5 repeat suppression is a decision of the SHARED assistant ("Nothing
    // has changed since I last checked"), not a stale snapshot: never overwrite
    // it with a fresh status reading from quick response.
    if (siriTurn?.spoken == 'Nothing has changed since I last checked.') {
      return _outcome(
        intent: const VoiceIntent.unknown(),
        message: siriTurn!.spoken!,
      );
    }
    // Whole-home status and conversational replies are v4's clearest wins.
    // The old parser answers "all device status" about the last-mentioned
    // device even when it is not unknown, so those two layers must run BEFORE
    // it rather than only after an unknown result.
    final quick = await _v4QuickResponse(
        transcript, ctx, homeId, latinDeviceTokens);
    if (quick != null) return quick;

    // Robi Assistant v5: one session owns the clarification round and the
    // last devices. Refresh its home only from the context we already loaded;
    // between refreshes it applies executed commands locally so a report is
    // truthful (PORT-SPEC §1).
    if (latinDeviceTokens) {
      final turn = siriTurn ?? () {
        _assistant.syncHome(_v4Home(ctx, homeId));
        return _assistant.handle(transcript);
      }();
      VoiceLog.log('assistant: layer=${turn.layer} rewritten=${turn.rewritten} '
          'decision=${turn.command.decision}');
      // Capture #13: "update my home status" is a COMMAND to re-read the
      // live providers. The turn's own `spoken` is the pre-refresh line;
      // speak the FRESH report instead (PORT-SPEC §9).
      if (turn.command.action == v4model.VoiceAction.refreshHome) {
        VoiceLog.log('refresh: re-reading live device providers');
        final freshCtx = await executor.loadContext(homeId, force: true);
        final fresh = await _liveV4Home(
          freshCtx,
          _v4Home(freshCtx, homeId),
          refresh: true,
        );
        if (fresh != null) _assistant.syncHome(fresh);
        return _outcome(
          intent: const VoiceIntent(action: VoiceAction.queryState),
          message: _assistant.statusReport(),
        );
      }
      if (turn.command.decision == v4model.Decision.clarify ||
          (turn.command.decision == v4model.Decision.respond &&
              turn.spoken != null &&
              turn.spoken!.isNotEmpty)) {
        return _outcome(
          intent: VoiceIntent(
            // A speak-only answer is DONE, not a parse failure. Only a
            // clarification (awaitingAnswer=true) may use `unknown` here.
            action: turn.command.decision == v4model.Decision.clarify
                ? VoiceAction.unknown
                : VoiceAction.queryState,
            confidence: turn.command.confidence,
          ),
          message: turn.spoken ?? 'Did you mean that?',
          suggestions: turn.command.decision == v4model.Decision.clarify
              ? turn.command.devices
              : const [],
          awaitingAnswer:
              turn.command.decision == v4model.Decision.clarify,
          candidates: turn.command.devices,
        );
      }
      if (turn.execute) {
        final outcome = await _v4Rescue(
          transcript,
          ctx,
          homeId,
          latinDeviceTokens,
          parsed: turn.command,
        );
        if (outcome != null) {
          final spoken = turn.spoken;
          if (spoken == null || spoken.isEmpty) return outcome;
          // A state question already has a truthful answer from the executor.
          // Never replace it with the assistant's generic "Done." default.
          if (spoken == 'Done.' &&
              turn.command.action == v4model.VoiceAction.queryState) {
            return outcome;
          }
          return (
            intent: outcome.intent,
            message: spoken,
            suggestions: outcome.suggestions,
            awaitingAnswer: false,
            candidates: outcome.candidates,
          );
        }
        // A Siri-layer turn is already decided: never fall through to the
        // legacy parser and accidentally execute something else (e.g. a
        // brightness proposal is speak-only).
        if (siriTurn != null) {
          return _outcome(
            intent: const VoiceIntent.unknown(),
            message: turn.spoken ?? 'Done.',
          );
        }
      }
    }

    final t0 = DateTime.now();
    var result = commandNlu.interpret(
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
    // Wiring step 2 (PORT-SPEC §4): a legacy result with no device and no
    // group / scene / automation / custom-command scope is not a real result.
    // Capture #4 row 2: `is okay Siri on` parsed to a no-device queryState
    // that executed anyway. Treat it as unknown so v4 can answer instead —
    // unless the assistant memory can supply the target ("turn it off").
    if (!result.isUnknown && !_hasTargetScope(result)) {
      final implied = _memory.resolveImpliedTarget(_toIntent(result));
      if (implied.devices.isEmpty && implied.group == null) {
        VoiceLog.log('legacy: ${result.action} has no target scope '
            '— treated as unknown');
        result = NluResult(
          transcript: result.transcript,
          normalized: result.normalized,
          language: result.language,
          action: VoiceAction.unknown,
        );
      }
    }
    var effective = result;
    // Wiring step 3 (PORT-SPEC §4): the full v4 pipeline runs BEFORE the
    // semantic fallback — deterministic layers first, the LLM last. Every
    // non-reject v4 result is surfaced by _v4Rescue.
    if (effective.isUnknown) {
      final rescued = await _v4Rescue(transcript, ctx, homeId, latinDeviceTokens);
      if (rescued != null) return rescued;
    }
    // The grammar and v4 both missed. One bounded cloud attempt covers the
    // long tail of natural phrasing; on any failure the grammar result stands
    // and the user gets the normal teaching fallback.
    if (effective.isUnknown || effective.confidence < commandSafetyPolicy.clarifyFloor) {
      final semantic = await _semantic.resolve(
        transcript: transcript,
        hypotheses: const [],
        ctx: ctx,
        language: effective.language,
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

  /// True when a legacy parse actually names something to act on: devices, a
  /// class/group scope, a scene, an automation, a custom command, or ambiguous
  /// candidates. A result without any of these is not actionable (capture #4
  /// row 2: a no-device `queryState` executed anyway).
  bool _hasTargetScope(NluResult r) =>
      r.devices.isNotEmpty ||
      r.group != null ||
      r.deviceGroup != null ||
      r.sceneId != null ||
      r.automation != null ||
      r.fromCustom ||
      r.isAmbiguous ||
      r.action == VoiceAction.turnOnGroup ||
      r.action == VoiceAction.turnOffGroup ||
      r.action == VoiceAction.turnAllOn ||
      r.action == VoiceAction.turnAllOff;

  /// The v4 layers that answer without touching a device (wiring step 1,
  /// PORT-SPEC §4: `parseSpeakOnly` = status reports + conversational
  /// replies). These run BEFORE the old parser: "all device status" is not
  /// an unknown result there — it silently becomes a query about the
  /// last-mentioned device.
  Future<UtteranceOutcome?> _v4QuickResponse(
    String transcript,
    VoiceContext ctx,
    String homeId,
    bool latinDeviceTokens,
  ) async {
    if (!latinDeviceTokens) return null;
    final home = _v4Home(ctx, homeId);
    final first = v4.RobiNluV4(home).parseSpeakOnly(transcript);
    // A refresh is an EXECUTE decision, not a speak-only answer: the app must
    // re-read the live providers and speak the FRESH line (capture #13).
    if (first?.action == v4model.VoiceAction.refreshHome) return null;
    if (first?.spoken == null || first!.spoken!.isEmpty) return null;
    var reply = first;
    // A status report must describe the devices' CURRENT state. The Hive
    // snapshot is written only by the Devices tab (and its `isOn` comes from a
    // list payload that carries no params), so on a fresh install it is absent
    // and every device defaulted to off: capture #6 kept answering "None is
    // on" after Socket 2 was switched on. Read the same live provider the UI
    // watches, bounded, and fall back to the snapshot if it is slow/offline.
    if (reply.layer == 'status' || reply.layer == 'complaint') {
      final live = await _liveV4Home(ctx, home);
      if (live != null) {
        reply = v4.RobiNluV4(live).parseSpeakOnly(transcript) ?? reply;
      }
    }
    VoiceLog.log('v4: layer=${reply.layer} respond="${reply.spoken}"');
    return _outcome(
        intent: VoiceIntent(
          // A speak-only answer is DONE, not a parse failure. The dock keeps
          // its microphone quiet only for `unknown` intents.
          action: VoiceAction.queryState,
          confidence: reply.confidence,
        ),
        message: reply.spoken!,
        suggestions: reply.action == v4model.VoiceAction.help
          ? const ['What can you do?', 'Tell me all my device status']
          : const [],
    );
  }

  /// Live device states for the status report, read from the provider the UI
  /// watches (`nodeDeviceParamsProvider`, invalidated on writes and on WS
  /// param reports). Returns null when nothing could be read — the caller then
  /// keeps the snapshot-based home. Bounded so a slow network never stalls the
  /// spoken answer.
  Future<List<v4model.Device>?> _liveV4Home(
    VoiceContext ctx,
    List<v4model.Device> fallback, {
    bool refresh = false,
  }) async {
    if (ctx.devices.isEmpty) return null;

    bool? stateOf(Object? v) {
      if (v is bool) return v;
      if (v is num) return v != 0;
      if (v is String) {
        final s = v.toLowerCase();
        return s == 'true' || s == '1';
      }
      return null;
    }

    final reads = ctx.devices.map((d) async {
      try {
        final key = '${d.nodeId}|${d.deviceId}';
        // A voice-triggered refresh must not answer from Riverpod's cached
        // future — that is exactly the stale snapshot the customer called out.
        if (refresh) ref.invalidate(nodeDeviceParamsProvider(key));
        final params = await ref
            .read(nodeDeviceParamsProvider(key).future)
            .timeout(const Duration(milliseconds: 800));
        final p = params.firstByName('Power');
        if (p == null) return null;
        // Capture #17: `handleParamsLocal` writes BOTH last_value and
        // reported_value on every device report, while `writeParamsInternal`
        // writes ONLY last_value (desired state) on a command. So last_value
        // is always at least as fresh as reported_value: after a command the
        // board's next `params/local` can lag ~30 s, and preferring the older
        // reported_value made "update my home status" answer "All 24 devices
        // are off." seconds after Socket 5 and 6 were switched on. Read the
        // freshest value first, falling back to reported_value only if the
        // desired state was never recorded.
        return stateOf(p.lastValue) ?? stateOf(p.reportedValue);
      } catch (_) {
        return null;
      }
    }).toList(growable: false);

    List<bool?> states;
    try {
      states = await Future.wait(reads)
          .timeout(const Duration(milliseconds: 1200));
    } catch (_) {
      return null;
    }

    var any = false;
    final out = <v4model.Device>[];
    for (var i = 0; i < ctx.devices.length; i++) {
      final live = i < states.length ? states[i] : null;
      if (live != null) any = true;
      out.add(v4model.Device(
        fallback[i].name,
        isOn: live ?? fallback[i].isOn,
      ));
    }
    return any ? out : null;
  }

  List<v4model.Device> _v4Home(VoiceContext ctx, String homeId) {
    final rows = readDeviceSnapshot(homeId) ?? const <Map<String, dynamic>>[];
    final stateByKey = <String, bool>{
      for (final row in rows)
        '${row['nodeId']}|${row['deviceId']}': row['isOn'] == true,
    };
    return ctx.devices
        .map((d) => v4model.Device(
              d.label,
              isOn: stateByKey['${d.nodeId}|${d.deviceId}'] ?? false,
            ))
        .toList(growable: false);
  }

  /// NLU v4 rescue (wiring step 3, PORT-SPEC §4), called when the speak-only
  /// layers and the legacy parser both missed (or the legacy result had no
  /// target scope). The reference implementation (PORT-SPEC.md) is
  /// English-path only, so an Amharic/latin-transliteration session is left
  /// to the existing path.
  Future<UtteranceOutcome?> _v4Rescue(
    String transcript,
    VoiceContext ctx,
    String homeId,
    bool latinDeviceTokens, {
    v4model.ParsedCommand? parsed,
  }) async {
    if (!latinDeviceTokens) return null;

    final home = _v4Home(ctx, homeId);
    parsed ??= v4.RobiNluV4(home).parse(transcript);
    if (parsed.decision == v4model.Decision.reject) return null;
    VoiceLog.log('v4: layer=${parsed.layer} '
        'phonetic=${parsed.viaPhoneticRescue} action=${parsed.action}');

    // Status reports and conversational replies are speak-only. The v4 model
    // already builds the spoken answer from the real home list.
    final isReport = parsed.reportFilter != null || parsed.reportCount;
    if ((isReport || parsed.decision == v4model.Decision.respond) &&
        parsed.spoken != null &&
        parsed.spoken!.isNotEmpty) {
      return _outcome(
        intent: VoiceIntent(
          // A report/answer is DONE, not a parse failure — the dock speaks
          // every non-unknown outcome through the Siri runtime.
          action: VoiceAction.queryState,
          confidence: parsed.confidence,
        ),
        message: parsed.spoken!,
        suggestions: isReport
            ? const []
            : const ['What can you do?', 'Tell me all my device status'],
      );
    }

    final byLabel = <String, VoiceDevice>{
      for (final device in ctx.devices) device.label: device,
    };
    final targets = parsed.devices
        .map((name) => byLabel[name])
        .whereType<VoiceDevice>()
        .toList(growable: false);

    // A phonetic near-miss or a bare device name asks a question. Keep the
    // v4 wording ("Did you mean Socket 2?") while reusing the app's dialogue
    // state so the spoken answer fills the slot.
    if (parsed.decision == v4model.Decision.clarify &&
        parsed.spoken != null &&
        parsed.spoken!.isNotEmpty) {
      final nlu = NluResult(
        transcript: transcript,
        normalized: transcript.toLowerCase(),
        language: 'en',
        action: VoiceAction.unknown,
        devices: targets,
        confidence: parsed.confidence,
      );
      final outcome = await _actOnResult(
        nlu,
        homeId: homeId,
        latinDeviceTokens: latinDeviceTokens,
      );
      return (
        intent: outcome.intent,
        message: parsed.spoken!,
        suggestions: outcome.suggestions,
        awaitingAnswer: outcome.awaitingAnswer,
        candidates: outcome.candidates,
      );
    }

    VoiceAction? action;
    switch (parsed.action) {
      case v4model.VoiceAction.turnOn:
        action = VoiceAction.turnOn;
      case v4model.VoiceAction.turnOff:
        action = VoiceAction.turnOff;
      case v4model.VoiceAction.turnOnGroup:
        action = VoiceAction.turnOnGroup;
      case v4model.VoiceAction.turnOffGroup:
        action = VoiceAction.turnOffGroup;
      case v4model.VoiceAction.queryState:
        action = VoiceAction.queryState;
      // v4 has no brightness level in its model and no app-side help handler;
      // leave both to the existing parser rather than guessing.
      case v4model.VoiceAction.setBrightness:
      case v4model.VoiceAction.help:
      case v4model.VoiceAction.refreshHome:
      case v4model.VoiceAction.unknown:
        return null;
    }

    if (targets.isEmpty) return null;

    final nlu = NluResult(
      transcript: transcript,
      normalized: transcript.toLowerCase(),
      language: 'en',
      action: action,
      devices: targets,
      confidence: parsed.confidence,
    );
    final outcome = await _actOnResult(
      nlu,
      homeId: homeId,
      latinDeviceTokens: latinDeviceTokens,
    );
    // Keep the v4 question ("Did you mean Socket 2?" / "Socket 3 — on or
    // off?") while reusing the app's dialogue state and candidate chips.
    if (parsed.decision == v4model.Decision.clarify &&
        parsed.spoken != null &&
        parsed.spoken!.isNotEmpty) {
      return (
        intent: outcome.intent,
        message: parsed.spoken!,
        suggestions: outcome.suggestions,
        awaitingAnswer: outcome.awaitingAnswer,
        candidates: outcome.candidates,
      );
    }
    return outcome;
  }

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
