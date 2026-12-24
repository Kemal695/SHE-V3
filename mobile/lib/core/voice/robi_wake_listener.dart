// =============================================================================
// SHE V3 — Opens the voice screen when "Hey Robi" is heard (Phase 4, Stage 3;
// Phase 5 route decision moved to native RobiWakeListener.kt)
// =============================================================================
// The detector runs in a native service. As of Phase 5 (Plan §D.11 / §F.1) the
// ROUTE DECISION — "is the app foreground? open the voice screen vs. run
// headless" — lives in native Kotlin (RobiWakeListener.routeWake). This widget
// is now the EXECUTOR + a visibility safety net: it opens the screen for
// `open_voice` and runs the command headless for `hey_robi`. Command
// *interpretation* stays in Dart regardless (see MainActivity.kt's header).
//
// It deliberately does nothing when the app is not in the foreground: Android
// forbids starting an activity from the background, and pretending otherwise is
// how wake-word features end up lying about what they can do.
//
// It pushes `/voice?auto=1`, so the screen starts capturing on its own instead of
// asking the user to hold a button after they already spoke.
// =============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show SystemSound, SystemSoundType;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../routing/app_router.dart';
import '../network/active_home.dart';
import '../entitlements/entitlement_service.dart';
import '../logging/app_logger.dart';
import '../../features/voice/voice_service.dart';
import '../../features/robi/application/command_executor.dart';
import '../../features/robi/recorder/voice_entry_policy.dart';
import 'robi_wake.dart';
import '../../features/robi/data/robi_tts.dart';
import '../../features/robi/data/voice_diagnostics.dart';
import '../../features/robi/wake/robi_wake_controller.dart';
import '../../features/robi/wake/wake_policy.dart';
import '../../features/robi/asr/asr_session.dart';
import '../../features/robi/asr/capture_arbiter.dart';
import '../../features/robi/siri/siri_runtime.dart';
import 'wake_phrase.dart';

class RobiWakeListener extends ConsumerStatefulWidget {
  const RobiWakeListener({super.key, required this.child});

  final Widget child;

  @override
  ConsumerState<RobiWakeListener> createState() => _RobiWakeListenerState();
}

class _RobiWakeListenerState extends ConsumerState<RobiWakeListener> {
  StreamSubscription<({String event, String? detail})>? _sub;

  /// Guards against a second wake starting a second headless session.
  bool _headlessBusy = false;

  /// Hard stop for a headless session that never reports.
  Timer? _headlessWatchdog;

  /// How many times a headless session has re-opened the mic because it heard
  /// only the wake-word tail. Reset on every fresh wake.
  int _headlessRetries = 0;

  static const int _maxHeadlessRetries = 1;

  /// When the last wake event arrived, to collapse the duplicate pair.
  ///
  /// Native emits BOTH `hey_robi` and `open_voice` for one utterance when the
  /// activity is paused but still visible — measured: "wake: native says
  /// background — running headless" and "wake: opening the voice screen" 5 ms
  /// apart. That starts a headless session AND a screen, i.e. two recognizers
  /// on one microphone; the session then never reports back and ends on the
  /// hard stop.
  DateTime? _lastWakeAt;

  /// The Siri follow-up window opened while a headless session was speaking.
  /// The next answer round starts after the current one releases `_headlessBusy`.
  bool _followUpPending = false;

  static const Duration _duplicateWakeWindow = Duration(seconds: 2);

  @override
  void initState() {
    super.initState();
    // Warm the TTS engine at app start so the first "Yes?" after a wake is not
    // delayed by TextToSpeech initialisation. Also selects the assistant voice
    // (male-preferred, PR #118) and logs the `voice` JSONL row.
    unawaited(_warmVoice());
    // Push the wake policy's initial sensitivity to the detector (PORT-SPEC
    // §1.2) — one WakePolicy for the app session, owned by RobiWakeController.
    unawaited(RobiWakeController.instance.applySensitivity());
    // The entitlement is checked when the switch is flipped, but a customer can
    // downgrade (or a giveaway can expire) while Robi is already running. The
    // native service outlives the Dart session, so re-check at startup and stop
    // the hands-free mic if the plan no longer allows it.
    unawaited(_enforceWakeEntitlement());
    _sub = robiWake.events().listen((e) {
      final now = DateTime.now();
      if (e.event == 'open_voice') {
        // Capture #18 (PORT-SPEC §16): the recorder/voice feature never
        // runs on a pre-auth route. The dock is gated by VoiceEntryPolicy;
        // gate the wake-triggered voice screen here too.
        final route = ref.read(appRouterProvider).routerDelegate
            .currentConfiguration.uri.path;
        if (VoiceEntryPolicy.recorderAllowed(route) ==
            VoiceEntryDecision.blocked) {
          VoiceLog.log(jsonEncode(VoiceEntryPolicy.blockedBecause(route)));
          return;
        }
        // Native saw us in the foreground: show the voice screen.
        final recent = _lastWakeAt != null &&
            now.difference(_lastWakeAt!) < _duplicateWakeWindow;
        if (_headlessBusy || recent) {
          VoiceLog.log('wake: open_voice ignored — a session is already running');
          return;
        }
        _lastWakeAt = now;
        // Wake event (PORT-SPEC §7): chime + listening phase before the UI.
        ref.read(siriRuntimeProvider).wake();
        _openVoice();
        return;
      }
      if (e.event == 'hey_robi') {
        // Native already decided we are NOT foreground (screen locked / another
        // app in front). Go straight to headless: it updates Robi's notification
        // — now visible on the lock screen — and the service plays the "heard
        // you" beep. Re-deriving visibility from the Flutter lifecycle here was
        // wrong for a locked-but-`inactive` activity: it pushed the voice screen
        // behind the lock screen, so the user got no sign at all.
        VoiceLog.log('wake: native says background — running headless');
        _lastWakeAt = now;
        _headlessRetries = 0;
        _followUpPending = false;
        ref.read(siriRuntimeProvider).wake();
        unawaited(_runHeadless());
        return;
      }
    });
  }

  /// Warm TTS, then show the male-voice install hint ONCE per install
  /// (PORT-SPEC §3.3) — not on every launch.
  Future<void> _warmVoice() async {
    await RobiTts.instance.warmUp();
    final showHint = await RobiTts.instance.consumeInstallHintOnce();
    if (!showHint || !mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 8),
          content: Text(RobiTts.installHint),
        ),
      );
    });
  }

  /// Stop Robi when the current plan does not include the wake word.
  Future<void> _enforceWakeEntitlement() async {
    final ents = await readEntitlementsOrNull(ref);
    if (ents == null) return; // offline: the plan is unknown, leave the switch alone
    if (!ents.allows('voice.wake_word')) {
      VoiceLog.log('wake: entitlement revoked — stopping the wake service');
      await robiWake.stop();
    }
  }

  /// Open the voice screen and start listening immediately.
  ///
  /// Reached for `open_voice` (native saw us in the foreground) and a tap on
  /// Robi's notification. `hey_robi` — native saw us in the background — goes
  /// straight to [_runHeadless] instead, because a locked activity cannot show a
  /// window and pushing this route left the user with no feedback at all.
  void _openVoice() {
    if (!mounted) return;

    // `inactive` is NOT a reason to refuse. It means the app is visible but not
    // focused — the notification shade pulled down, a dialog, a system overlay.
    // Requiring `resumed` blocked exactly that case, and the log showed wake
    // after wake dying here: "wake: app not resumed (AppLifecycleState.inactive)".
    // Only a genuinely backgrounded app (paused/hidden/detached) cannot start an
    // activity, and Android forbids that anyway.
    final state = WidgetsBinding.instance.lifecycleState;
    final visible = state == AppLifecycleState.resumed ||
        state == AppLifecycleState.inactive;

    if (!visible) {
      // Screen off, locked, or another app in front. Android will not let us
      // show a window, but it does not stop our code from running: the
      // foreground service keeps this process alive, so the whole command runs
      // headless — listen, parse, execute — with no UI at all. That is what
      // makes "turn on the light" work with the phone in your pocket.
      VoiceLog.log('wake: app is $state — running headless');
      _headlessRetries = 0;
      _followUpPending = false;
      ref.read(siriRuntimeProvider).wake();
      unawaited(_runHeadless());
      return;
    }

    // Ignore a second activation while the voice screen is already open —
    // pushing twice would stack two screens and two microphone clients.
    final router = ref.read(appRouterProvider);
    final location = router.routerDelegate.currentConfiguration.uri.path;
    if (location == '/voice') return;

    VoiceLog.log('wake: opening the voice screen');
    router.push('/voice?auto=1&compact=1');
  }

  /// Run the whole command with no UI.
  ///
  /// Used when the app is not visible — screen off, locked, or another app in
  /// front. There is no screen to draw on, but the process is alive (the
  /// foreground service keeps it that way), so the recognizer and the command
  /// engine work exactly as they do on screen.
  Future<void> _runHeadless({bool forAnswer = false}) async {
    if (_headlessBusy) return;
    _headlessBusy = true;
    // Set once a final transcript has been handled, so onDone knows whether to
    // report "didn't hear anything" or stay quiet.
    var handled = false;
    // Set when the session is over for ANY reason (result, onDone, watchdog).
    // The watchdog used to test `_headlessBusy`, which `finally` clears as soon
    // as startListening returns — so it never fired and a silent recognizer left
    // the session hanging forever.
    var finished = false;
    // Last recogniser error reported for this headless capture (e.g. `client (5)`),
    // so onDone can classify the failure as an asrError rather than a miss.
    String? asrError;
    // The error CODE, so a silent window (`no-match` / `speechTimeout`) is
    // classified as a hearing miss, not an audio fault (capture #22).
    int? asrErrorCode;
    // Capture #16 ownership (PORT-SPEC §10): the wake handler owns `wake`
    // captures, the answer round owns `answer`. A refused start (attached /
    // suppressed) means another owner holds the mic: make no platform call,
    // end nothing, and never run this session's teardown.
    final captureOwner = forAnswer ? CaptureOwner.answer : CaptureOwner.wake;
    var owned = false;
    // The recogniser's callbacks are what end a session — `startListening`
    // returns as soon as the platform start call is made. Keeping `_headlessBusy`
    // until this completes is what stops a second headless round starting
    // mid-session (capture #16's 12:21:23 double start).
    final sessionDone = Completer<void>();
    void completeSession() {
      if (!sessionDone.isCompleted) sessionDone.complete();
    }

    var timedOut = false;
    var relistenAfterSession = false;

    final service = ref.read(voiceServiceProvider);
    final siri = ref.read(siriRuntimeProvider);
    if (!forAnswer) {
      // One follow-up window after each spoken answer, without a second wake
      // word (PORT-SPEC §7). The mic reopens only after this session releases
      // `_headlessBusy`, so two recognisers never race for the microphone.
      siri.onFollowUpListen = () {
        if (mounted) _followUpPending = true;
      };
    }
    try {
      // Resolve the home CONCURRENTLY, never before the microphone opens.
      // Awaiting it here delayed the recognizer by a full API round-trip, and by
      // then the user had already said the command: the system log showed
      // "#onRecognitionFinished no speech - erroring" six times in a row on the
      // LE6, because the recognizer opened ~1 s after the wake word.
      const placeholderHome = '00000000-0000-0000-0000-000000000001';
      final homeFuture = resolveActiveHomeId(ref);
      VoiceLog.log('headless: listening');
      // Apply the wake policy's current sensitivity before the detector is
      // resumed after this session (PORT-SPEC §1.2).
      await RobiWakeController.instance.applySensitivity();
      // Take the microphone from the detector BEFORE opening the recognizer.
      // Awaiting matters: onWake releases AudioRecord asynchronously, and
      // starting first means the recognizer can lose the mic and then never
      // report anything — which is exactly what left the notification stuck on
      // "Listening… say your command".
      await robiWake.pause();
      // Warm the context cache WHILE the user speaks, so the command executes
      // immediately when the transcript arrives.
      unawaited(homeFuture.then((id) => ref
          .read(commandExecutorProvider)
          .loadContext(id ?? placeholderHome)));
      // The notification now announces the session — the only feedback there is
      // when no window can be shown.
      unawaited(robiWake.notify(
          forAnswer ? 'Listening for your answer…' : 'Listening… say your command'));

      // Watchdog for a session that never reports. The visible card has one;
      // without it here, a recognizer that loses the mic silently leaves the
      // notification stuck on "Listening… say your command" forever.
      _headlessWatchdog?.cancel();
      _headlessWatchdog = Timer(const Duration(seconds: 18), () async {
        if (finished) return;
        finished = true;
        timedOut = true;
        handled = true;
        VoiceLog.log('headless: watchdog fired — no result');
        await service.cancel(owner: captureOwner);
        // Capture #23 (19:49:53 → 19:50:11, four times): a background wake
        // where the customer said nothing after "Hey Robi" produces NO
        // recogniser callback at all — the 18 s watchdog is the only end.
        // Recording it as asrError made the second silent wake speak "I
        // heard you, but the audio dropped." A watchdog with no error is a
        // silent window: a MISS (sensitivity ladder, no "audio dropped"
        // line). A watchdog that follows a real error code keeps the fault
        // classification.
        String? prompt;
        if (!forAnswer) {
          final silent = asrError == null || isSilentAsrError(asrErrorCode);
          final decision = await RobiWakeController.instance
              .record(silent ? WakeOutcome.miss : WakeOutcome.asrError);
          if (decision.restartAudioSession) {
            VoiceLog.log('wake: restarting audio session');
            await service.restartAudioSession();
          }
          prompt = decision.spokenPrompt;
        }
        final msg = prompt ??
            (forAnswer ? "I didn't catch your answer" : "I didn't hear anything");
        await robiWake.notify(msg);
        if (prompt != null) {
          await RobiWakeController.instance.speakPromptText(prompt);
        } else {
          await RobiTts.instance.speak(msg);
        }
        await robiWake.resume();
        completeSession();
      });

      // Speak the cue and let it FINISH before the microphone opens.
      //
      // The cue was previously spoken concurrently with listening, so the
      // recognizer transcribed our own "Yes?" and the tail of "Hey Robi" as part
      // of the command. Measured on the LE6 for "turn on socket 1 socket 2 and
      // light 1":
      //   heard="turn on socket one it's okay to in the light one"
      // i.e. "socket two and" came back as "it's okay to in", and Socket 2 was
      // never in the transcript at all. A fixed delay is used instead of waiting
      // for the engine's completion callback, which never fires on this device.
      // Only on the first attempt: retries used to say "Yes?" again, so the user
      // heard "yes, yes, yes" and never got a turn to speak.
      if (_headlessRetries == 0 && !forAnswer) {
        unawaited(RobiTts.instance.speak('Yes?'));
        unawaited(SystemSound.play(SystemSoundType.click));
        await Future<void>.delayed(const Duration(milliseconds: 900));
      }

      final grant = await service.startListening(
        pushToTalk: false,
        fromWake: true,
        owner: captureOwner,
        onResult: (text, isFinal, hypotheses) async {
          if (text.trim().isEmpty) return;

          // The wake tail is not a command. The keyword detector fires on the
          // phrase's last syllable, so the recognizer's first final is normally
          // "he's" / "it's okay" / "is it okay". Executing that answered
          // "I didn't understand it" and threw the session away — measured on the
          // LE6 for wake after wake. Ignore it and let the user finish speaking.
          if (isWakeEcho(text)) {
            VoiceLog.log('headless: wake echo "$text" — still listening');
            return;
          }

          if (!isFinal) return;
          handled = true;
          finished = true;
          VoiceLog.log('headless: heard "$text"');
          try {
            final homeId = await homeFuture ?? placeholderHome;
            final heard = hypotheses.length > 1
                ? await service.chooseTranscript(
                    hypotheses,
                    homeId: homeId,
                    latinDeviceTokens: true,
                  )
                : text;
            final result = await service.handleSiri(
              heard,
              homeId: homeId,
              latinDeviceTokens: true,
            );
            // Confirm the wake from the transcript with the accent-tolerant
            // matcher (PORT-SPEC §1.4): `Robie, turn on the light` and plain
            // commands after the detector fired are detected; speech that is
            // neither the wake word nor a handled command is a false wake.
            // Follow-up answer rounds are not wake attempts.
            if (!forAnswer) {
              final outcome = RobiWakeController.instance.classify(
                detectorFired: true,
                spokenAnswer: result.message,
              );
              await RobiWakeController.instance.record(outcome,
                  transcript: text);
            }
            VoiceLog.log('headless: ${result.message}');
            // A question keeps the conversation open: speak it, then re-open the
            // microphone for the answer — hands-free, no second wake word. The
            // answer round is bounded at one so a noisy room cannot loop.
            if (result.awaitingAnswer) {
              await robiWake.notify(result.message);
              await RobiTts.instance.speak(result.message);
              if (!forAnswer) {
                final delayMs =
                    (1100 + result.message.length * 45).clamp(1400, 4200);
                await Future<void>.delayed(Duration(milliseconds: delayMs));
                _headlessRetries = 1;
                VoiceLog.log('headless: listening for the answer');
                // Opened by the finally once this session releases the mic —
                // the answer round is an `answer` owner (PORT-SPEC §10).
                _followUpPending = true;
                return;
              }
              await Future<void>.delayed(const Duration(seconds: 2));
              await robiWake.resume();
              return;
            }
            // Show what happened — the user cannot see the card. Speak the outcome
            // (success, "didn't understand", or a follow-up question), then let the
            // notification sit briefly before resume() replaces it with the armed
            // text.
            await robiWake.notify(result.message);
            // Speak through the Siri runtime so `onSpeechFinished` opens the
            // follow-up window (and its one timer) after the answer is heard.
            await siri.speak(result.message);
            await Future<void>.delayed(const Duration(seconds: 2));
            await robiWake.resume();
          } finally {
            completeSession();
          }
        },
        onError: (message, code) {
          asrError = '$message (${code ?? '?'})';
          asrErrorCode = code;
          VoiceLog.log('asr_error: $asrError');
          VoiceDiagnostics.traceError('asr_error', asrError!);
        },
        onDone: () async {
          VoiceLog.log('headless: capture ended (handled=$handled)');
          // A handled result is still speaking/resuming in its own callback;
          // that callback completes the session when it is done.
          if (finished) return;
          finished = true;
          _headlessWatchdog?.cancel();
          try {
            if (handled) return;
            // Siri silence ladder (PORT-SPEC §7): one prompt, then a quiet end.
            siri.silence();
            // Nothing usable arrived. Classify the outcome for the wake policy:
            // a capture the APP ended is an ownership fault (killed — no
            // sensitivity move), a recogniser error is a session fault
            // (asrError — restart at once), a silent window is a miss.
            // Follow-up answer rounds are not wake attempts.
            String? prompt;
            if (!forAnswer) {
              // Capture #22 (19:02:00): `no-match (7)` is a silent window,
              // NOT an audio fault — classifying it as asrError counted it
              // as the second recogniser error and spoke "I heard you, but
              // the audio dropped." to a customer who had not spoken yet.
              final silent = isSilentAsrError(asrErrorCode);
              final outcome = service.lastCaptureEndedByApp
                  ? WakeOutcome.killed
                  : asrError != null && !silent
                      ? WakeOutcome.asrError
                      : WakeOutcome.miss;
              final decision =
                  await RobiWakeController.instance.record(outcome);
              if (decision.restartAudioSession) {
                VoiceLog.log('wake: restarting audio session');
                await service.restartAudioSession();
              }
              prompt = decision.spokenPrompt;
            }
            // A policy prompt ("I'm here. Say Robi again." / "I heard you, but
            // the audio dropped…") means the user should re-engage — speak it in
            // the assistant voice and hand the mic back to the detector.
            if (prompt != null) {
              await robiWake.notify(prompt);
              await RobiWakeController.instance.speakPromptText(prompt);
              await robiWake.resume();
              return;
            }
            // Nothing usable arrived — most often the recognizer ended the session
            // on the wake-word tail. Re-open the mic before giving up, so the user
            // does not have to repeat "Hey Robi". The re-listen starts in the
            // finally, once this session has released `_headlessBusy`.
            if (!forAnswer && _headlessRetries < _maxHeadlessRetries) {
              _headlessRetries++;
              VoiceLog.log('headless: re-listening '
                  '($_headlessRetries/$_maxHeadlessRetries)');
              await Future<void>.delayed(const Duration(milliseconds: 200));
              relistenAfterSession = true;
              return;
            }
            // Covers "the user said nothing": nothing else will resume the
            // detector, and without this the notification stayed on "listening
            // for your command" forever.
            final msg = forAnswer
                ? "I didn't catch your answer"
                : "I didn't hear anything";
            await robiWake.notify(msg);
            await RobiTts.instance.speak(msg);
            await robiWake.resume();
          } finally {
            completeSession();
          }
        },
      );
      if (grant != CaptureGrant.granted) {
        // PORT-SPEC §10: attached / suppressed — another owner holds the mic.
        // No platform call was made and nothing was ended; do not run this
        // session's teardown or end the Siri session that belongs to it.
        VoiceLog.log('headless: capture ${grant.name} — another owner holds '
            'it; leaving it alone');
        finished = true;
        _headlessWatchdog?.cancel();
        completeSession();
        return;
      }
      owned = true;
      // Stay busy until the recogniser callbacks actually end the session.
      await sessionDone.future;
    } catch (e) {
      VoiceLog.log('headless: failed — $e');
      // runtimeType only: the exception may quote speech input, which must
      // never reach the app log (MOB-03).
      appLogger.w('robi headless voice session failed (${e.runtimeType})');
      _headlessWatchdog?.cancel();
      completeSession();
      siri.end();
    } finally {
      _headlessBusy = false;
      // Not our capture: never touch the Siri session or the follow-up window
      // of the owner that holds it.
      if (!owned) return;
      if (_followUpPending && !forAnswer) {
        // The Siri follow-up window (or a clarification question) opened:
        // listen once more without a wake word, now that the microphone is
        // free (PORT-SPEC §7). Bounded at one answer round per wake.
        _followUpPending = false;
        if (mounted) unawaited(_runHeadless(forAnswer: true));
      } else if (relistenAfterSession) {
        _followUpPending = false;
        if (mounted) unawaited(_runHeadless());
      } else if (forAnswer || timedOut) {
        _followUpPending = false;
        siri.end();
      }
    }
  }

  @override
  void dispose() {
    _headlessWatchdog?.cancel();
    _sub?.cancel();
    ref.read(siriRuntimeProvider).end();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
