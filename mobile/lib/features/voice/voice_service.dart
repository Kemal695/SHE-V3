// =============================================================================
// SHE V3 — Voice control service (phone-side)
// =============================================================================
// Owns the *wiring* between the recognizer, the shared command brain and the
// SHE REST API the rest of the app uses. Nothing here is voice-specific on the
// backend: a spoken "turn off light 1" ends up as the identical PUT that a tap
// sends.
//
// Phase 3 (Plan §D.7–§D.9): the speech recognizer is no longer hard-coded.
// This service depends only on the [SpeechRecognitionProvider] abstraction; the
// concrete Android provider (speech_to_text) is injected, and an offline ASR can
// be swapped in later behind a feature flag. The provider preserves the exact
// pre-Phase-3 recognition behaviour (am-ET probing, listen timing, fallback).
//
// Why phone-side rather than the firmware Picovoice path (Phase 4C, R16-only):
//   - works on every SKU, including the R24 bench board (no mic on the board)
//   - no Picovoice access key, no trained wake-word model, no SDK to vendor
//   - reuses the existing device/scene endpoints, so nothing new to secure
// The tradeoff, stated plainly: it needs the phone and an internet-backed
// recognizer rather than being truly offline on the device.
// =============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'voice_intent.dart';
import '../robi/application/handle_utterance.dart';
import '../robi/application/command_executor.dart';
import '../robi/assistant/robi_assistant.dart' show AssistantTurn;
import '../robi/siri/siri_runtime.dart';
import '../robi/siri/sound_cues.dart' show SiriPhase;
import '../robi/asr/asr_session.dart';
import '../robi/asr/capture_arbiter.dart';
import '../robi/data/speech_recognition_provider.dart';
import '../robi/data/voice_diagnostics.dart';
import '../robi/data/native_speech_provider.dart';

/// Where the voice interaction currently is. Drives the UI honestly: the mic
/// only pulses while we are genuinely capturing audio.
// VoicePhase / VoiceState now live in the presentation layer
// (lib/features/robi/presentation/voice_state.dart) and are re-exported here
// for backward compatibility with screens that import them from this file.
export '../robi/presentation/voice_state.dart' show VoicePhase, VoiceState;
// VoiceAvailability moved to the recognition contract (Phase 3); re-exported so
// any screen that referenced it from here keeps working.
export '../robi/data/speech_recognition_provider.dart' show VoiceAvailability;

final voiceServiceProvider = Provider<VoiceService>((ref) => VoiceService(ref));

/// Whether the phone's recognizer can be used at all. Resolved once per screen
/// open so the UI can show a truthful message instead of a dead mic.
///
/// autoDispose: the answer depends on the app's language (Amharic requests
/// `am-ET` even when it is not listed), so switching language in Settings must
/// re-probe instead of reusing the previous result for the whole app lifetime.
final voiceAvailabilityProvider =
    FutureProvider.autoDispose<VoiceAvailability>((ref) async {
  final service = ref.read(voiceServiceProvider);
  return service.probe();
});

class VoiceService {
  final Ref ref;
  final CommandExecutor _commandExecutor;
  final HandleUtterance _brain;
  final SpeechRecognitionProvider _recognizer;

  /// Capture #13: one guard per recogniser object. Every platform call is
  /// gated and every refusal is logged as an `asr_guard` row, so a stray
  /// stop or a call on a destroyed recogniser cannot reach the platform.
  final AsrSessionGuard _asrGuard = AsrSessionGuard();

  /// Capture #16 ownership rule (PORT-SPEC §10): one capture owner at a
  /// time. A refused start is `attached`/`suppressed` and makes NO platform
  /// call and ends nothing — the loser's teardown must never kill the live
  /// capture. Every decision is logged as a `capture_arbiter` row.
  final CaptureArbiter _arbiter = CaptureArbiter();

  /// True when the app ended the last capture (stop / cancel) rather than
  /// the recogniser ending by itself. The wake ladder classifies that as
  /// `WakeOutcome.killed`, not a miss (capture #16's false miss cascade).
  bool _endedByApp = false;
  bool get lastCaptureEndedByApp => _endedByApp;

  CaptureArbiter get arbiter => _arbiter;

  VoiceService(
    this.ref, {
    SpeechRecognitionProvider? recognizer,
  })  : _commandExecutor = CommandExecutor(ref),
        _brain = HandleUtterance(ref, CommandExecutor(ref)),
        // Native first: it is the only path that can set EXTRA_BIASING_STRINGS
        // (see native_speech_provider.dart). It falls back to the plugin itself
        // if the platform channel is missing, so voice cannot go dead.
        _recognizer = recognizer ?? NativeSpeechProvider();

  // ---- Capability probe --------------------------------------------------

  /// Decide whether we can listen, and in which language.
  ///
  /// Delegates to the recognition provider (Phase 3). The provider still
  /// requests am-ET speculatively and reports
  /// [VoiceAvailability.amharicUnsupported] honestly — identical behaviour to
  /// before the extraction.
  Future<VoiceAvailability> probe() => _recognizer.probe();

  // ---- Listening ---------------------------------------------------------

  /// [pushToTalk] changes the *stop* conditions to suit a hold-to-record button.
  ///
  /// Default (false) — "listen until the sentence finishes": stop 3 s after the
  /// user goes quiet, and hard-stop at 12 s. Right for a tap-to-start button.
  ///
  /// [pushToTalk] (true) — the RELEASE is the stop. The silence window is pushed
  /// out to 30 s and the cap to 30 s, because a 3 s `pauseFor` cut the recording
  /// off *while the user was still holding the button*.
  ///
  /// [fromWake] — a wake-word opened this session, so the silence window is
  /// longer (measured: 3 s ended the session before the user started the command).
  /// Returns the arbiter's grant: [CaptureGrant.granted] means this call owns
  /// (or attempted) the capture; [CaptureGrant.attached] / `suppressed` mean
  /// another owner holds it — no platform call was made, no callback will
  /// fire, and the caller must NOT run its teardown or count a miss.
  Future<CaptureGrant> startListening({
    required void Function(
      String transcript,
      bool isFinal,
      List<String> hypotheses,
    ) onResult,
    required void Function() onDone,
    void Function(String message, int? code)? onError,
    bool pushToTalk = false,
    bool fromWake = false,
    CaptureOwner owner = CaptureOwner.screen,
  }) async {
    // Capture #16 (PORT-SPEC §10): ownership first. `attached`/`suppressed`
    // mean another owner holds the capture — make NO platform call, end
    // nothing, and do not call onDone (the caller must not run its teardown
    // or count a miss for a capture it never opened).
    final grant = _arbiter.request(owner);
    VoiceLog.log(jsonEncode(grant.toJson()));
    if (!grant.startPlatform) {
      VoiceLog.log('capture: ${owner.name} ${grant.grant.name} — '
          '${grant.reason}');
      return grant.grant;
    }
    _endedByApp = false;
    await _beginCapture(
      owner: owner,
      onResult: onResult,
      onDone: onDone,
      onError: onError,
      pushToTalk: pushToTalk,
      fromWake: fromWake,
    );
    return grant.grant;
  }

  /// Opens the platform recogniser for the capture the arbiter just granted.
  /// Kept separate from [startListening] so the settle-window retry does not
  /// ask the arbiter a second time (the retry would be refused as attached).
  Future<void> _beginCapture({
    required CaptureOwner owner,
    required void Function(
      String transcript,
      bool isFinal,
      List<String> hypotheses,
    ) onResult,
    required void Function() onDone,
    void Function(String message, int? code)? onError,
    required bool pushToTalk,
    required bool fromWake,
  }) async {
    final decision = _asrGuard.start();
    VoiceLog.log(jsonEncode(decision.toJson()));
    if (decision.call != AsrCall.start) {
      final wait = _asrGuard.settleRemaining;
      if (wait > Duration.zero) {
        // Deferred, not lost: the capture's 230 ms restart raced the
        // recognition service's teardown (PORT-SPEC §8).
        Timer(wait, () {
          if (_arbiter.owner != owner) return;
          unawaited(_beginCapture(
            owner: owner,
            onResult: onResult,
            onDone: onDone,
            onError: onError,
            pushToTalk: pushToTalk,
            fromWake: fromWake,
          ));
        });
      } else {
        // The guard refused outside the settle window: release ownership so
        // a later capture can open, and tell the caller its session ended.
        final end = _arbiter.end(owner);
        VoiceLog.log(jsonEncode(end.toJson()));
        onDone();
      }
      return;
    }
    await _recognizer.listen(
      onResult: (text, isFinal, hypotheses) {
        _asrGuard.onResult();
        onResult(text, isFinal, hypotheses);
      },
      onDone: () {
        // Capture #16 (12:19:36 -> 12:20:10): the recogniser ended the
        // session by itself after a final result, but the guard was never
        // told — the next `start()` was refused with "already listening" and
        // the answer round died 2 ms later. Release the guard state WITHOUT
        // a platform stop: there is no session left to stop.
        if (_asrGuard.state == AsrState.starting ||
            _asrGuard.state == AsrState.listening) {
          _asrGuard.stop();
          VoiceLog.log(jsonEncode({
            'event': 'asr_guard',
            'call': 'none',
            'reason': 'session ended by the recogniser — released for the '
                'next start (no platform stop: the session is already gone)',
          }));
        }
        // The recogniser ended by itself (or after an app stop): release the
        // ownership before the caller's onDone runs, so the next capture can
        // be granted.
        if (_arbiter.owner == owner) {
          final end = _arbiter.end(owner);
          VoiceLog.log(jsonEncode(end.toJson()));
        }
        onDone();
      },
      onError: (message, code) {
        if (code != null) {
          final error = _asrGuard.onError(code);
          VoiceLog.log(jsonEncode({
            'event': 'asr_guard_error',
            'code': error.code,
            'name': error.name,
            'restart_recommended': error.restartRecommended,
            'guidance': error.guidance,
          }));
        }
        onError?.call(message, code);
      },
      pushToTalk: pushToTalk,
      fromWake: fromWake,
    );
  }

  /// Ends the open capture. With [owner] the arbiter refuses a junior
  /// partner's end (the capture survives — capture #16's killer); without it
  /// the current owner's capture is ended (user stop, screen close).
  bool _endOwnership(CaptureOwner? owner) {
    final current = _arbiter.owner;
    if (current == null) return true;
    final decision = _arbiter.end(owner ?? current);
    VoiceLog.log(jsonEncode(decision.toJson()));
    if (decision.grant != CaptureGrant.granted) {
      VoiceLog.log('capture: end REFUSED for ${owner?.name ?? 'force'} — '
          '${decision.reason}');
      return false;
    }
    return true;
  }

  Future<void> stopListening({CaptureOwner? owner}) async {
    if (!_endOwnership(owner)) return;
    final decision = _asrGuard.stop();
    VoiceLog.log(jsonEncode(decision.toJson()));
    if (decision.call == AsrCall.stop) {
      _endedByApp = true;
      await _recognizer.stop();
    }
  }

  Future<void> cancel({CaptureOwner? owner}) async {
    if (!_endOwnership(owner)) return;
    final decision = _asrGuard.cancel();
    VoiceLog.log(jsonEncode(decision.toJson()));
    if (decision.call == AsrCall.cancel) {
      _endedByApp = true;
      await _recognizer.cancel();
    }
  }

  /// WakePolicy `restartAudioSession` (PR #118): drop and re-create the
  /// recogniser's audio session before the next listen. v7: destroy is
  /// logged, then the settle window is awaited BEFORE the reset — no more
  /// "not connected to the recognition service" from the same frame.
  Future<void> restartAudioSession() async {
    // A restart means the capture state is broken: release any ownership so
    // the next request can be granted (the destroyed recogniser cannot end
    // its own capture any more).
    final current = _arbiter.owner;
    if (current != null) {
      final end = _arbiter.end(current);
      VoiceLog.log(jsonEncode(end.toJson()));
    }
    final decision = _asrGuard.destroy();
    VoiceLog.log(jsonEncode(decision.toJson()));
    final wait = _asrGuard.settleRemaining;
    if (wait > Duration.zero) await Future<void>.delayed(wait);
    await _recognizer.restartSession();
  }

  bool get isListening => _recognizer.isListening;

  /// True when the current recognizer produces Ethiopic script.
  bool get transcriptIsAmharic => _recognizer.isAmharic;

  // ---- Execution ---------------------------------------------------------

  /// Parse [transcript] and perform the resulting action.
  ///
  /// Now delegates to [CommandExecutor] — the single place voice commands reach
  /// the existing SHE device services (Plan §3). Retained as a thin wrapper so
  /// any external caller keeps working.
  Future<({VoiceIntent intent, String message})> handle(
    String transcript, {
    required String homeId,
    required bool latinDeviceTokens,
  }) =>
      _commandExecutor
          .executeTranscript(
            transcript,
            homeId: homeId,
            latinDeviceTokens: latinDeviceTokens,
            amharic: _recognizer.isAmharic,
          )
          .then((r) => (intent: r.intent, message: r.message));

  // ---- Shared brain ------------------------------------------------------
  // Both entry points (the FAB and the voice screen) reach [HandleUtterance]
  // through [handleUtterance]; the native wake word will too. One brain, one
  // pending dialogue — the spec's "shared command brain".

  /// Interpret [transcript], decide whether it is safe to run, and either run it
  /// or ask a question. Delegates to [HandleUtterance] (the shared brain).
  Future<UtteranceOutcome> handleUtterance(
    String transcript, {
    required String homeId,
    required bool latinDeviceTokens,
  }) =>
      _brain.handleUtterance(
        transcript,
        homeId: homeId,
        latinDeviceTokens: latinDeviceTokens,
        amharic: _recognizer.isAmharic,
      );

  /// Pick the best recogniser hypothesis WITHOUT handling it, so the Siri
  /// layer sees one clean transcript instead of a mangled top guess.
  Future<String> chooseTranscript(
    List<String> hypotheses, {
    required String homeId,
    required bool latinDeviceTokens,
  }) async {
    if (hypotheses.length <= 1) {
      return hypotheses.isEmpty ? '' : hypotheses.first;
    }
    return _brain.bestHypothesis(
      hypotheses,
      homeId: homeId,
      latinDeviceTokens: latinDeviceTokens,
      amharic: _recognizer.isAmharic,
    );
  }

  /// PORT-SPEC §7: every recogniser transcript goes through the ONE
  /// [SiriRuntime] first. Persona / ender / follow-up / wake-only turns are
  /// answered entirely in that layer; assistant turns are handed to the
  /// shared brain WITH the already-decided [AssistantTurn], so the assistant
  /// is never called twice for the same utterance.
  Future<UtteranceOutcome> handleSiri(
    String transcript, {
    required String homeId,
    required bool latinDeviceTokens,
  }) async {
    final runtime = ref.read(siriRuntimeProvider);
    // Amharic has no v6 grammar: keep the existing pipeline untouched.
    if (!latinDeviceTokens) {
      return handleUtterance(
        transcript,
        homeId: homeId,
        latinDeviceTokens: latinDeviceTokens,
      );
    }

    // The Siri session composes the shared assistant; give it the real home
    // first, otherwise device names cannot resolve at all.
    await _brain.syncAssistantHome(homeId, live: true);
    final reaction = runtime.react(runtime.session.onUtterance(transcript));
    // Capture #16: the v5 assistant labels resolved commands with any of its
    // own layers — `phonetic` ("he's so cute 6 off" -> "Socket 6 off.") and
    // `semantic` execute commands just like `grammar`. Only the layers that
    // belong to the Siri session itself are answered here; everything else
    // with a command MUST reach the shared brain or it is spoken and never
    // executed (a silent no-op).
    const siriOnlyLayers = {
      'wake',
      'persona',
      'ender',
      'followup',
      'siri',
    };
    if (reaction.command == null || siriOnlyLayers.contains(reaction.layer)) {
      // "stop" / "never mind" ends the legacy confirmation dialogue too.
      if (reaction.phase == SiriPhase.idle) _brain.clearDialogue();
      return (
        intent: VoiceIntent(
          action: VoiceAction.queryState,
          confidence: reaction.command?.confidence ?? 1.0,
        ),
        message: reaction.spoken ?? '',
        suggestions: const <String>[],
        awaitingAnswer: false,
        candidates: const <String>[],
      );
    }

    return _brain.handleUtterance(
      transcript,
      homeId: homeId,
      latinDeviceTokens: true,
      amharic: false,
      siriTurn: AssistantTurn(
        command: reaction.command!,
        spoken: reaction.spoken,
        layer: reaction.layer,
      ),
    );
  }

  /// Like [handleUtterance], but first picks the best of the recognizer's
  /// alternative transcripts.
  ///
  /// Android returns several hypotheses per utterance and the top one is not
  /// always the best: "turn on second one socket sock" scores highest while
  /// "turn on socket one socket to sock" is the one that actually names devices.
  /// Parsing them all costs a few milliseconds and turns "Robi doesn't
  /// understand me" into a command that runs.
  Future<UtteranceOutcome> handleUtterances(
    List<String> hypotheses, {
    required String homeId,
    required bool latinDeviceTokens,
  }) async {
    if (hypotheses.length <= 1) {
      return handleUtterance(
        hypotheses.isEmpty ? '' : hypotheses.first,
        homeId: homeId,
        latinDeviceTokens: latinDeviceTokens,
      );
    }
    final best = await _brain.bestHypothesis(
      hypotheses,
      homeId: homeId,
      latinDeviceTokens: latinDeviceTokens,
      amharic: _recognizer.isAmharic,
    );
    return handleUtterance(
      best,
      homeId: homeId,
      latinDeviceTokens: latinDeviceTokens,
    );
  }
}
