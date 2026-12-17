// =============================================================================
// SHE V3 — Bare device name clarification tests
// =============================================================================
// The 2026-12-17 capture: "socket three" and "bedroom light" were heard
// PERFECTLY by the recogniser and still rejected, because a bare name carries
// no power verb. The fix is a dialogue move, not a grammar guess: the name is
// surfaced, the safety policy asks "on or off?", and the one-word answer fills
// the action slot. Nothing is ever executed from a bare name alone.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/domain/clarification_resolver.dart';
import 'package:she_mobile/features/robi/domain/command_nlu.dart';
import 'package:she_mobile/features/robi/domain/command_safety_policy.dart';
import 'package:she_mobile/features/robi/domain/voice_command.dart';

void main() {
  // The capture home's shape: numbered sockets, one renamed channel.
  final devices = [
    for (var i = 1; i <= 5; i++)
      VoiceDevice(
          nodeId: 'n1',
          deviceId: 'd$i',
          deviceName: 'Socket $i',
          displayName: i == 3 ? 'Tv soket' : null),
    const VoiceDevice(
        nodeId: 'n2', deviceId: 'dx', deviceName: 'Light 1',
        displayName: 'Bedroom light'),
  ];

  NluResult interpret(String utterance) => commandNlu.interpret(
        utterance,
        devices: devices,
        latinDeviceTokens: true,
        amharic: true,
      );

  group('the NLU surfaces a confident bare device match', () {
    test('capture row: "socket three" is a named target, not empty unknown', () {
      final r = interpret('socket three');
      expect(r.action, VoiceAction.unknown);
      expect(r.devices, hasLength(1));
      expect(r.devices.first.deviceName, 'Socket 3');
      expect(r.confidence, greaterThanOrEqualTo(0.8));
    });

    test('capture row: "bedroom light" surfaces the renamed channel', () {
      final r = interpret('bedroom light');
      expect(r.action, VoiceAction.unknown);
      expect(r.devices.first.label, 'Bedroom light');
    });

    test('a bare CLASS noun ("lights") does not single out one device', () {
      final r = interpret('lights');
      expect(r.action, VoiceAction.unknown);
      expect(r.devices, isEmpty);
    });

    test('"turn on" with no device stays a plain unknown', () {
      final r = interpret('turn on');
      expect(r.action, VoiceAction.unknown);
      expect(r.devices, isEmpty);
    });
  });

  group('the policy asks "on or off?" instead of rejecting', () {
    test('a surfaced bare device becomes an action clarification', () {
      final decision = commandSafetyPolicy.decide(interpret('socket three'));
      expect(decision.decision, Decision.clarify);
      expect(decision.question, contains('on or off?'));
      // The question uses the LABEL the user says, which for Socket 3 is the
      // rename "Tv soket".
      expect(decision.question, contains('Tv soket'));
    });

    test('a bare name NEVER executes — there is nothing to run yet', () {
      final r = interpret('socket three');
      // Even at full confidence the action slot is missing, so the policy may
      // only ever ask.
      final confident = NluResult(
        transcript: r.transcript,
        normalized: r.normalized,
        language: r.language,
        action: r.action,
        devices: r.devices,
        confidence: 1.0,
      );
      expect(commandSafetyPolicy.decide(confident).decision,
          Decision.clarify);
    });
  });

  group('the one-word answer fills the action slot', () {
    test('"on" to a bare-name question becomes turnOn on that device', () {
      final pending = interpret('socket three');
      final resolution = resolveClarificationAnswer(
        answer: 'on',
        pending: pending,
        devices: devices,
        candidates: const [],
        latinDeviceTokens: true,
      );
      expect(resolution.namedTarget, isTrue);
      expect(resolution.source, 'action(turnOn)');
      expect(resolution.result.action, VoiceAction.turnOn);
      expect(resolution.result.devices.single.deviceName, 'Socket 3');
    });

    test('"just off, please" works with filler words', () {
      final resolution = resolveClarificationAnswer(
        answer: 'just off, please',
        pending: interpret('socket three'),
        devices: devices,
        candidates: const [],
      );
      expect(resolution.result.action, VoiceAction.turnOff);
    });

    test('Amharic "አብር" (turn on) fills the slot', () {
      final resolution = resolveClarificationAnswer(
        answer: 'አብር',
        pending: interpret('socket three'),
        devices: devices,
        candidates: const [],
      );
      expect(resolution.result.action, VoiceAction.turnOn);
    });

    test('a contradicting answer ("on off") is not usable', () {
      final resolution = resolveClarificationAnswer(
        answer: 'on off',
        pending: interpret('socket three'),
        devices: devices,
        candidates: const [],
      );
      expect(resolution.namedTarget, isFalse);
    });

    test('"on" does NOT answer a which-device question (action already known)',
        () {
      // Pending: "turn on" with two Bedroom lights — the question is
      // "which one?", and "on" must not resolve it.
      final pending = NluResult(
        transcript: 'turn on the bedroom light',
        normalized: 'turn on the bedroom light',
        language: 'en',
        action: VoiceAction.turnOn,
        devices: const [],
        candidates: const [],
      );
      final resolution = resolveClarificationAnswer(
        answer: 'on',
        pending: pending,
        devices: devices,
        candidates: const [],
      );
      expect(resolution.namedTarget, isFalse);
    });
  });

  group('end to end: bare name, then the answer executes', () {
    test('"socket three" + "on" parses, merges and clears the execute bar',
        () {
      final bare = interpret('socket three');
      expect(commandSafetyPolicy.decide(bare).decision, Decision.clarify);

      final merged = resolveClarificationAnswer(
        answer: 'on',
        pending: bare,
        devices: devices,
        candidates: const [],
      ).result;
      final decision = commandSafetyPolicy.decide(merged);
      expect(decision.decision, Decision.execute);
      expect(merged.action, VoiceAction.turnOn);
      expect(merged.devices.single.deviceName, 'Socket 3');
    });
  });
}
