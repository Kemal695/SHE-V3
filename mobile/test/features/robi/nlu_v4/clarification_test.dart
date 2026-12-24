import 'package:she_mobile/features/robi/nlu_v4/clarification.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixtures.dart';

/// The clarification round, replayed as the customer experienced it in
/// capture #7 (13:33:04 -> 13:33:18): `socket` -> `which socket?` ->
/// `socket two` -> `on or off?` -> `on`.
void main() {
  ClarificationSession newSession() =>
      ClarificationSession(home: capture5Home);

  group('the capture #7 chain', () {
    test('`socket` -> `socket two` -> `on` executes Socket 2 on', () {
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Socket 2', 'Socket 3', 'Socket 4'],
        action: VoiceAction.unknown,
        question: 'Which one — Socket 2, Socket 3, Socket 4?',
        classWord: 'socket',
      ));

      final two = s.answer('socket two');
      expect(two!.decision, Decision.clarify);
      expect(two.spoken, 'Socket 2 — on, off, or status?');
      expect(s.isOpen, isTrue);

      final on = s.answer('on');
      expect(on!.decision, Decision.execute);
      expect(on.action, VoiceAction.turnOn);
      expect(on.devices, ['Socket 2']);
      expect(s.isOpen, isFalse);
    });

    test('a bare `off` after the on/off question executes off', () {
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Socket 2'],
        action: VoiceAction.unknown,
        question: 'Socket 2 — on, off, or status?',
      ));
      final r = s.answer('off');
      expect(r!.action, VoiceAction.turnOff);
      expect(r.devices, ['Socket 2']);
    });

    test('`yes` and `no` answer the on/off question', () {
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Light 5'],
        action: VoiceAction.unknown,
        question: 'Light 5 — on, off, or status?',
      ));
      expect(s.answer('yes')!.action, VoiceAction.turnOn);
      s.ask(const PendingClarification(
        devices: ['Light 5'],
        action: VoiceAction.unknown,
        question: 'Light 5 — on, off, or status?',
      ));
      expect(s.answer('no')!.action, VoiceAction.turnOff);
    });

    test('`turn it off` answers the on/off question', () {
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Socket 2'],
        action: VoiceAction.unknown,
        question: 'Socket 2 — on, off, or status?',
      ));
      final r = s.answer('turn it off');
      expect(r!.action, VoiceAction.turnOff);
      expect(r.devices, ['Socket 2']);
    });
  });

  group('a different device does not cancel the action', () {
    test('`socket three` retargets a pending turn-on', () {
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Socket 2'],
        action: VoiceAction.turnOn,
        question: 'Socket 2 — on, off, or status?',
      ));
      final r = s.answer('socket three');
      expect(r!.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Socket 3']);
    });

    test('`socket three` after a turn-off question keeps the off', () {
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Socket 2'],
        action: VoiceAction.turnOff,
        question: 'Socket 2 — on, off, or status?',
      ));
      final r = s.answer('socket three');
      expect(r!.action, VoiceAction.turnOff);
      expect(r.devices, ['Socket 3']);
    });
  });

  group('ordinals and groups', () {
    test('`the second one` picks Light 2 from the light candidates', () {
      final s = newSession();
      s.ask(PendingClarification(
        devices: capture5Home
            .where((d) => d.name.startsWith('Light'))
            .map((d) => d.name)
            .toList(),
        action: VoiceAction.unknown,
        question: 'Which light?',
        classWord: 'light',
      ));
      final r = s.answer('the second one');
      expect(r!.devices, ['Light 2']);
    });

    test('`light five` picks Light 5', () {
      final s = newSession();
      s.ask(PendingClarification(
        devices: capture5Home
            .where((d) => d.name.startsWith('Light'))
            .map((d) => d.name)
            .toList(),
        action: VoiceAction.unknown,
        question: 'Which light?',
        classWord: 'light',
      ));
      final r = s.answer('light five');
      expect(r!.devices, ['Light 5']);
    });

    test('`all lights` executes the whole class', () {
      final s = newSession();
      s.ask(PendingClarification(
        devices: capture5Home
            .where((d) => d.name.startsWith('Light'))
            .map((d) => d.name)
            .toList(),
        action: VoiceAction.unknown,
        question: 'Which light?',
        classWord: 'light',
      ));
      final r = s.answer('all lights');
      expect(r!.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOnGroup);
      // capture #24: `all` acts on every member of the class, including
      // the named `Bedroom light` (16, not 15).
      expect(r.devices, hasLength(16));
    });
  });

  group('a new command is not an answer', () {
    test('`turn off socket three` cancels the pending turn-on', () {
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Socket 2'],
        action: VoiceAction.turnOn,
        question: 'Socket 2 — on, off, or status?',
      ));
      expect(s.answer('turn off socket three'), isNull);
      expect(s.isOpen, isFalse);
    });
  });

  group('noise does not lose the round immediately', () {
    test('one miss re-asks, a second gives up WITH help (never a reject)', () {
      // c18 (capture #18 18:25:02 `84`): give-up is a respond carrying the
      // three ways to say it, not null/reject.
      final s = newSession();
      s.ask(const PendingClarification(
        devices: ['Socket 2'],
        action: VoiceAction.unknown,
        question: 'Socket 2 — on, off, or status?',
      ));
      // `banana` is pure noise (the old token `nightfall` became a
      // REAL answer in capture #21 — `Nightfall` = "light four").
      expect(s.answer('banana')?.decision, Decision.clarify);
      expect(s.isOpen, isTrue);
      final giveUp = s.answer('banana');
      expect(giveUp?.decision, Decision.respond);
      expect(giveUp?.spoken, contains("'Socket 2 on'"));
      expect(s.isOpen, isFalse);
    });
  });

  group('an answer with no pending question', () {
    test('is a new topic', () {
      expect(newSession().answer('on'), isNull);
    });
  });
}
