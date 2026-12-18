import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/wake/wake_policy.dart';

void main() {
  group('sensitivity ladder', () {
    test('starts at base and rises one step per miss', () {
      final policy = WakePolicy(
        baseSensitivity: 0.55,
        maxSensitivity: 0.85,
        step: 0.10,
      );
      expect(policy.sensitivity, 0.55);

      expect(policy.onAttempt(WakeOutcome.miss).sensitivity, closeTo(0.65, 1e-9));
      expect(policy.onAttempt(WakeOutcome.miss).sensitivity, closeTo(0.75, 1e-9));
      expect(policy.onAttempt(WakeOutcome.miss).sensitivity, closeTo(0.85, 1e-9));
      // Ceiling: a fourth miss must not push past max.
      expect(policy.onAttempt(WakeOutcome.miss).sensitivity, closeTo(0.85, 1e-9));
    });

    test('a success after the cooldown resets to base', () {
      var now = DateTime(2026, 12, 18, 11, 0);
      final policy = WakePolicy(now: () => now);
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.miss);
      expect(policy.sensitivity, closeTo(0.75, 1e-9));

      now = now.add(const Duration(minutes: 3));
      final decision = policy.onAttempt(WakeOutcome.detected);
      expect(decision.sensitivity, 0.55);
      expect(decision.reason, contains('reset'));
    });

    test('a quick follow-up stays warm', () {
      var now = DateTime(2026, 12, 18, 11, 0);
      final policy = WakePolicy(now: () => now);
      policy.onAttempt(WakeOutcome.detected); // establishes the last success
      policy.onAttempt(WakeOutcome.miss); // 0.65
      now = now.add(const Duration(seconds: 30));
      final decision = policy.onAttempt(WakeOutcome.detected);
      expect(decision.sensitivity, closeTo(0.65, 1e-9));
      expect(decision.reason, 'warm');
    });

    test('a false wake lowers the sensitivity, never below base', () {
      final policy = WakePolicy();
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.miss);
      expect(policy.sensitivity, closeTo(0.75, 1e-9));

      expect(policy.onAttempt(WakeOutcome.falseWake).sensitivity,
          closeTo(0.65, 1e-9));
      expect(policy.onAttempt(WakeOutcome.falseWake).sensitivity,
          closeTo(0.55, 1e-9));
      expect(policy.onAttempt(WakeOutcome.falseWake).sensitivity,
          closeTo(0.55, 1e-9));
    });
  });

  group('audio session recovery', () {
    test('two consecutive misses restart the session', () {
      final policy = WakePolicy();
      expect(policy.onAttempt(WakeOutcome.miss).restartAudioSession, isFalse);
      expect(policy.onAttempt(WakeOutcome.miss).restartAudioSession, isTrue);
      expect(policy.onAttempt(WakeOutcome.miss).restartAudioSession, isTrue);
    });

    test('one miss alone does not restart anything', () {
      final policy = WakePolicy();
      final d = policy.onAttempt(WakeOutcome.miss);
      expect(d.restartAudioSession, isFalse);
      expect(d.spokenPrompt, isNull);
    });

    test('a recogniser error restarts immediately', () {
      // Capture #5 row 1: `error client (5)` on the first wake attempt.
      final policy = WakePolicy();
      final d = policy.onAttempt(WakeOutcome.asrError);
      expect(d.restartAudioSession, isTrue);
      expect(d.reason, contains('recogniser'));
    });

    test('a success clears the miss counters', () {
      final policy = WakePolicy();
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.detected);
      expect(policy.consecutiveMisses, 0);
      expect(policy.onAttempt(WakeOutcome.miss).restartAudioSession, isFalse);
    });
  });

  group('the spoken fallback', () {
    test('stays silent for the first two misses', () {
      final policy = WakePolicy();
      expect(policy.onAttempt(WakeOutcome.miss).spokenPrompt, isNull);
      expect(policy.onAttempt(WakeOutcome.miss).spokenPrompt, isNull);
    });

    test('speaks on the third miss, in the assistant voice', () {
      final policy = WakePolicy();
      policy.onAttempt(WakeOutcome.miss);
      policy.onAttempt(WakeOutcome.miss);
      final d = policy.onAttempt(WakeOutcome.miss);
      expect(d.spokenPrompt, WakePolicy.missPrompt);
      expect(d.spokenPrompt, contains('Robi'));
    });

    test('the recogniser-error line is a different sentence', () {
      final policy = WakePolicy();
      policy.onAttempt(WakeOutcome.asrError);
      final d = policy.onAttempt(WakeOutcome.asrError);
      expect(d.spokenPrompt, WakePolicy.asrErrorPrompt);
      expect(d.spokenPrompt, isNot(WakePolicy.missPrompt));
    });
  });

  group('reliability statistics', () {
    test('counts episodes and first-attempt wakes', () {
      final policy = WakePolicy();
      policy.onAttempt(WakeOutcome.detected); // episode 1, first try
      policy.onAttempt(WakeOutcome.miss); // episode 2, try 1
      policy.onAttempt(WakeOutcome.miss); // episode 2, try 2
      policy.onAttempt(WakeOutcome.detected); // episode 2, try 3
      policy.onAttempt(WakeOutcome.detected); // episode 3, first try

      final stats = policy.stats;
      expect(stats.attempts, 5);
      expect(stats.detected, 3);
      expect(stats.misses, 2);
      expect(stats.episodes, 3);
      expect(stats.firstAttemptWakes, 2);
      expect(stats.firstAttemptWakeRate, closeTo(2 / 3, 1e-9));
      expect(stats.attemptsPerWake, closeTo(5 / 3, 1e-9));
    });

    test('a clean session is 1.0', () {
      final policy = WakePolicy();
      for (var i = 0; i < 10; i++) {
        policy.onAttempt(WakeOutcome.detected);
      }
      expect(policy.stats.firstAttemptWakeRate, 1.0);
      expect(policy.stats.attemptsPerWake, 1.0);
    });

    test('empty history reports zero, not a division error', () {
      final stats = WakeStats.of(const []);
      expect(stats.firstAttemptWakeRate, 0);
      expect(stats.attemptsPerWake, double.infinity);
    });
  });
}
