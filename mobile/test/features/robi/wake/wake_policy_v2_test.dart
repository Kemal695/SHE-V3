import 'package:she_mobile/features/robi/wake/wake_policy.dart';
import 'package:flutter_test/flutter_test.dart';

/// The wake-outcome rule and the durable stats log — capture #7 findings.
void main() {
  const fallback = "I heard you, but the audio dropped. Please say it again.";
  const classifier = WakeClassifier(fallbackLine: fallback);

  group('the outcome rule', () {
    test('a correct status report is a detection, never a false wake', () {
      // Capture #7: `tell me my device status` -> `You have 24 devices...`
      // was logged as falseWake 3 times, pushing the false-wake rate to
      // 18/hour when the real number was 0.
      final outcome = classifier.classify(
        detectorFired: true,
        spokenAnswer: 'You have 24 devices. None is on. 24 are off.',
      );
      expect(outcome, WakeOutcome.detected);
    });

    test('the honest fallback line is a false wake', () {
      expect(
        classifier.classify(detectorFired: true, spokenAnswer: fallback),
        WakeOutcome.falseWake,
      );
    });

    test('punctuation and case do not make a different sentence', () {
      expect(
        classifier.classify(
          detectorFired: true,
          spokenAnswer:
              'I heard you, but the audio dropped.  Please say it again!',
        ),
        WakeOutcome.falseWake,
      );
    });

    test('no spoken answer after a detection is still a detection', () {
      expect(
        classifier.classify(detectorFired: true),
        WakeOutcome.detected,
      );
    });

    test('a recogniser error is an ASR error', () {
      expect(
        classifier.classify(
          detectorFired: true,
          recognizerError: true,
          spokenAnswer: fallback,
        ),
        WakeOutcome.asrError,
      );
    });

    test('no detector firing is a miss', () {
      expect(classifier.classify(detectorFired: false), WakeOutcome.miss);
    });
  });

  group('the durable stats log', () {
    test('outlives the policy history (the dispose bug)', () {
      final log = WakeStatsLog();
      final policy = WakePolicy(statsLog: log);
      for (var i = 0; i < 12; i++) {
        policy.onAttempt(WakeOutcome.detected);
      }
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.detected);

      // What VoiceScreen.dispose() does today:
      policy.clearHistory();
      expect(policy.history, isEmpty);

      // The log still has the whole session.
      expect(log.length, 15);
      expect(log.stats.attempts, 15);
      expect(log.stats.detected, 13);
      // 12 clean wakes + the episode that needed three attempts.
      expect(log.stats.episodes, 13);
      expect(log.stats.firstAttemptWakes, 12);
    });

    test('serialises to the JSONL row the capture report reads', () {
      final log = WakeStatsLog();
      final policy = WakePolicy(statsLog: log);
      policy.onAttempt(WakeOutcome.detected);
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.asrError);

      final json = log.toJson();
      expect(json['attempts'], 4);
      expect(json['detected'], 1);
      expect(json['misses'], 2);
      expect(json['asr_errors'], 1);
      expect(json['episodes'], 2);
      expect(json['first_attempt_wake_rate'], 0.5);
    });

    test('a clean session is 1.0 and one attempt per wake', () {
      final log = WakeStatsLog();
      final policy = WakePolicy(statsLog: log);
      for (var i = 0; i < 20; i++) {
        policy.onAttempt(WakeOutcome.detected);
      }
      final json = log.toJson();
      expect(json['first_attempt_wake_rate'], 1.0);
      expect(json['attempts_per_wake'], 1.0);
    });

    test('reset clears it', () {
      final log = WakeStatsLog();
      final policy = WakePolicy(statsLog: log);
      policy.onAttempt(WakeOutcome.detected);
      log.reset();
      expect(log.length, 0);
      expect(log.stats.firstAttemptWakeRate, 0);
    });
  });
}
