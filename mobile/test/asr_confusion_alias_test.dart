// =============================================================================
// SHE V3 — ASR confusion alias tests
// =============================================================================
// Live capture 2026-12-17: spoken "socket three on" (capture 1, which records
// the expected text) came back as "it's okay three on" and "so get three";
// capture 2 recorded only the recogniser output — "it's okay to",
// "it's a good one", "okay five", "it's okay at 5:00" — in every case the
// recogniser's language model replaced the word "socket" with ordinary
// English and the grammar had nothing to match. normalizeAsrConfusions()
// rewrites exactly these evidence-based confusions, and only in a command
// shape.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/domain/command_nlu.dart';
import 'package:she_mobile/features/robi/domain/device_resolver.dart';
import 'package:she_mobile/features/robi/domain/voice_command.dart';

void main() {
  final devices = [
    for (var i = 1; i <= 8; i++)
      VoiceDevice(nodeId: 'n1', deviceId: 'd$i', deviceName: 'Socket $i'),
    for (var i = 1; i <= 8; i++)
      VoiceDevice(nodeId: 'n2', deviceId: 'l$i', deviceName: 'Light $i'),
  ];

  NluResult interpret(String utterance) => commandNlu.interpret(
        utterance,
        devices: devices,
        latinDeviceTokens: true,
        amharic: true,
      );

  group('the rewriter itself (every captured mishearing)', () {
    test('capture 1 row 3: "it\'s okay three on" (expected text recorded)', () {
      expect(normalizeAsrConfusions("it's okay three on"), 'socket three on');
    });

    test('capture 1 row 4: "so get three"', () {
      expect(normalizeAsrConfusions('so get three'), 'socket three');
    });

    test('capture 2 row 3: "it\'s okay to" (homophone number)', () {
      expect(normalizeAsrConfusions("it's okay to"), 'socket to');
    });

    test('capture 2 row 8: "okay five"', () {
      expect(normalizeAsrConfusions('okay five'), 'socket five');
    });

    test('capture 2 row 9: "it\'s okay at 5:00"', () {
      // norm() turns "5:00" into "5 00" before the rewriter runs.
      expect(normalizeAsrConfusions("it's okay at 5 00"), 'socket 5 00');
    });

    test('idempotent: a clean sentence is untouched', () {
      expect(normalizeAsrConfusions('socket three on'), 'socket three on');
      expect(normalizeAsrConfusions('turn on all the lights'),
          'turn on all the lights');
    });
  });

  group('the rewriter does NOT fire on ordinary speech', () {
    test('"it\'s okay" without a number is left alone', () {
      // The rewriter is given normed text by its callers; when nothing
      // rewrites, the input comes back verbatim.
      const t = "it's okay i'll do it later";
      expect(normalizeAsrConfusions(t), t);
    });

    test('"okay google turn on the lights" is left alone', () {
      final out = normalizeAsrConfusions('okay google turn on the lights');
      expect(out, 'okay google turn on the lights');
    });

    test('"a good movie" is left alone (no number)', () {
      expect(normalizeAsrConfusions('a good movie'), 'a good movie');
    });

    test('"okay three people are here" is left alone (words after)', () {
      expect(
        normalizeAsrConfusions('okay three people are here'),
        'okay three people are here',
      );
    });
  });

  group('end to end: every captured mishearing now parses', () {
    test('capture 1 row 3: "it\'s okay three on" -> turn on Socket 3', () {
      final r = interpret("it's okay three on");
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices.single.deviceName, 'Socket 3');
    });

    test('capture 1 row 4: "so get three" -> bare Socket 3 (asks on/off)', () {
      final r = interpret('so get three');
      expect(r.action, VoiceAction.unknown);
      expect(r.devices.single.deviceName, 'Socket 3');
    });

    test('capture 2 row 3: "it\'s okay to" -> bare Socket 2', () {
      final r = interpret("it's okay to");
      expect(r.action, VoiceAction.unknown);
      expect(r.devices.single.deviceName, 'Socket 2');
    });

    test('capture 2 row 4: "it\'s a good one" -> bare Socket 1', () {
      final r = interpret("it's a good one");
      expect(r.action, VoiceAction.unknown);
      expect(r.devices.single.deviceName, 'Socket 1');
    });

    test('capture 2 row 8: "okay five" -> bare Socket 5', () {
      final r = interpret('okay five');
      expect(r.action, VoiceAction.unknown);
      expect(r.devices.single.deviceName, 'Socket 5');
    });

    test('capture 2 row 9: "it\'s okay at 5:00" -> bare Socket 5', () {
      final r = interpret("it's okay at 5:00");
      expect(r.action, VoiceAction.unknown);
      expect(r.devices.single.deviceName, 'Socket 5');
    });
  });
}
