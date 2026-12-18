import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/wake/robi_wake_controller.dart';
import 'package:she_mobile/features/robi/wake/wake_policy.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('headless transcript confirmation (PORT-SPEC §1.4)', () {
    late RobiWakeController controller;
    setUp(() => controller = RobiWakeController());

    test('accepts the wake word and accent variants glued to a command', () {
      for (final t in [
        'Robie, turn on the light',
        'Ruby turn off socket two',
        'Robi',
      ]) {
        expect(
          controller.classifyTranscript(t, handledCommand: false),
          WakeOutcome.detected,
          reason: t,
        );
      }
    });

    test('a command after the detector fired is a confirmed wake', () {
      expect(
        controller.classifyTranscript('turn on the light', handledCommand: true),
        WakeOutcome.detected,
      );
      expect(
        controller.classifyTranscript('is socket five on', handledCommand: true),
        WakeOutcome.detected,
      );
    });

    test('speech that is neither the wake word nor a command is a false wake',
        () {
      for (final t in [
        'hey siri',
        'socket two',
        'tell me my home status',
        'ISO 5 device on',
      ]) {
        expect(
          controller.classifyTranscript(t, handledCommand: false),
          WakeOutcome.falseWake,
          reason: t,
        );
      }
    });
  });

  group('a v4 quick reply is handled even though its intent is unknown', () {
    test('a status report counts as a confirmed wake, not a false wake', () {
      final controller = RobiWakeController();
      final handled = controller.isHandledOutcome(
        intentKnown: false,
        message: 'You have 24 devices. 1 is on: Socket 4.',
      );
      expect(handled, isTrue);
      expect(
        controller.classifyTranscript('tell me my home status',
            handledCommand: handled),
        WakeOutcome.detected,
      );
    });

    test('the honest fallback line is still unhandled', () {
      final controller = RobiWakeController();
      expect(
        controller.isHandledOutcome(
          intentKnown: false,
          message: 'I did not understand that. I heard "socket two".',
        ),
        isFalse,
      );
    });
  });

  group('the session ladder is shared across attempts', () {
    test('misses raise sensitivity, asr errors restart, detected completes', () async {
      final controller = RobiWakeController();
      final d1 = await controller.record(WakeOutcome.miss);
      expect(d1.sensitivity, closeTo(0.65, 1e-9));
      expect(d1.restartAudioSession, isFalse);
      final d2 = await controller.record(WakeOutcome.miss);
      expect(d2.sensitivity, closeTo(0.75, 1e-9));
      expect(d2.restartAudioSession, isTrue);
      final d3 = await controller.record(WakeOutcome.asrError);
      expect(d3.restartAudioSession, isTrue);
      expect(controller.policy.consecutiveAsrErrors, 1);
      final d4 = await controller.record(
        WakeOutcome.detected,
        transcript: 'Robie, turn on the light',
      );
      expect(d4.spokenPrompt, isNull);
      expect(controller.policy.stats.attempts, 4);
      expect(controller.policy.stats.detected, 1);
      // The first episode began with a miss, so it was not a first-attempt
      // wake; a clean follow-up wake is.
      expect(controller.policy.stats.firstAttemptWakeRate, 0);
      await controller.record(WakeOutcome.detected);
      expect(controller.policy.stats.firstAttemptWakeRate, closeTo(0.5, 1e-9));
    });

    test('a false wake lowers sensitivity, never below base', () async {
      final controller = RobiWakeController();
      await controller.record(WakeOutcome.miss);
      await controller.record(WakeOutcome.miss);
      final d = await controller.record(
        WakeOutcome.falseWake,
        transcript: 'hey siri',
      );
      expect(d.sensitivity, closeTo(0.65, 1e-9));
      await controller.record(WakeOutcome.falseWake);
      final floor = await controller.record(WakeOutcome.falseWake);
      expect(floor.sensitivity, closeTo(0.55, 1e-9));
    });
  });
}
