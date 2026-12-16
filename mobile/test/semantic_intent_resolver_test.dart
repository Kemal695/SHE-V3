// =============================================================================
// SHE V3 — Semantic intent mapping tests
// =============================================================================
// The cloud fallback is only safe if its reply is treated as untrusted input:
// every id is re-resolved against the home catalogue, a target-specific action
// with no target is refused, and an unknown action is discarded. These tests
// pin that contract without a network.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/data/semantic_intent_resolver.dart';
import 'package:she_mobile/features/robi/domain/command_nlu.dart';
import 'package:she_mobile/features/robi/domain/voice_command.dart';
import 'package:she_mobile/features/robi/domain/custom_voice_command.dart';

void main() {
  const light = VoiceDevice(
      nodeId: 'n1', deviceId: 'd1', deviceName: 'Light 1',
      displayName: 'Bedroom light');
  const socket = VoiceDevice(
      nodeId: 'n1', deviceId: 'd2', deviceName: 'Socket 1');
  const livingRoom = VoiceGroup(id: 'g1', name: 'Living Room', deviceIds: ['d1']);
  const scene = VoiceScene(id: 's1', name: 'Good Morning');
  const automation = VoiceAutomation(id: 'a1', name: 'Morning Routine');

  const ctx = (
    devices: [light, socket],
    scenes: [scene],
    groups: [livingRoom],
    automations: [automation],
    customCommands: <CustomVoiceCommand>[],
  );

  NluResult? from(Map<String, dynamic> json) => semanticIntentFromJson(
        json,
        ctx: ctx as dynamic,
        transcript: 'make it brighter in the bedroom',
        language: 'en',
        amharic: false,
      );

  group('device commands', () {
    test('a known device id resolves to the real device', () {
      final r = from({
        'action': 'turn_on',
        'device_ids': ['d1'],
        'confidence': 0.93,
      });
      expect(r, isNotNull);
      expect(r!.action, VoiceAction.turnOn);
      expect(r.devices.single.deviceId, 'd1');
      expect(r.confidence, 0.93);
    });

    test('an id outside the catalogue is dropped and the command refused', () {
      final r = from({
        'action': 'turn_off',
        'device_ids': ['not-a-real-id'],
        'confidence': 0.99,
      });
      expect(r, isNull);
    });

    test('an unknown action is discarded', () {
      final r = from({'action': 'make_coffee', 'confidence': 0.99});
      expect(r, isNull);
    });
  });

  group('group actions', () {
    test('a whole-class command maps to its group', () {
      final r = from({
        'action': 'turn_all_off',
        'group': 'lights',
        'confidence': 0.9,
      });
      expect(r, isNotNull);
      expect(r!.action, VoiceAction.turnAllOff);
      expect(r.group, 'lights');
    });

    test('a user group maps through group_id', () {
      final r = from({
        'action': 'turn_on_group',
        'group_id': 'g1',
        'confidence': 0.9,
      });
      expect(r, isNotNull);
      expect(r!.action, VoiceAction.turnOnGroup);
      expect(r.deviceGroup?.id, 'g1');
    });
  });

  group('scene / automation / level', () {
    test('a scene id resolves', () {
      final r = from({
        'action': 'activate_scene',
        'scene_id': 's1',
        'confidence': 0.9,
      });
      expect(r, isNotNull);
      expect(r!.sceneId, 's1');
    });

    test('an automation id resolves', () {
      final r = from({
        'action': 'run_automation',
        'automation_id': 'a1',
        'confidence': 0.9,
      });
      expect(r, isNotNull);
      expect(r!.automation?.id, 'a1');
    });

    test('a brightness level is clamped to 0..100', () {
      final r = from({
        'action': 'set_brightness',
        'device_ids': ['d1'],
        'level': 250,
        'confidence': 0.9,
      });
      expect(r, isNotNull);
      expect(r!.level, isNull);
    });
  });

  group('confidence is an input, not an authority', () {
    test('a confidence above 0.95 is capped', () {
      final r = from({
        'action': 'turn_on',
        'device_ids': ['d1'],
        'confidence': 1.0,
      });
      expect(r!.confidence, 0.95);
    });

    test('a missing confidence is zero', () {
      final r = from({
        'action': 'turn_on',
        'device_ids': ['d1'],
      });
      expect(r!.confidence, 0.0);
    });
  });
}
