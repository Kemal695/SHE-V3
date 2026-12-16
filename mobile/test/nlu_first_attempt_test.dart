// =============================================================================
// SHE V3 — "one attempt" NLU battery
// =============================================================================
// The complaint: "the assistant can't understand my command with one attempt,
// most of the time it says not a command I know." Every case below is a phrase
// a real user said (or its Amharic equivalent) that the parser REJECTED before
// this round of fixes. They now all resolve on the first attempt.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/domain/voice_command.dart';

void main() {
  // A 24-relay R24 board with renamed channels — the real shape of the home.
  final devices = [
    for (var i = 1; i <= 24; i++)
      VoiceDevice(
          nodeId: 'n1',
          deviceId: 'd$i',
          deviceName: 'Socket $i',
          displayName: i == 1 ? 'Bedroom light' : null),
    const VoiceDevice(
        nodeId: 'n2', deviceId: 'dx', deviceName: 'Kitchen Socket'),
  ];
  const scenes = [VoiceScene(id: 's1', name: 'good night')];
  const groups = [
    VoiceGroup(id: 'g1', name: 'living room', deviceIds: []),
  ];

  Nlu check(String utterance) {
    final intent = parseVoiceIntent(
      utterance,
      devices: devices,
      scenes: scenes,
      groups: groups,
      latinDeviceTokens: true,
      amharic: true,
    );
    return Nlu(intent, utterance);
  }

  group('high-relay numbers (R24: 21-24)', () {
    test('"turn on socket twenty one" reaches Socket 21', () {
      expect(check('turn on socket twenty one').device, 'Socket 21');
    });
    test('"socket twenty four" reaches Socket 24', () {
      expect(check('turn off socket twenty four').device, 'Socket 24');
    });
    test('"soket twenty tree" still reaches Socket 23 (number homophone)', () {
      expect(check('turn on soket twenty tree').device, 'Socket 23');
    });
  });

  group('recognizer noise on names (fuzzy matching)', () {
    test('"bedroom" said alone reaches the Bedroom light (partial name)', () {
      // The stored name is "Bedroom light"; the user said only "bedroom".
      expect(check('turn on bedroom').device, 'Bedroom light');
    });
    test('"badroom" (one edit) still reaches the Bedroom light', () {
      expect(check('turn on badroom').device, 'Bedroom light');
    });
    test('"kitchen soket" (misspelled noun) reaches Kitchen Socket', () {
      expect(check('turn on kitchen soket').device, 'Kitchen Socket');
    });
  });

  group('verb coverage', () {
    test('"kill the lights" is turn-off, not unknown', () {
      expect(check('kill the lights').action, VoiceAction.turnAllOff);
    });
    test('"power up socket 5" is turn-on', () {
      expect(check('power up socket 5').action, VoiceAction.turnOn);
    });
    test('"power down socket 5" is turn-off', () {
      expect(check('power down socket 5').action, VoiceAction.turnOff);
    });
  });

  group('Amharic conjugated verbs (attached prepositions)', () {
    test('"መብራት አብረልኝ" (turn the light on for me) parses', () {
      final r = parseVoiceIntent('መብራት አብረልኝ',
          devices: devices, amharic: true, latinDeviceTokens: false);
      expect(r.action, VoiceAction.turnAllOn);
      expect(r.group, 'lights');
    });
    test('"ሶኬት ሁለት አጥፌልኝ" (turn socket 2 off for me) targets Socket 2', () {
      final r = parseVoiceIntent('ሶኬት ሁለት አጥፌልኝ',
          devices: devices, amharic: true, latinDeviceTokens: false);
      expect(r.action, VoiceAction.turnOff);
      expect(r.devices.single.deviceName, 'Socket 2');
    });
    test('"ሁሉንም አጥፋቸው" (turn them all off) is the all action', () {
      final r = parseVoiceIntent('ሁሉንም አጥፋቸው',
          devices: devices, amharic: true, latinDeviceTokens: false);
      expect(r.action, VoiceAction.turnAllOff);
    });
  });

  group('groups and scenes on the first try', () {
    test('"turn on the living room" hits the group, not every device', () {
      final r = check('turn on the living room');
      expect(r.action, VoiceAction.turnOnGroup);
      expect(r.groupName, 'living room');
    });
    test('"run good night" activates the scene', () {
      final r = check('run good night');
      expect(r.action, VoiceAction.activateScene);
    });
  });
}

/// Small test helper wrapping an intent.
class Nlu {
  final VoiceIntent intent;
  final String utterance;

  Nlu(this.intent, this.utterance);

  String? get device =>
      intent.devices.isEmpty ? null : intent.devices.first.label;

  VoiceAction get action => intent.action;

  String? get groupName => intent.deviceGroup?.name;
}
