import 'package:she_mobile/features/robi/assistant/robi_assistant.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:flutter_test/flutter_test.dart';
import '../nlu_v4/fixtures.dart';

/// The assistant session on top of the parser: pronouns, idempotency,
/// repeat reports and the clarification round.
void main() {
  var now = DateTime(2026, 12, 18, 13, 30);
  RobiAssistant newAssistant([List<Device>? home]) => RobiAssistant(
        home: home ?? capture5Home,
        now: () => now,
      );

  group('the clarification round, end to end', () {
    test('socket -> socket two -> on turns Socket 2 on', () {
      final a = newAssistant();
      final first = a.handle('socket');
      expect(first.command.decision, Decision.clarify);
      expect(a.awaitingAnswer, isTrue);

      final second = a.handle('socket two');
      expect(second.command.decision, Decision.clarify);
      expect(second.spoken, 'Socket 2 — on, off, or status?');

      final third = a.handle('on');
      expect(third.execute, isTrue);
      expect(third.command.action, VoiceAction.turnOn);
      expect(third.command.devices, ['Socket 2']);
      expect(a.awaitingAnswer, isFalse);
    });

    test('`turn on light` asks which light, then `light two` EXECUTES', () {
      final a = newAssistant();
      expect(a.handle('turn on light').command.decision, Decision.clarify);
      // v10 (capture #17 obs 3): the turn-on is carried — the answer
      // executes directly instead of re-asking on/off.
      final done = a.handle('light two');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Light 2']);
    });

    test('an executed clarification answer is applied to the local home', () {
      final a = newAssistant();
      a.handle('socket');
      a.handle('socket two');
      final done = a.handle('on');
      expect(done.execute, isTrue);
      expect(
        a.home.firstWhere((d) => d.name == 'Socket 2').isOn,
        isTrue,
        reason: 'the report after the round must be truthful',
      );
      final report = a.handle('tell me my home status');
      expect(report.spoken, contains('1 is on'));
      expect(report.spoken, contains('Socket 2'));
    });

    test('the idempotency check sees a clarification-executed turn-on', () {
      final a = newAssistant();
      a.handle('socket');
      a.handle('socket two');
      a.handle('on');
      final r = a.handle('turn on socket two');
      expect(r.execute, isFalse);
      expect(r.spoken, 'Socket 2 is already on.');
    });
  });

  group('pronouns', () {
    test('`turn it off` refers to the device just named', () {
      final a = newAssistant();
      expect(a.handle('turn on socket two').execute, isTrue);
      final r = a.handle('turn it off');
      expect(r.rewritten, isTrue);
      expect(r.command.action, VoiceAction.turnOff);
      expect(r.command.devices, ['Socket 2']);
    });

    test('`it on` after a clarification answer still refers to it', () {
      final a = newAssistant();
      a.handle('turn on socket two');
      final r = a.handle('switch it on');
      expect(r.command.action, VoiceAction.turnOn);
      expect(r.command.devices, ['Socket 2']);
    });

    test('without a previous device, `it` is left alone', () {
      final a = newAssistant();
      final r = a.handle('turn it off');
      expect(r.rewritten, isFalse);
      expect(r.command.decision, Decision.reject);
    });
  });

  group('idempotent commands', () {
    test('turning on a device that is already on answers, not executes', () {
      final a = newAssistant(withState(capture5Home, 'Socket 2', isOn: true));
      final r = a.handle('turn on socket two');
      expect(r.execute, isFalse);
      expect(r.command.decision, Decision.respond);
      expect(r.spoken, 'Socket 2 is already on.');
    });

    test('turning off a device that is already off answers', () {
      final a = newAssistant();
      final r = a.handle('turn off socket two');
      expect(r.execute, isFalse);
      expect(r.spoken, 'Socket 2 is already off.');
    });

    test('a mixed group still executes', () {
      final home = withState(capture5Home, 'Light 2', isOn: true);
      final a = newAssistant(home);
      final r = a.handle('turn on all lights');
      expect(r.execute, isTrue);
    });
  });

  group('reports', () {
    test('the same report twice in 30 s is shortened', () {
      final a = newAssistant();
      final first = a.handle('tell me my home status');
      expect(first.spoken, contains('24 devices'));
      final second = a.handle('tell me my home status');
      expect(second.spoken, 'Nothing has changed since I last checked.');
    });

    test('after the window, the full report is spoken again', () {
      final a = newAssistant();
      a.handle('tell me my home status');
      now = now.add(const Duration(seconds: 31));
      final r = a.handle('tell me my home status');
      expect(r.spoken, contains('24 devices'));
    });

    test('a different report is never shortened', () {
      final a = newAssistant();
      a.handle('tell me my home status');
      final r = a.handle('tell me which devices are on');
      expect(r.spoken, isNot('Nothing has changed since I last checked.'));
    });
  });

  group('confirmations', () {
    test('an execution speaks a short line', () {
      final a = newAssistant();
      final r = a.handle('turn on socket two');
      expect(r.spoken, 'Socket 2 on.');
    });

    test('a group execution counts the devices', () {
      final a = newAssistant();
      final r = a.handle('turn on all lights');
      // capture #24: `all lights` includes `Bedroom light` (16, not 15).
      expect(r.spoken, 'On: 16 devices.');
    });
  });

  group('freshness', () {
    test('a report right after a turn-on names the device', () {
      // Capture #5/#6: the report said "None is on" 24 s after Socket 2
      // was switched on. The assistant applies the execution locally, so
      // the very next report is truthful.
      final a = newAssistant();
      a.handle('turn on socket two');
      final r = a.handle('tell me my home status');
      expect(r.spoken, contains('1 is on: Socket 2'));
    });

    test('turning the same device off again executes', () {
      final a = newAssistant();
      a.handle('turn on socket two');
      final r = a.handle('turn off socket two');
      expect(r.execute, isTrue);
      expect(r.command.action, VoiceAction.turnOff);
    });

    test('syncHome replaces the assistant state', () {
      final a = newAssistant();
      a.handle('turn on socket two');
      a.syncHome(capture5Home);
      final r = a.handle('turn on socket two');
      expect(r.execute, isTrue);
    });
  });

  group('the help hint', () {
    test('a reject explains what Robi can do, once', () {
      final a = newAssistant();
      final first = a.handle('the cat sat on the mat');
      expect(first.spoken, contains('turn on socket two'));
      final second = a.handle('the dog sat on the log');
      expect(second.spoken, isNot(contains('turn on socket two')));
    });
  });

  group('session end', () {
    test('clears the pending question but keeps the last device', () {
      final a = newAssistant();
      a.handle('turn on socket two');
      a.handle('socket');
      expect(a.awaitingAnswer, isTrue);
      a.endSession();
      expect(a.awaitingAnswer, isFalse);
      final r = a.handle('turn it off');
      expect(r.command.devices, ['Socket 2']);
    });
  });
}
