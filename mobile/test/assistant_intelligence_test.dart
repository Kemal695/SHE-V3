// =============================================================================
// SHE V3 — Robi intelligence tests
// =============================================================================
// Pins the three behaviours that make Robi an assistant rather than a remote
// control: remembered context ("turn it off" after naming a device), useful
// follow-up suggestions after an action, and a fallback that teaches instead
// of shrugging. Pure functions, so these run without a plugin or a device.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/domain/assistant_intelligence.dart';
import 'package:she_mobile/features/robi/domain/voice_command.dart';

void main() {
  const bedroom = VoiceDevice(
      nodeId: 'n1', deviceId: 'd1', deviceName: 'Light 1', displayName: 'Bedroom light');
  const socket = VoiceDevice(
      nodeId: 'n1', deviceId: 'd2', deviceName: 'Socket 2');

  group('AssistantMemory', () {
    test('rememberIntent keeps the first targeted device', () {
      final m = const AssistantMemory().rememberIntent(
        const VoiceIntent(action: VoiceAction.turnOn, devices: [bedroom]),
      );
      expect(m.freshDevice?.deviceId, 'd1');
      expect(m.isFresh, isTrue);
    });

    test('an intent without a target inherits the remembered device', () {
      final m = const AssistantMemory()
          .rememberIntent(const VoiceIntent(
              action: VoiceAction.turnOn, devices: [bedroom]))
          .resolveImpliedTarget(
              const VoiceIntent(action: VoiceAction.turnOff));
      expect(m.devices.single.deviceId, 'd1');
    });

    test('an intent that names its own target is never rewritten', () {
      final m = const AssistantMemory()
          .rememberIntent(const VoiceIntent(
              action: VoiceAction.turnOn, devices: [bedroom]))
          .resolveImpliedTarget(
              const VoiceIntent(action: VoiceAction.turnOff, devices: [socket]));
      expect(m.devices.single.deviceId, 'd2');
    });

    test('non-control intents do not inherit the remembered device', () {
      final m = const AssistantMemory()
          .rememberIntent(const VoiceIntent(
              action: VoiceAction.turnOn, devices: [bedroom]))
          .resolveImpliedTarget(
              const VoiceIntent(action: VoiceAction.turnAllOff));
      expect(m.devices, isEmpty);
    });

    test('stale context is not implied', () {
      final m = AssistantMemory(
        lastDevice: bedroom,
        at: DateTime.now().subtract(const Duration(minutes: 10)),
      );
      expect(m.isFresh, isFalse);
      expect(m.freshDevice, isNull);
      final resolved = m.resolveImpliedTarget(
          const VoiceIntent(action: VoiceAction.turnOff));
      expect(resolved.devices, isEmpty);
    });

    test('clear forgets everything', () {
      final m = const AssistantMemory()
          .rememberIntent(const VoiceIntent(
              action: VoiceAction.turnOn, devices: [bedroom]))
          .clear();
      expect(m.isEmpty, isTrue);
    });

    test('group context survives when a later intent has no device', () {
      final m = const AssistantMemory()
          .rememberIntent(const VoiceIntent(
              action: VoiceAction.turnAllOn, group: 'lights'))
          .rememberIntent(const VoiceIntent(action: VoiceAction.queryState));
      expect(m.freshGroup, 'lights');
    });
  });

  group('followUpSuggestions', () {
    test('turn on offers off, dim and all-off', () {
      final s = followUpSuggestions(
          const VoiceIntent(action: VoiceAction.turnOn, devices: [bedroom]));
      expect(s, contains('turn off Bedroom light'));
      expect(s, contains('dim Bedroom light to 40%'));
      expect(s, contains('turn off all lights'));
    });

    test('turn off offers on, all-off and a state query', () {
      final s = followUpSuggestions(
          const VoiceIntent(action: VoiceAction.turnOff, devices: [bedroom]));
      expect(s, contains('turn on Bedroom light'));
      expect(s, contains('what is on?'));
    });

    test('group actions offer both directions for the same group', () {
      final s = followUpSuggestions(const VoiceIntent(
        action: VoiceAction.turnOffGroup,
        deviceGroup: VoiceGroup(id: 'g1', name: 'living room', deviceIds: []),
      ));
      expect(s, contains('turn on living room'));
      expect(s, contains('turn off living room'));
    });

    test('an unknown intent offers nothing', () {
      expect(followUpSuggestions(const VoiceIntent(action: VoiceAction.unknown)),
          isEmpty);
    });

    test('suggestions never include a device-less dim', () {
      final s = followUpSuggestions(
          const VoiceIntent(action: VoiceAction.turnOn));
      expect(s.where((x) => x.startsWith('dim ')), isEmpty);
    });
  });

  group('assistantFallback', () {
    test('names the three command families with examples', () {
      final msg = assistantFallback();
      expect(msg, contains('turn on the bedroom light'));
      expect(msg, contains('which lights are on?'));
      expect(msg, contains('good night'));
    });

    test('echoes what was heard when a transcript is given', () {
      final msg = assistantFallback(transcript: 'make it warm');
      expect(msg, contains('I heard "make it warm"'));
    });

    test('omits the echo when nothing was heard', () {
      expect(assistantFallback(), isNot(contains('I heard')));
    });
  });

  group('assistantGreeting', () {
    test('morning, afternoon and evening', () {
      expect(assistantGreeting(DateTime(2026, 12, 16, 8)), 'Good morning');
      expect(assistantGreeting(DateTime(2026, 12, 16, 13)), 'Good afternoon');
      expect(assistantGreeting(DateTime(2026, 12, 16, 20)), 'Good evening');
    });
  });
}
