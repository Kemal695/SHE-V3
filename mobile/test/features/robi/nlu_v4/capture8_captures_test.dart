import 'package:she_mobile/features/robi/assistant/robi_assistant.dart';
import 'package:she_mobile/features/robi/nlu_v4/clarification.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'package:flutter_test/flutter_test.dart';
import '../nlu_v4/fixtures.dart';

/// Capture #8 (2026-12-18 15:05–15:16, the PR #119 build): the answer
/// round the customer actually gave, the lists read alphabetically, and the
/// group command the executor silently dropped (that one is app-side —
/// see README-APPLY-AND-PR.md — the package side is pinned here so the port
/// cannot regress it).
void main() {
  final robi = RobiNluV4(capture5Home);

  group('1. `turn on sockets` (15:08:38) — the parse is correct', () {
    test('the package asks which socket (capture #13 contract)', () {
      // Capture #8: this row executed the 7-socket group (and the app
      // then dropped the executor call — the original bug). Capture #13
      // changed the contract: the customer asked for the bare class to
      // be a question — "when I say turn on light/socket I want it to
      // ask me which socket/light". `turn on all sockets` still
      // executes the group.
      final r = robi.parse('turn on sockets');
      expect(r.decision, Decision.clarify);
      expect(r.devices, hasLength(7));
      expect(r.spoken, contains('Which socket'));

      final all = robi.parse('turn on all sockets');
      expect(all.decision, Decision.execute);
      expect(all.action, VoiceAction.turnOnGroup);
      expect(all.devices, hasLength(7));
    });
  });

  group('2. the answer round survives real answers', () {
    ClarificationSession withLight4() {
      final s = ClarificationSession(home: capture5Home);
      s.ask(const PendingClarification(
        devices: ['Light 4'],
        action: VoiceAction.unknown,
        question: 'Light 4 — on or off?',
      ));
      return s;
    }

    test('`on on I said on` executes the pending turn-on (15:14:35)', () {
      final s = withLight4();
      final r = s.answer('on on I said on');
      expect(r!.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Light 4']);
      expect(s.isOpen, isFalse);
    });

    test('`I said on` and `just off, please` are answers too', () {
      expect(withLight4().answer('I said on')!.action, VoiceAction.turnOn);
      expect(withLight4().answer('just off')!.action, VoiceAction.turnOff);
    });

    test('`light one` names the missing instance and re-opens the class (15:14:22)', () {
      final s = withLight4();
      final r = s.answer('light one');
      expect(r!.decision, Decision.clarify);
      expect(r.spoken, contains("I don't have a Light 1"));
      expect(r.spoken,
          contains('Light 2, Light 3, Light 4, Light 5, Light 6, and 10 more'));
      // The round is NOT stuck on Light 4 anymore.
      expect(s.isOpen, isTrue);
      expect(s.pending!.devices, hasLength(15));
      expect(s.pending!.classWord, 'light');
    });

    test('`light three` retargets through the home, keeping the class', () {
      final s = withLight4();
      final r = s.answer('light three');
      expect(r!.decision, Decision.clarify);
      expect(r.spoken, 'Light 3 — on or off?');
      expect(s.pending!.devices, ['Light 3']);
    });

    test('`but I said light for` reaches Light 4 (15:13:34)', () {
      final s = withLight4();
      final r = s.answer('but I said light for');
      expect(r!.decision, Decision.clarify);
      expect(r.spoken, 'Light 4 — on or off?');
    });

    test('`light five on` executes in one step', () {
      final s = ClarificationSession(home: capture5Home);
      s.ask(PendingClarification(
        devices: capture5Home
            .where((d) => d.name.startsWith('Light'))
            .map((d) => d.name)
            .toList(),
        action: VoiceAction.unknown,
        question: 'Which light?',
        classWord: 'light',
      ));
      final r = s.answer('light five on');
      expect(r!.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Light 5']);
    });

    test('a question is a new topic, never an answer', () {
      expect(withLight4().answer("what's on"), isNull);
      expect(withLight4().answer('is socket two on'), isNull);
      expect(withLight4().answer('tell me my home status'), isNull);
    });

    test('noise still re-asks once, then gives up', () {
      final s = withLight4();
      expect(s.answer('nightfall'), isNotNull);
      expect(s.answer('nightfall'), isNull);
      expect(s.isOpen, isFalse);
    });
  });

  group('3. spoken lists read naturally, not alphabetically', () {
    test('the which-light preview (15:12:42)', () {
      final r = robi.parse('turn on light');
      expect(r.spoken,
          'Which light? Say "all lights" for every one, or one of '
          'Light 2, Light 3, Light 4, Light 5, Light 6, and 10 more.');
    });

    test('the status report lists numbers in number order (15:10:02)', () {
      final r = robi.parse('tell me my home status');
      expect(r.spoken, contains('24 are off: Bedroom light, Light 2, Light 3, '
          'Light 4, Light 5, Light 6, Light 7, Light 8, Light 9, Light 10, '
          'Light 11, Light 12, Light 13, Light 14, Light 15, Light 16, '
          'Socket 2, Socket 3, Socket 4, Socket 5, Socket 6, Socket 7, '
          'Socket 8 and Tv soket'));
      expect(r.spoken, isNot(contains('Light 10, Light 11, Light 12, Light '
          '13, Light 14, Light 15, Light 16, Light 2')));
    });

    test("the don't-have line previews naturally", () {
      final r = robi.parse('turn on light one');
      expect(r.decision, Decision.clarify);
      expect(r.spoken, contains("I don't have a Light 1"));
      expect(r.spoken,
          contains('Light 2, Light 3, Light 4, Light 5, Light 6, and 10 more'));
    });

    test('natural ordering puts 2 before 10', () {
      expect(naturalCompare('Light 2', 'Light 10'), lessThan(0));
      expect(
        sortedNatural(['Light 10', 'Light 2', 'Bedroom light', 'Light 3']),
        ['Bedroom light', 'Light 2', 'Light 3', 'Light 10'],
      );
      expect(naturalPreview(['Light 10', 'Light 2', 'Light 3'],
          max: 2), 'Light 2, Light 3, and 1 more');
    });
  });

  group('4. end to end through the assistant', () {
    RobiAssistant newAssistant() => RobiAssistant(home: capture5Home);

    test('the capture #8 chain ends in an answer, not a reject', () {
      final a = newAssistant();
      expect(a.handle('turn on light').command.decision, Decision.clarify);
      // The customer chooses a light the home does not have.
      final one = a.handle('light one');
      expect(one.spoken, contains("I don't have a Light 1"));
      expect(a.awaitingAnswer, isTrue);
      // The class question is open; a frustrated on/off with no target
      // re-asks instead of rejecting.
      final frustrated = a.handle('on on I said on');
      expect(frustrated.spoken, contains('Which light'));
    });

    test('a clean chain: which light -> light five on', () {
      final a = newAssistant();
      a.handle('turn on light');
      final done = a.handle('light five on');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Light 5']);
    });
  });
}
