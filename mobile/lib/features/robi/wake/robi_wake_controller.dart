// =============================================================================
// SHE V3 — Robi wake controller (wiring for WakePolicy + WakeWordMatcher)
// =============================================================================
// PORT-SPEC §1: one WakePolicy and one WakeWordMatcher per app session, owned
// here and shared by both wake entry points — the headless controller in
// `core/voice/robi_wake_listener.dart` and the foreground `VoiceScreen` — so a
// foreground wake and a background wake climb the same sensitivity ladder and
// feed the same stats.
//
// The pure policy/matcher live in `wake_policy.dart` and `wake_word.dart`
// (ported from the reference package, unchanged). This file is only the app
// plumbing: pushing sensitivity to the native detector, logging the `wake`
// JSONL rows, and speaking the policy prompts in the assistant voice.
// =============================================================================

import 'dart:convert';

import '../../../core/voice/robi_wake.dart';
import '../data/robi_tts.dart';
import '../data/voice_diagnostics.dart';
import 'wake_policy.dart';
import 'wake_word.dart';

class RobiWakeController {
  RobiWakeController({WakePolicy? policy, WakeWordMatcher? matcher})
      : policy = policy ?? WakePolicy(statsLog: statsLog),
        matcher = matcher ?? WakeWordMatcher();

  /// The app-session instance (PORT-SPEC §1.1: NOT per attempt, or the
  /// ladder never climbs).
  static final RobiWakeController instance = RobiWakeController();

  /// Process-scope aggregate: a voice screen can come and go without wiping
  /// the capture's numbers (capture #7 lost 7 of 19 attempts on dispose).
  static final WakeStatsLog statsLog = WakeStatsLog();

  static const WakeClassifier _classifier =
      WakeClassifier(fallbackLine: WakePolicy.asrErrorPrompt);

  final WakePolicy policy;
  final WakeWordMatcher matcher;

  /// Push the policy's current sensitivity to the native detector. Called at
  /// startup and after every decision (PORT-SPEC §1.2).
  Future<void> applySensitivity() => robiWake.setSensitivity(policy.sensitivity);

  /// v5 wake rule: a false wake is the fallback line and ONLY the fallback
  /// line. A status report after a detection is a detection (capture #7's
  /// three "false wakes" were correct reports).
  WakeOutcome classify({
    required bool detectorFired,
    String? spokenAnswer,
    bool recognizerError = false,
  }) =>
      _classifier.classify(
        detectorFired: detectorFired,
        spokenAnswer: spokenAnswer,
        recognizerError: recognizerError,
      );

  /// Legacy wrapper kept for the app's wiring tests: an unhandled transcript
  /// is represented by the fallback line, so the classifier rejects it.
  WakeOutcome classifyTranscript(
    String transcript, {
    required bool handledCommand,
  }) =>
      classify(
        detectorFired: true,
        spokenAnswer:
            handledCommand ? null : WakePolicy.asrErrorPrompt,
      );

  /// Feed a native "listening window closed with no firing" event into the
  /// ladder. The shipped sherpa-onnx service does not emit it yet; when it
  /// does, this is the single entry point (PORT-SPEC §3).
  Future<WakeDecision> noteNativeMiss() => record(WakeOutcome.miss);

  /// Record one attempt outcome, log the `wake` JSONL row, push the new
  /// sensitivity to the detector, and return the decision the caller applies
  /// (restart audio session / speak prompt before the next start).
  ///
  /// [transcript] is only used to log the matched alias — never the raw
  /// utterance (privacy rule in docs/robi-trial/log-schema.json).
  Future<WakeDecision> record(WakeOutcome outcome, {String? transcript}) async {
    final at = DateTime.now();
    final decision = policy.onAttempt(outcome, at: at);
    final attempt = policy.history.isEmpty ? null : policy.history.last;
    final match = transcript == null ? null : matcher.match(transcript);

    final row = <String, Object?>{
      'ts': at.toUtc().toIso8601String(),
      'event': 'wake',
      'outcome': outcome.name,
      'sensitivity': double.parse(decision.sensitivity.toStringAsFixed(2)),
      'episode_attempt': attempt?.episodeAttempt ?? 1,
      'restart': decision.restartAudioSession,
      'prompt': decision.spokenPrompt != null,
      'reason': decision.reason,
      if (match != null) 'wake_alias': match.alias,
      if (match != null) 'wake_confidence': match.confidence,
    };
    // One JSON object per line on the RobiVoice tag — the capture report reads
    // these rows directly (PORT-SPEC §1.5).
    VoiceLog.log(jsonEncode(row));
    VoiceLog.log('wake: ${outcome.name} -> sensitivity='
        '${decision.sensitivity.toStringAsFixed(2)} '
        'restart=${decision.restartAudioSession} '
        'prompt=${decision.spokenPrompt != null} (${decision.reason})');

    await applySensitivity();
    if (outcome == WakeOutcome.detected) _logStats();
    return decision;
  }

  /// One `wake_stats` row from the process-scope log — the two acceptance
  /// numbers of PORT-SPEC §6, covering the WHOLE session.
  void _logStats() {
    final row = <String, Object?>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'event': 'wake_stats',
      ...statsLog.toJson(),
    };
    VoiceLog.log(jsonEncode(row));
  }

  /// Speak the policy's prompt in the assistant voice and wait long enough for
  /// it to finish before the microphone reopens (the TTS completion callback
  /// never fires on the target device — see robi_tts.dart).
  Future<void> speakPrompt(WakeDecision decision) async {
    final prompt = decision.spokenPrompt;
    if (prompt == null) return;
    await speakPromptText(prompt);
  }

  /// Same as [speakPrompt] for callers that already hold the prompt string.
  Future<void> speakPromptText(String prompt) async {
    VoiceLog.log('wake: prompt "$prompt"');
    await RobiTts.instance.speak(prompt);
    await Future<void>.delayed(const Duration(milliseconds: 900));
  }

  /// Called when the user leaves the voice screen: log the whole-session
  /// aggregate, drop only the policy's short history, KEEP the process-scope
  /// [statsLog] and the learned sensitivity.
  void endSession() {
    if (statsLog.length > 0) _logStats();
    policy.clearHistory();
  }
}
