/// The "understands my language at once" proof.
///
/// None of these strings appears in any capture. They are plausible
/// NEW surface forms of the same sounds the captures already showed
/// the recogniser produces for this speaker. The phonetic layer must
/// handle them WITHOUT a new alias entry — that is the whole point of
/// replacing the closed alias table with sound matching.
library;
import '../nlu_v4/fixtures.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';

void main() {
  final robi = RobiNluV4(capture3Home);

  test('"sock it three on" (never captured) -> turn on Socket 3', () {
    final r = robi.parse('sock it three on');
    expect(r.action, VoiceAction.turnOn);
    expect(r.devices, ['Socket 3']);
    expect(r.decision, Decision.execute);
    expect(r.viaPhoneticRescue, isTrue,
        reason: 'must be tagged so the trial can measure rescue accuracy');
  });

  test('"so kat three on" (never captured) -> turn on Socket 3', () {
    final r = robi.parse('so kat three on');
    expect(r.action, VoiceAction.turnOn);
    expect(r.devices, ['Socket 3']);
    expect(r.viaPhoneticRescue, isTrue);
  });

  test('"as gate three on" (never captured) -> turn on Socket 3', () {
    final r = robi.parse('as gate three on');
    expect(r.action, VoiceAction.turnOn);
    expect(r.devices, ['Socket 3']);
    expect(r.viaPhoneticRescue, isTrue);
  });

  test('"also gat to on" (never captured) -> turn on Socket 2', () {
    final r = robi.parse('also gat to on');
    expect(r.action, VoiceAction.turnOn);
    expect(r.devices, ['Socket 2']);
    expect(r.viaPhoneticRescue, isTrue);
  });

  test('"as okay too off" (never captured) -> turn off Socket 2', () {
    final r = robi.parse('as okay too off');
    expect(r.action, VoiceAction.turnOff);
    expect(r.devices, ['Socket 2']);
  });

  test('near miss without an action word asks, never executes', () {
    final r = robi.parse('get'); // 2/3 of `skt`, no number, no on/off
    expect(r.decision, Decision.clarify);
    expect(r.spoken, contains('Socket'));
  });

  test('a number with no device sound stays rejected', () {
    expect(robi.parse('seventy five').decision, Decision.reject);
    expect(robi.parse('12').decision, Decision.reject);
  });

  test('long rambling text never triggers sound matching', () {
    final r = robi.parse('i was saying to my friend that the kettle '
        'needs descaling tonight because of the limescale');
    expect(r.decision, Decision.reject);
  });
}
