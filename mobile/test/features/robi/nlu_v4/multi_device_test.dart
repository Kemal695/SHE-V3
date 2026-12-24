/// v11 — two devices at once (capture #20's third complaint:
/// "I can't turn on and off two devices at once").
///
/// Every power command in every capture so far carried exactly one
/// target (`exec: On 1 target(s)` — 100 % of capture #20's rows).
/// The grammar treated `and` as a filler, so `turn on socket two and
/// light three` resolved the FIRST device and dropped the rest.
/// v11 resolves device LISTS:
///
/// * `turn on socket two and light three` -> [Socket 2, Light 3]
/// * `turn off light two and light four`  -> [Light 2, Light 4]
/// * `turn on light two and four` (elided) -> [Light 2, Light 4]
/// * `socket two and light three on` (device-first)
/// * `is socket two and light three on` (question — answered,
///   never executed)
/// * the which-one round accepts a list answer: `socket two and
///   three` with a carried action
///
/// And the capture-#16 alias correction still owns its shape:
/// `socket to 7` is Socket 7, never [Socket 2, Socket 7].
library;

import 'package:she_mobile/features/robi/robi_assistant_v11.dart';
import 'package:flutter_test/flutter_test.dart';

List<Device> home() => [
      Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++) Device('Light $i', isOn: false),
      for (var i = 2; i <= 8; i++) Device('Socket $i', isOn: false),
      Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh() => RobiAssistant(home: home());

void main() {
  group('cross-class lists', () {
    test('`turn on socket two and light three` executes BOTH', () {
      final a = fresh();
      final t = a.handle('turn on socket two and light three');
      expect(t.execute, isTrue);
      expect(t.command.action, VoiceAction.turnOn);
      expect(t.command.devices, ['Socket 2', 'Light 3']);
      expect(t.spoken, 'Socket 2 and Light 3 on.');
      expect(a.home.firstWhere((d) => d.name == 'Socket 2').isOn, isTrue);
      expect(a.home.firstWhere((d) => d.name == 'Light 3').isOn, isTrue);
    });

    test('`turn off socket two and light three` (the off case)', () {
      final a = fresh();
      a.handle('turn on socket two');
      a.handle('turn on light three');
      final t = a.handle('turn off socket two and light three');
      expect(t.execute, isTrue);
      expect(t.command.action, VoiceAction.turnOff);
      expect(t.command.devices, ['Socket 2', 'Light 3']);
      expect(t.spoken, 'Socket 2 and Light 3 off.');
    });

    test('the separator is optional after filler stripping', () {
      final a = fresh();
      final t = a.handle('turn on socket two light three');
      expect(t.command.devices, ['Socket 2', 'Light 3']);
    });
  });

  group('same-class lists', () {
    test('`turn off light two and light four`', () {
      final a = fresh();
      a.handle('turn on light two');
      a.handle('turn on light four');
      final t = a.handle('turn off light two and light four');
      expect(t.execute, isTrue);
      expect(t.command.devices, ['Light 2', 'Light 4']);
      expect(t.spoken, 'Light 2 and Light 4 off.');
    });

    test('the elided number: `turn on light two and four`', () {
      final a = fresh();
      final t = a.handle('turn on light two and four');
      expect(t.execute, isTrue);
      expect(t.command.devices, ['Light 2', 'Light 4']);
    });

    test('the elided number survives filler stripping: `light two four`', () {
      final a = fresh();
      final t = a.handle('turn on light two four');
      expect(t.command.devices, ['Light 2', 'Light 4']);
    });

    test('duplicates collapse: `turn on socket two and socket two`', () {
      final a = fresh();
      final t = a.handle('turn on socket two and socket two');
      expect(t.command.devices, ['Socket 2']);
    });
  });

  group('the capture-#16 alias correction is untouched', () {
    test('`turn on socket to 7` is Socket 7, never a list', () {
      final a = fresh();
      final t = a.handle('turn on socket to 7');
      expect(t.command.devices, ['Socket 7'],
          reason: 'a confusable number (`to`) is a QUESTION surface; '
              'the trailing digit corrects, it does not extend');
    });

    test('`is socket to on` still answers the question', () {
      final a = fresh();
      final t = a.handle('is socket to on');
      expect(t.execute, isFalse);
      expect(t.spoken, 'Socket 2 is off.');
    });
  });

  group('list questions and idempotency', () {
    test('`is socket two and light three on` answers both, never executes', () {
      final a = fresh();
      final t = a.handle('is socket two and light three on');
      expect(t.execute, isFalse);
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2', 'Light 3']);
      expect(t.spoken, 'None of the 2 is on.');
    });

    test('an already-in-state list answers instead of queueing no-ops', () {
      final a = fresh();
      a.handle('turn on socket two');
      a.handle('turn on light three');
      final t = a.handle('turn on socket two and light three');
      expect(t.execute, isFalse);
      expect(t.spoken, 'All 2 are already on.');
    });
  });

  group('list answers inside a clarification round', () {
    test('`socket two and three` answers the carried turn-off', () {
      final a = fresh();
      a.handle('turn off socket');
      final done = a.handle('socket two and three');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOff);
      expect(done.command.devices, ['Socket 2', 'Socket 3']);
      expect(done.spoken, 'Socket 2 and Socket 3 off.');
    });

    test('a list answer with no carried action re-asks on/off for the list',
        () {
      final a = fresh();
      a.handle('socket two');
      final t = a.handle('socket two and three');
      expect(t.command.decision, Decision.clarify);
      expect(t.spoken, 'Socket 2 and Socket 3 — on, off, or status?');
      final done = a.handle('turn on');
      expect(done.execute, isTrue);
      expect(done.command.devices, ['Socket 2', 'Socket 3']);
    });
  });

  group('the bias list covers the pair forms', () {
    test('same-class pairs are present for a 24-device home', () {
      final names = home().map((d) => d.name).toList();
      final bias = robiBiasPhrases(deviceNames: names);
      expect(bias.length, lessThanOrEqualTo(512));
      expect(bias.first, startsWith('is '),
          reason: 'questions stay first (the capture-#17 root fix)');
      expect(bias.contains('is socket two on'), isTrue);
      expect(bias.contains('socket two and three'), isTrue);
      expect(bias.contains('light two and four'), isTrue);
      expect(bias, isNot(contains('socket two and socket thirteen')),
          reason: 'pairs are same-class elided forms, not the full '
              'cross product');
    });

    test('the old 48-phrase budget still works (explicit max)', () {
      final bias = robiBiasPhrases(deviceNames: home().map((d) => d.name).toList(), max: 48);
      expect(bias.length, 48);
      expect(bias.first, startsWith('is '));
    });
  });
}
