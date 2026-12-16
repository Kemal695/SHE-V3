// =============================================================================
// SHE V3 — Clarification answer tests
// =============================================================================
// Pins the behaviour that makes a clarification usable: when Robi asks
// "Which one — Light 1, Light 2?", the ANSWER must be understood as a slot
// fill ("the second one", "light 1", "the living room", "40 percent"), not
// re-parsed as a fresh command. Before this, a bare answer had no verb, parsed
// as unknown, and the user was told "I did not understand" by the assistant
// that had just asked the question.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/domain/clarification_resolver.dart';
import 'package:she_mobile/features/robi/domain/command_nlu.dart';
import 'package:she_mobile/features/robi/domain/device_resolver.dart';
import 'package:she_mobile/features/robi/domain/voice_command.dart';

void main() {
  // Two devices with the SAME user label — the realistic ambiguity the policy
  // asks about ("I found two bedrooms. Which one?").
  const bedroom1 = VoiceDevice(
      nodeId: 'n1', deviceId: 'd1', deviceName: 'Light 1',
      displayName: 'Bedroom light');
  const bedroom2 = VoiceDevice(
      nodeId: 'n2', deviceId: 'd2', deviceName: 'Light 2',
      displayName: 'Bedroom light');
  const socket1 = VoiceDevice(
      nodeId: 'n1', deviceId: 'd3', deviceName: 'Socket 1');
  const devices = [bedroom1, bedroom2, socket1];

  const livingRoom = VoiceGroup(
      id: 'g1', name: 'Living Room', deviceIds: ['d1', 'd2']);
  const groups = [livingRoom];
  const scenes = [VoiceScene(id: 's1', name: 'Good Morning')];
  const automations = [
    VoiceAutomation(id: 'a1', name: 'Morning Routine'),
  ];

  /// A pending "turn on" with two candidates — the state the policy produces
  /// when the transcript does not distinguish Light 1 from Light 2.
  final ambiguous = commandNlu.interpret(
    'turn on the bedroom light',
    devices: devices,
    latinDeviceTokens: true,
    amharic: false,
    ambiguityWindow: 0.05,
  );
  final candidates = ambiguous.candidates;

  group('ordinal answers', () {
    test('"the second one" picks the second candidate', () {
      final res = resolveClarificationAnswer(
        answer: 'the second one',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.devices.single.deviceId, 'd2');
      expect(res.result.action, VoiceAction.turnOn);
    });

    test('"2" alone is an ordinal', () {
      final res = resolveClarificationAnswer(
        answer: '2',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.devices.single.deviceId, 'd2');
    });

    test('Amharic ordinal "ሁለተኛ" picks the second candidate', () {
      final res = resolveClarificationAnswer(
        answer: 'ሁለተኛ',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
        amharic: true,
        latinDeviceTokens: false,
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.devices.single.deviceId, 'd2');
    });

    test('an ordinal past the candidate list does not resolve', () {
      final res = resolveClarificationAnswer(
        answer: 'the fifth one',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isFalse);
    });
  });

  group('"the other one"', () {
    test('picks the candidate that is not the pending device', () {
      final pending = ambiguous.withImpliedDevices([bedroom1]);
      final res = resolveClarificationAnswer(
        answer: 'the other one',
        pending: pending,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.devices.single.deviceId, 'd2');
    });
  });

  group('bare names', () {
    test('a device name fills the target and keeps the action', () {
      final res = resolveClarificationAnswer(
        answer: 'socket 1',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.devices.single.deviceId, 'd3');
      expect(res.result.action, VoiceAction.turnOn);
    });

    test('a user group fills the group target', () {
      final res = resolveClarificationAnswer(
        answer: 'the living room',
        pending: ambiguous,
        devices: devices,
        groups: groups,
        candidates: candidates,
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.deviceGroup?.id, 'g1');
      expect(res.result.action, VoiceAction.turnOn);
    });

    test('a scene name fills the scene target', () {
      final pending = commandNlu.interpret(
        'activate the scene',
        devices: devices,
        scenes: scenes,
        latinDeviceTokens: true,
        amharic: false,
      );
      final res = resolveClarificationAnswer(
        answer: 'good morning',
        pending: pending,
        devices: devices,
        scenes: scenes,
        candidates: const [],
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.sceneId, 's1');
    });

    test('an automation name fills the automation target', () {
      final pending = commandNlu.interpret(
        'run the routine',
        devices: devices,
        automations: automations,
        latinDeviceTokens: true,
        amharic: false,
      );
      final res = resolveClarificationAnswer(
        answer: 'morning routine',
        pending: pending,
        devices: devices,
        automations: automations,
        candidates: const [],
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.automation?.id, 'a1');
    });
  });

  group('levels', () {
    test('"40 percent" fills the brightness level', () {
      final pending = commandNlu.interpret(
        'dim the light',
        devices: devices,
        latinDeviceTokens: true,
        amharic: false,
      );
      final res = resolveClarificationAnswer(
        answer: '40 percent',
        pending: pending,
        devices: devices,
        candidates: const [],
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.level, 40);
    });
  });

  group('restated commands', () {
    test('"turn off light 2" is used as a new command, not a slot fill', () {
      final res = resolveClarificationAnswer(
        answer: 'no, turn off light 2',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isTrue);
      expect(res.result.action, VoiceAction.turnOff);
      expect(res.result.devices.single.deviceId, 'd2');
    });
  });

  group('unresolved answers', () {
    test('an unrelated word does not resolve', () {
      final res = resolveClarificationAnswer(
        answer: 'banana',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isFalse);
    });

    test('an empty answer does not resolve', () {
      final res = resolveClarificationAnswer(
        answer: '   ',
        pending: ambiguous,
        devices: devices,
        candidates: candidates,
      );
      expect(res.namedTarget, isFalse);
    });
  });

  group('candidates must really be ambiguous', () {
    test('a single candidate is never ambiguous', () {
      final r = commandNlu.interpret(
        'turn on light 1',
        devices: devices,
        latinDeviceTokens: true,
        amharic: false,
      );
      expect(r.isAmbiguous, isFalse);
    });
  });
}
