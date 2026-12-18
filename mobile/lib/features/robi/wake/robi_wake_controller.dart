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
      : policy = policy ?? WakePolicy(),
        matcher = matcher ?? WakeWordMatcher();

  /// The app-session instance (PORT-SPEC §1.1: NOT per attempt, or the
  /// ladder never climbs).
  static final RobiWakeController instance = RobiWakeController();

  final WakePolicy policy;
  final WakeWordMatcher matcher;

  /// Push the policy's current sensitivity to the native detector. Called at
  /// startup and after every decision (PORT-SPEC §1.2).
  Future<void> applySensitivity() => robiWake.setSensitivity(policy.sensitivity);

  /// Whether a command brain outcome actually answered the user.
  ///
  /// A v4 status/conversational quick reply deliberately carries
  /// `intent: unknown` with a real spoken answer (see `_v4QuickResponse`).
  /// Capture #7 showed three correct status reports logged as `falseWake`
  /// because the caller used `intent.isUnknown` alone. The fallback line is
  /// the honest "nothing was understood" marker — everything else is handled.
  bool isHandledOutcome({required bool intentKnown, required String message}) {
    if (intentKnown) return true;
    final m = message.trim();
    return m.isNotEmpty && !m.startsWith('I did not understand that.');
  }

  /// Confirm a wake from the recogniser transcript (PORT-SPEC §1.4).
  ///
  /// The keyword detector fired acoustically BEFORE the recogniser opened, so
  /// in the headless path the transcript is normally the COMMAND ("turn on the
  /// light"), not the wake word. It is a confirmed wake when:
  ///   * the wake word is at the start, accent variants accepted
  ///     ("Robie, turn on the light" — `WakeWordMatcher` handles it), OR
  ///   * the utterance was handled as a command.
  /// Speech that is neither — "hey siri", "socket two" — is a false wake and
  /// lowers the ladder. `requireAtStart` stays true, so "turn on robi" never
  /// wakes.
  WakeOutcome classifyTranscript(
    String transcript, {
    required bool handledCommand,
  }) {
    if (matcher.match(transcript) != null) return WakeOutcome.detected;
    return handledCommand ? WakeOutcome.detected : WakeOutcome.falseWake;
  }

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

  /// One `wake_stats` row: the two acceptance numbers of PORT-SPEC §6.
  void _logStats() {
    final s = policy.stats;
    final row = <String, Object?>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'event': 'wake_stats',
      'attempts': s.attempts,
      'detected': s.detected,
      'misses': s.misses,
      'asr_errors': s.asrErrors,
      'false_wakes': s.falseWakes,
      'episodes': s.episodes,
      'first_attempt_wakes': s.firstAttemptWakes,
      'first_attempt_wake_rate':
          double.parse(s.firstAttemptWakeRate.toStringAsFixed(3)),
      'attempts_per_wake': s.attemptsPerWake.isFinite
          ? double.parse(s.attemptsPerWake.toStringAsFixed(3))
          : null,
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

  /// Called when the user leaves the voice screen: log the session stats, drop
  /// the history, KEEP the learned sensitivity (PORT-SPEC §1.1).
  void endSession() {
    if (policy.history.isNotEmpty) _logStats();
    policy.clearHistory();
  }
}
