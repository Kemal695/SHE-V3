/// The recogniser lifecycle guard, tested against the exact sequences
/// capture #13 recorded. Every test here is a line from the capture or
/// the fix for one — this file is the reason `client (5)`,
/// `not connected to the recognition service` and `stopListening
/// called with no preceding startListening` cannot come back silently.
library;

import 'package:she_mobile/features/robi/asr/asr_session.dart';
import 'package:she_mobile/features/robi/wake/wake_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the happy path', () {
    test('start -> listening -> stop, the way a session should go', () {
      final g = AsrSessionGuard();
      final start = g.start();
      expect(start.call, AsrCall.start);
      expect(g.state, AsrState.starting);

      g.onListening(); // onReadyForSpeech
      expect(g.state, AsrState.listening);
      g.onResult(); // partial results keep it listening

      final stop = g.stop();
      expect(stop.call, AsrCall.stop);
      expect(g.state, AsrState.ended);
      expect(g.starts, 1);
      expect(g.ignoredCalls, 0);
    });

    test('a late result after the end is dropped, not revived', () {
      final g = AsrSessionGuard();
      g.start();
      g.onListening();
      g.stop();
      g.onResult(); // a stale callback racing the stop
      expect(g.state, AsrState.ended);
    });
  });

  group('capture #13 error 1 — the destroy-then-call race '
      '(16:04:15.471-.476)', () {
    // The capture:
    //   15:04:15.471  RobiSpeech: recognizer destroyed
    //   15:04:15.471  RobiVoice:  asr error: client (5) — listening again (1/1)
    //   15:04:15.476  E/SpeechRecognizer: not connected to the recognition service
    test('after destroy(), every call is refused — "not connected" has no '
        'path', () {
      final g = AsrSessionGuard();
      g.start();
      g.onListening();
      g.onError(5); // the client (5) that started the restart

      final destroy = g.destroy();
      expect(destroy.call, AsrCall.destroy);

      // The same-breath calls that produced the capture's error:
      expect(g.stop().call, AsrCall.none);
      expect(g.cancel().call, AsrCall.none);
      expect(g.destroy().call, AsrCall.none);
      expect(g.stop().reason, contains('not connected'));
      expect(g.ignoredCalls, 4, reason: 'three refused calls plus the '
          'reason check — all logged, none reaching the platform');
    });

    test('a restart inside the settle window is deferred with the reason',
        () {
      final g = AsrSessionGuard();
      g.start();
      g.onError(5);
      g.destroy();

      final early = g.start(); // the 230 ms restart from the capture
      expect(early.call, AsrCall.none);
      expect(early.reason, contains('settling'));
      expect(g.canRestart, isFalse);
      expect(g.state, AsrState.detached);
    });

    test('after the settle window, the restart is allowed', () {
      var now = DateTime(2026, 12, 19, 16, 4, 15, 500);
      final g = AsrSessionGuard(now: () => now);
      g.start();
      g.onError(5);
      g.destroy();

      now = now.add(const Duration(milliseconds: 250));
      expect(g.start().call, AsrCall.none); // still settling

      now = now.add(const Duration(milliseconds: 200)); // 450 ms total
      final late = g.start();
      expect(late.call, AsrCall.start);
      expect(g.state, AsrState.starting);
      expect(g.starts, 2);
    });
  });

  group('capture #13 error 2 — the stray stop '
      '(16:03:53.260)', () {
    // The capture:
    //   16:03:52.472  RobiSpeech: error no-match        (session over)
    //   16:03:53.260  W/RecognitionService: stopListening called with
    //                 no preceding startListening - ignoring
    //   16:03:53.260  E/RobiSpeech: error client
    test('a stop after an error is a logged no-op, not a platform call',
        () {
      final g = AsrSessionGuard();
      g.start();
      g.onListening();
      g.onError(7); // no-match: the session is over

      final stop = g.stop(); // the stray stopListening
      expect(stop.call, AsrCall.none);
      expect(stop.reason, contains('already ended'));
      expect(g.state, AsrState.ended);
    });

    test('a stop after a natural final result is also refused', () {
      final g = AsrSessionGuard();
      g.start();
      g.onListening();
      g.stop(); // user done
      final stray = g.stop(); // double-stop
      expect(stray.call, AsrCall.none);
    });
  });

  group('error classification — the capture\'s three codes', () {
    test('client (5) wants a restart', () {
      final g = AsrSessionGuard();
      g.start();
      final e = g.onError(5);
      expect(e.name, 'client');
      expect(e.restartRecommended, isTrue);
      expect(g.state, AsrState.ended);
    });

    test('no-match (7) is a normal empty capture — no restart, no prompt',
        () {
      final g = AsrSessionGuard();
      g.start();
      final e = g.onError(7);
      expect(e.name, 'noMatch');
      expect(e.restartRecommended, isFalse);
    });

    test('code-13 (languageSwitching) wants a restart after settle', () {
      final g = AsrSessionGuard();
      g.start();
      final e = g.onError(13);
      expect(e.name, 'languageSwitching');
      expect(e.restartRecommended, isTrue);
    });

    test('an unknown code is never a restart — no loops on the '
        'unclassified', () {
      expect(AsrError.fromCode(99).name, 'unknown');
      expect(AsrError.fromCode(99).restartRecommended, isFalse);
    });
  });

  group('the restart contract with WakePolicy', () {
    test('the recommended sequence: error -> destroy -> settle -> start',
        () {
      var now = DateTime(2026, 12, 19, 15, 58, 31);
      final g = AsrSessionGuard(now: () => now);

      g.start();
      g.onListening();
      g.onError(5); // asr error -> policy.onAttempt(asrError)
      // policy says restartAudioSession:
      expect(g.destroy().call, AsrCall.destroy);
      // the settle window:
      now = now.add(const Duration(milliseconds: 400));
      final restart = g.start();
      expect(restart.call, AsrCall.start);
      g.onListening();
      expect(g.state, AsrState.listening);
      expect(g.errors, 1);
      expect(g.ignoredCalls, 0, reason: 'the guard refused nothing — '
          'the app followed the contract');
    });
  });

  group('the JSONL row', () {
    test('serialises for the capture report', () {
      final g = AsrSessionGuard();
      g.start();
      g.onListening();
      g.onError(5);
      final row = g.toJson();
      expect(row['event'], 'asr_guard');
      expect(row['state'], 'ended');
      expect(row['starts'], 1);
      expect(row['errors'], 1);
      expect((row['last_error'] as Map)['name'], 'client');
      expect(row['settle_ms_remaining'], greaterThan(0));
    });

    test('the decision row names the refused call and why', () {
      final g = AsrSessionGuard();
      g.start();
      g.onListening();
      g.onError(7);
      final d = g.stop();
      expect(d.toJson(), {
        'event': 'asr_guard',
        'call': 'none',
        'reason': contains('already ended'),
      });
    });
  });

  group('silent capture classification (capture #22)', () {
    test('no-match and speechTimeout are silence, not audio faults', () {
      expect(isSilentAsrError(7), isTrue, reason: 'noMatch');
      expect(isSilentAsrError(6), isTrue, reason: 'speechTimeout');
      expect(isSilentAsrError(5), isFalse, reason: 'client — a real fault');
      expect(isSilentAsrError(3), isFalse, reason: 'audio');
      expect(isSilentAsrError(null), isFalse);
    });

    test('a silent window is a miss: never the audio-dropped prompt', () {
      // Capture #22 19:01:55 `client (5)` then 19:02:00 `no-match (7)`:
      // the ladder counted the empty capture as a SECOND recogniser error
      // and spoke "I heard you, but the audio dropped. Please say it
      // again." to a customer who had not spoken yet. The empty window is
      // a MISS — no prompt, no audio-session restart, error counter reset.
      final policy = WakePolicy();
      final first = policy.onAttempt(WakeOutcome.asrError);
      expect(first.spokenPrompt, isNull);
      expect(policy.consecutiveAsrErrors, 1);

      final d = policy.onAttempt(WakeOutcome.miss);
      expect(d.spokenPrompt, isNull);
      expect(d.spokenPrompt, isNot(WakePolicy.asrErrorPrompt));
      expect(d.restartAudioSession, isFalse);
      expect(policy.consecutiveAsrErrors, 0);
    });

    test('a silent watchdog window is a miss: never the audio-dropped line', () {
      // Capture #23 (19:49:53 → 19:51:55, four headless watchdog timeouts
      // with NO recogniser callback): the watchdog recorded each timeout as
      // asrError, so #2 and #4 spoke "I heard you, but the audio dropped."
      // A silent timeout is a MISS — the ladder may raise sensitivity and
      // say "I'm here. Say Robi again." after repeated misses, but it never
      // speaks the audio-dropped line and the asrError counter stays zero.
      final policy = WakePolicy();
      final d1 = policy.onAttempt(WakeOutcome.miss);
      final d2 = policy.onAttempt(WakeOutcome.miss);
      final d3 = policy.onAttempt(WakeOutcome.miss);
      for (final d in [d1, d2, d3]) {
        expect(d.spokenPrompt, isNot(WakePolicy.asrErrorPrompt));
      }
      expect(d3.spokenPrompt, WakePolicy.missPrompt);
      expect(policy.consecutiveAsrErrors, 0);
    });
  });
}
