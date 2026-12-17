// =============================================================================
// SHE V3 — Brightness false-positive tests
// =============================================================================
// Live capture 2026-12-17: the user said "socket two" and the recogniser heard
// "sockets to". The parser read "to" as an explicit-level marker, found no
// level, silently defaulted to 70 and EXECUTED 'set Socket 2 to 70%' — a
// brightness change nobody asked for, at 0.80 confidence. The explicit-level
// branch now requires a number that actually parses, and levels may be spoken
// as words.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/domain/command_nlu.dart';
import 'package:she_mobile/features/robi/domain/voice_command.dart';

void main() {
  final devices = [
    for (var i = 1; i <= 5; i++)
      VoiceDevice(nodeId: 'n1', deviceId: 'd$i', deviceName: 'Socket $i'),
    const VoiceDevice(nodeId: 'n2', deviceId: 'dx', deviceName: 'Light 1'),
  ];

  NluResult interpret(String utterance) => commandNlu.interpret(
        utterance,
        devices: devices,
        latinDeviceTokens: true,
        amharic: true,
      );

  group('the capture row: "sockets to" is not a brightness change', () {
    test('never parses as setBrightness', () {
      final r = interpret('sockets to');
      expect(r.action, isNot(VoiceAction.setBrightness));
      expect(r.level, isNull);
    });

    test('surfaces Socket 2 for the on/off question instead (homophone "to")',
        () {
      final r = interpret('sockets to');
      expect(r.action, VoiceAction.unknown);
      expect(r.devices, hasLength(1));
      expect(r.devices.first.deviceName, 'Socket 2');
    });

    test('"socket to on" is still an explicit turn-on (verb present)', () {
      final r = interpret('socket to on');
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices.first.deviceName, 'Socket 2');
    });
  });

  group('explicit levels still work — and now understand words', () {
    test('"set light 1 to 50 percent"', () {
      final r = interpret('set light 1 to 50 percent');
      expect(r.action, VoiceAction.setBrightness);
      expect(r.level, 50);
      expect(r.devices.first.deviceName, 'Light 1');
    });

    test('"set light 1 to fifty" (spoken word, no digits)', () {
      final r = interpret('set light 1 to fifty');
      expect(r.action, VoiceAction.setBrightness);
      expect(r.level, 50);
    });

    test('"dim light 1 to seventy five percent" (compound word)', () {
      final r = interpret('dim light 1 to seventy five percent');
      expect(r.action, VoiceAction.setBrightness);
      expect(r.level, 75);
    });

    test('"dim light 1" keeps the 30% default', () {
      final r = interpret('dim light 1');
      expect(r.action, VoiceAction.setBrightness);
      expect(r.level, 30);
    });

    test('"brighten light 1" keeps the 70% default', () {
      final r = interpret('brighten light 1');
      expect(r.action, VoiceAction.setBrightness);
      expect(r.level, 70);
    });
  });
}
