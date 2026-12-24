/// Safety tests: phrasings NOT in any capture. The new layers must
/// never turn noise into an execution.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'fixtures.dart';

void main() {
  final robi = RobiNluV4(capture3Home);

  group('everyday speech never executes anything', () {
    test('the cat sat on the mat', () {
      expect(robi.parse('the cat sat on the mat').decision,
          Decision.reject);
    });

    test('what is the time', () {
      expect(robi.parse('what is the time').decision, Decision.reject);
    });

    test('a bare number', () {
      expect(robi.parse('seventy five').decision, Decision.reject);
    });

    test('"hey siri" never touches a device (siri -> 3 confusion)', () {
      // `siri` maps to 3 for the capture-4 question family; a bare
      // greeting to another assistant must never reach an action.
      final r = robi.parse('hey siri');
      expect(r.decision, isNot(Decision.execute));
      expect(r.action, isNot(VoiceAction.turnOn));
      expect(r.action, isNot(VoiceAction.setBrightness));
    });

    test('a garbled all-devices sentence never becomes a toggle', () {
      final r = robi.parse('not only talking to all device that has tell me');
      expect(r.action, isNot(VoiceAction.turnOn));
      expect(r.action, isNot(VoiceAction.turnOff));
    });

    test('a rambling wish never executes (`like to` frames to `light 2`)', () {
      // `like to` -> consonant skeleton `lkt`, which covers `light`
      // plus the number 2. The phonetic layer may ASK about Light 2,
      // but a sentence that is not about the home must never EXECUTE.
      final r = robi.parse('i would like to order a pizza');
      expect(r.decision, isNot(Decision.execute));
      expect(r.action, isNot(VoiceAction.turnOn));
      expect(r.action, isNot(VoiceAction.turnOff));
    });

    test('music chatter never executes (`some music` frames to `tv soket`)', () {
      final r = robi.parse('play some music');
      expect(r.decision, isNot(Decision.execute));
      expect(r.action, isNot(VoiceAction.turnOn));
      expect(r.action, isNot(VoiceAction.turnOff));
    });
  });

  group('commands the user will say, phrased naturally', () {
    test('turn on the bedroom light', () {
      final r = robi.parse('turn on the bedroom light');
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Bedroom light']);
    });

    test('turn off all sockets (plural class)', () {
      final r = robi.parse('turn off all sockets');
      expect(r.action, VoiceAction.turnOffGroup);
      // capture #24: the socket class includes `Tv soket` (`soket` = socket).
      expect(r.devices, ['Socket 1', 'Socket 2', 'Socket 3', 'Tv soket']);
    });

    test('switch off every socket', () {
      final r = robi.parse('switch off every socket');
      expect(r.action, VoiceAction.turnOffGroup);
    });

    test('can you turn on socket two please', () {
      final r = robi.parse('can you turn on socket two please');
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Socket 2']);
    });

    test('socket one status (device-first status question)', () {
      final r = robi.parse('socket one status');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 1']);
    });

    test('set socket three to seventy five', () {
      final r = robi.parse('set socket three to seventy five');
      expect(r.action, VoiceAction.setBrightness);
      expect(r.devices, ['Socket 3']);
    });

    test('dim the bedroom light to fifty', () {
      final r = robi.parse('dim the bedroom light to fifty');
      expect(r.action, VoiceAction.setBrightness);
      expect(r.devices, ['Bedroom light']);
    });

    test('is the bedroom light on', () {
      final r = robi.parse('is the bedroom light on');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Bedroom light']);
    });

    test('a device the home does not have is refused, not guessed', () {
      final r = robi.parse('kitchen light on');
      expect(r.decision, Decision.reject);
      expect(r.devices, isEmpty);
    });
  });
}
