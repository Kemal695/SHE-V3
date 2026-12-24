// =============================================================================
// SHE V3 — Siri-layer runtime (PORT-SPEC §7)
// =============================================================================
// [SiriSession] is pure Dart and owns NO timer, NO audio and NO recogniser.
// This file is the app-side half: one process-scope session, one shared
// [RobiAssistant] (the v5 brain, also used by HandleUtterance), six JSONL row
// types, the six sound cues and the single follow-up timer.
//
// Cues use PLATFORM sounds + haptics (PORT-SPEC §7 explicitly allows platform
// sounds instead of shipping asset files). `speechCancelled` is an ORDER: TTS
// is stopped before the interrupting utterance is handled.
// =============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart'
    show HapticFeedback, SystemSound, SystemSoundType;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/voice/robi_wake.dart';
import '../assistant/robi_assistant.dart';
import '../data/robi_tts.dart';
import '../data/voice_diagnostics.dart';
import 'siri_session.dart';
import 'sound_cues.dart';

/// The ONE assistant for the process. HandleUtterance composes the same
/// instance, so a clarification opened by the Siri layer is the one answered
/// through the normal command pipeline (PORT-SPEC §7 / §1).
final robiAssistantProvider = Provider<RobiAssistant>(
  (ref) => RobiAssistant(home: const []),
);

/// The ONE Siri session for the process. Not autoDispose: it must survive
/// route changes, the draggable dock and headless wake sessions.
final siriRuntimeProvider = Provider<SiriRuntime>(
  (ref) => SiriRuntime(ref.read(robiAssistantProvider)),
);

class SiriRuntime {
  SiriRuntime(this.assistant) : session = SiriSession(assistant: assistant);

  final RobiAssistant assistant;
  final SiriSession session;

  /// The active surface installs this while it owns the microphone. Called
  /// when the follow-up window opens, so the customer can talk again without
  /// saying the wake word. Cleared by that surface when it goes away.
  void Function()? onFollowUpListen;

  /// v11 (capture #20 dead-mic fix): called when a clarification question
  /// finishes speaking and emits [SiriCue.awaitAnswer]. The surface opens
  /// `CaptureOwner.answer` immediately — the arbiter settles any double
  /// start, so the cue is never muted (PORT-SPEC §§7, 10).
  void Function()? onAwaitAnswer;

  Timer? _followUpTimer;
  Timer? _speechTimer;

  /// Last owner pushed to the wake bridge — see [react].
  MicOwner? _micOwner;

  /// Forward every reaction here — exactly once per event. Logs the whole
  /// reaction, plays its cues in order, and arms/cancels the one follow-up
  /// timer. Always returns the reaction so callers can act on it.
  SiriReaction react(SiriReaction reaction) {
    VoiceLog.log(jsonEncode(reaction.toJson()));
    for (final cue in reaction.cues) {
      VoiceLog.log(jsonEncode(
        SiriCueEvent(cue: cue, phase: reaction.phase.name).toJson(),
      ));
      _playCue(cue);
      // v11: the answer round ANNOUNCES itself; the surface re-opens the
      // mic on this cue rather than trusting a mute + hidden timer.
      if (cue == SiriCue.awaitAnswer) onAwaitAnswer?.call();
    }

    // Capture #13: one mic owner at a time. The wake spotter must be paused
    // while the recogniser owns the mic (including `speaking`, so barge-in
    // works) and resumed only when the session is idle (PORT-SPEC §9).
    // Capture #16: only call the platform bridge on a CHANGE of owner — the
    // per-reaction pause/resume fired a notification update on every cue
    // (~1,870 posts in ten minutes).
    if (reaction.micOwner == MicOwner.recognizer) {
      if (_micOwner != MicOwner.recognizer) {
        _micOwner = MicOwner.recognizer;
        unawaited(robiWake.pause());
      }
    } else {
      if (_micOwner != MicOwner.wake) {
        _micOwner = MicOwner.wake;
        unawaited(robiWake.resume());
      }
    }

    _followUpTimer?.cancel();
    _followUpTimer = null;
    if (reaction.phase == SiriPhase.followUp) {
      final expiry = session.windowExpiresAt;
      if (expiry != null) {
        final remaining = expiry.difference(DateTime.now());
        _followUpTimer = Timer(
          remaining.isNegative ? Duration.zero : remaining,
          () {
            _followUpTimer = null;
            react(session.onFollowUpTimeout());
          },
        );
        // The mic is re-opened by the surface that owns it. Never cancel the
        // timer for a `speaking` reaction: barge-in needs the mic live.
        onFollowUpListen?.call();
      }
    }
    return reaction;
  }

  // ---- The six events ----------------------------------------------------

  /// Native keyword spotter fired, or the customer opened the mic.
  SiriReaction wake() => react(session.onWake());

  /// A recogniser transcript (hands-free, push-to-talk or one-shot).
  SiriReaction utterance(String transcript) =>
      react(session.onUtterance(transcript));

  /// The recogniser window ended with nothing heard.
  SiriReaction silence() => react(session.onSilence());

  /// TTS finished the line. Called by [speak] when used, or directly by a
  /// surface that speaks through another path.
  SiriReaction finishSpeech() => react(session.onSpeechFinished());

  /// The app backgrounded / the screen closed / the headless session ended.
  SiriReaction end() {
    _followUpTimer?.cancel();
    _followUpTimer = null;
    _speechTimer?.cancel();
    _speechTimer = null;
    return react(session.onEnd());
  }

  /// Speak [text] through the existing TTS and report completion to the
  /// session. An estimated timer opens the follow-up window promptly on this
  /// device, where the engine's completion callback is unreliable; the real
  /// completion is still handled as a no-op guard.
  ///
  /// [awaiting] marks the line as a clarification question when the surface
  /// handled the turn itself (the screen path goes through `handleSiri`, not
  /// a [SiriSession] turn). v11.1 (capture #21 16:28:34): the session is not
  /// in `speaking`, so `onSpeechFinished` carries no cue — the answer round
  /// is announced here instead, and the surface opens `CaptureOwner.answer`
  /// at once in SCREEN mode too.
  Future<void> speak(String text, {bool awaiting = false}) async {
    if (text.trim().isEmpty) {
      finishSpeech();
      return;
    }
    _speechTimer?.cancel();
    final estimate = Duration(
      milliseconds: (900 + text.length * 55).clamp(1200, 6000).toInt(),
    );
    var finished = false;
    void done() {
      if (finished) return;
      finished = true;
      final r = finishSpeech();
      if (awaiting && !r.cues.contains(SiriCue.awaitAnswer)) {
        react(const SiriReaction(
          phase: SiriPhase.followUp,
          cues: [SiriCue.awaitAnswer],
          layer: 'siri',
        ));
      }
    }

    _speechTimer = Timer(estimate, done);
    try {
      await RobiTts.instance.speak(text);
    } finally {
      _speechTimer?.cancel();
      _speechTimer = null;
      done();
    }
  }

  /// Platform-sound mapping for the six cues. No asset files are needed;
  /// the contract (order and JSONL rows) is unchanged (PORT-SPEC §7).
  void _playCue(SiriCue cue) {
    switch (cue) {
      case SiriCue.wakeChime:
        unawaited(SystemSound.play(SystemSoundType.alert));
        HapticFeedback.mediumImpact();
      case SiriCue.listenStart:
        unawaited(SystemSound.play(SystemSoundType.click));
        HapticFeedback.selectionClick();
      case SiriCue.awaitAnswer:
        // v11 (capture #20 dead-mic fix): the answer round announces
        // itself with a distinct rising cue so the surface opens
        // CaptureOwner.answer at once. The double-start race is the
        // arbiter's job, not the mute's (PORT-SPEC §§7, 10).
        unawaited(SystemSound.play(SystemSoundType.click));
        HapticFeedback.mediumImpact();
      case SiriCue.listenEnd:
        unawaited(SystemSound.play(SystemSoundType.click));
        HapticFeedback.lightImpact();
      case SiriCue.sessionEnd:
        unawaited(SystemSound.play(SystemSoundType.alert));
        HapticFeedback.lightImpact();
      case SiriCue.speechCancelled:
        // ORDER, not decoration: cut the current utterance before the new one.
        unawaited(RobiTts.instance.stop());
        HapticFeedback.lightImpact();
      case SiriCue.error:
        unawaited(SystemSound.play(SystemSoundType.alert));
        HapticFeedback.heavyImpact();
    }
  }
}
