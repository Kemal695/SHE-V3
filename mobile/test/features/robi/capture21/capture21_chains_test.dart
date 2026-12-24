/// Capture #21 — the chains, replayed end to end (cap21_voice.txt,
/// 2026-12-24 16:26–16:35, 51 sessions on the deployed build).
///
/// The customer's verdict: *"when I say light/socket 1, 2, 3… never
/// asks me turn on, off or update the status and executes my
/// command"*. The capture is kinder than the complaint — the deployed
/// build DOES ask (16:28:34 "Light 15 — on, off, or status?") and the
/// answer-capture now exists in headless mode ("listening for the
/// answer", CaptureOwner.answer) — but the CHAIN never completes:
///
/// * 16:28:34→41 — `light 15` asks the three-way question, and the
///   answer `on light 15` comes back GLUED as `online 15`. The
///   clarification layer re-asked instead of resolving, and the only
///   way through was the full command again at 16:28:47.
/// * 16:29:31 — `turn off light 15 in the light 7` (`and the` heard
///   as `in the`) executed [Light 7] ONLY: Light 15 was silently
///   dropped.
/// * 16:34:12 — a Which-light round, answered `Nightfall`
///   (`light four` in one word), re-asked and the customer gave up
///   ("Never mind — ask me again any time").
///
/// The working rows are pinned too — `socket for`/`socket seven`
/// (16:32–16:33), the which-socket question wording, the 16:30:45
/// state question — so v11 never drops what the deployed build
/// already does right.
library;

import 'package:she_mobile/features/robi/robi_assistant_v11.dart';
import 'package:flutter_test/flutter_test.dart';

/// The 24-device home exactly as the phone saw it in capture #21
/// (16:27:41: "You have 24 devices…").
List<Device> capture21Home({Set<String> on = const {}}) => [
      const Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++)
        Device('Light $i', isOn: on.contains('Light $i')),
      for (var i = 2; i <= 8; i++)
        Device('Socket $i', isOn: on.contains('Socket $i')),
      const Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh({Set<String> on = const {}}) =>
    RobiAssistant(home: capture21Home(on: on));

void main() {
  group('the 16:28 chain — the big complaint: ask, then EXECUTE', () {
    test('`light 15` asks the three-way question', () {
      final a = fresh(on: {'Light 15'});
      final ask = a.handle('light 15');
      expect(ask.command.decision, Decision.clarify);
      expect(ask.spoken, 'Light 15 — on, off, or status?');
      expect(a.awaitingAnswer, isTrue);
    });

    test('the glued answer `online 15` executes — no re-wake, no re-ask', () {
      final a = fresh(on: {'Light 15'});
      a.handle('light 15');
      final done = a.handle('online 15');
      // The answer path confirms the CHOICE (capture #20 13:08:41:
      // "Socket 3 off." on an already-off socket) — only the DIRECT
      // command path says "already on" (16:27:19).
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Light 15']);
      expect(done.spoken, 'Light 15 on.');
      expect(a.awaitingAnswer, isFalse);
    });

    test('the clean and half-glued forms execute too', () {
      for (final form in ['on light 15', 'on line 15', 'online fifteen']) {
        final a = fresh(); // Light 15 OFF: a real switch happens.
        a.handle('light 15');
        final done = a.handle(form);
        expect(done.execute, isTrue, reason: '"$form" must execute');
        expect(done.command.action, VoiceAction.turnOn);
        expect(done.command.devices, ['Light 15']);
        expect(done.spoken, 'Light 15 on.');
      }
    });

    test('speech-finish after the question cues awaitAnswer (the 16:28:34 dead mic)', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      s.onUtterance('light 15');
      // The deployed build's cue here was listenEnd — nothing
      // listened until the customer re-woke (16:28:34.64).
      final r = s.onSpeechFinished();
      expect(r.cues, [SiriCue.awaitAnswer]);
      // And the whole chain runs without a re-wake:
      final done = s.onUtterance('online 15');
      expect(done.execute, isTrue);
      expect(done.command!.devices, ['Light 15']);
    });
  });

  group('the 16:29:31 chain — the glued list connector', () {
    test('`turn off light 15 in the light 7` switches BOTH', () {
      final a = fresh(on: {'Light 15'});
      final t = a.handle('turn off light 15 in the light 7');
      // The deployed build executed [Light 7] only — Light 15 was
      // silently dropped.
      expect(t.execute, isTrue);
      expect(t.command.action, VoiceAction.turnOff);
      expect(t.command.devices, ['Light 15', 'Light 7']);
      expect(t.spoken, 'Light 15 and Light 7 off.');
    });

    test('the clean `and the` and the bare `in` forms too', () {
      final a = fresh();
      final t = a.handle('turn on light 15 in light 7');
      expect(t.command.devices, ['Light 15', 'Light 7']);
      expect(t.spoken, 'Light 15 and Light 7 on.');
    });

    test('a non-device after `in` still ends the list (no room names here)', () {
      final a = fresh();
      final t = a.handle('turn on light 15 in the kitchen');
      expect(t.execute, isTrue);
      expect(t.command.devices, ['Light 15'],
          reason: 'the kitchen is not a device; the list ends at the light');
    });
  });

  group('the 16:34 chain — `Nightfall` answers the Which-light round', () {
    test('`turn on light` asks, `Nightfall` executes', () {
      final a = fresh();
      final ask = a.handle('turn on light');
      expect(ask.command.decision, Decision.clarify);
      expect(
          ask.spoken,
          'Which light? Say "all lights" for every one, '
          'or one of Light 2 to Light 16.');
      expect(ask.command.action, VoiceAction.turnOn,
          reason: 'capture #17: the action survives the question');
      final done = a.handle('Nightfall');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Light 4']);
      expect(done.spoken, 'Light 4 on.');
    });

    test('the plainer forms resolve the same member', () {
      for (final form in ['night four', 'light four', 'four']) {
        final a = fresh();
        a.handle('turn on light');
        final done = a.handle(form);
        expect(done.execute, isTrue, reason: '"$form" must execute');
        expect(done.command.devices, ['Light 4']);
      }
    });
  });

  group('16:32–16:33 — the which-socket rows the deployed build got right', () {
    test('`turn on socket` asks the deployed wording', () {
      final a = fresh();
      final ask = a.handle('turn on socket');
      expect(ask.command.decision, Decision.clarify);
      expect(
          ask.spoken,
          'Which socket? Say "all sockets" for every one, '
          'or one of Socket 2 to Socket 8.');
    });

    test('`socket for` / `socket seven` execute (deployed rows)', () {
      final a = fresh();
      a.handle('turn on socket');
      final four = a.handle('socket for');
      expect(four.execute, isTrue);
      expect(four.command.devices, ['Socket 4']);
      expect(four.spoken, 'Socket 4 on.');

      final b = fresh();
      b.handle('turn on socket');
      final seven = b.handle('socket seven');
      expect(seven.execute, isTrue);
      expect(seven.command.devices, ['Socket 7']);
      expect(seven.spoken, 'Socket 7 on.');
    });

    test("`it's okay for` — a choice in question clothing — executes", () {
      final a = fresh();
      a.handle('turn on socket');
      final done = a.handle("it's okay for");
      // The deployed build executed "Socket 4 on." with the round
      // open (16:33:41); v11 pins that as the contract.
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Socket 4']);
      expect(done.spoken, 'Socket 4 on.');
    });
  });

  group('16:30:45 — the state question with no round open', () {
    test("`it's okay three` answers the state, never executes", () {
      final a = fresh();
      final t = a.handle("it's okay three");
      expect(t.execute, isFalse);
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 3']);
      expect(t.spoken, 'Socket 3 is off.');
    });
  });

  group('the guard rails still hold (cap17 + cap20 pins, re-proven)', () {
    test("`he's like three on` during a socket round is still a question", () {
      final a = fresh();
      a.handle('turn on socket');
      final t = a.handle("he's like three on");
      expect(t.execute, isFalse,
          reason: 'a wrong-class state question never executes');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Light 3']);
      expect(a.awaitingAnswer, isTrue,
          reason: 'the interjection costs a miss; the round survives');
    });

    test("`tell me we suck it is on` during a Light round never executes", () {
      final a = fresh();
      a.handle('light 2');
      final t = a.handle('tell me we suck it is on');
      expect(t.execute, isFalse);
      // c18 contract (re-pinned, capture #18 18:23:20): a state question
      // about the PENDING device is the STATUS option of
      // `on, off, or status?` — it answers the state and COMPLETES the
      // round ("either turn on/off or update the real time status").
      // The package lineage kept the round open here; our c18 base
      // closes it, pinned by capture18/capture20.
      expect(a.awaitingAnswer, isFalse);
    });
  });

  group('the parity rows — multi-device and gap answers (16:26)', () {
    test('`turn on light three and four` switches both', () {
      final a = fresh();
      final t = a.handle('turn on light three and four');
      expect(t.execute, isTrue);
      expect(t.command.devices, ['Light 3', 'Light 4']);
      expect(t.spoken, 'Light 3 and Light 4 on.');
    });

    test('`turn on light three and light four` (class repeated) too', () {
      final a = fresh();
      final t = a.handle('turn on light three and light four');
      expect(t.command.devices, ['Light 3', 'Light 4']);
    });

    test('`turn on light 15 and 7` (elided) — the 16:29:23 row', () {
      final a = fresh();
      final t = a.handle('turn on light 15 and 7');
      expect(t.command.devices, ['Light 15', 'Light 7']);
      expect(t.spoken, 'Light 15 and Light 7 on.');
    });

    test('`turn on lights 60` names the gap — the 16:26:57 row', () {
      final a = fresh();
      final t = a.handle('turn on lights 60');
      expect(t.command.decision, Decision.clarify);
      expect(t.spoken, "I don't have a Lights 60. I have Light 2 to Light 16.");
    });

    test('`update my device status` reports — the 16:27:41 row', () {
      final a = fresh(on: {
        'Light 3',
        'Light 4',
        'Light 15',
        'Light 16',
        'Socket 2',
        'Tv soket',
      });
      final t = a.handle('update my device status');
      expect(t.command.decision, Decision.execute);
      expect(t.command.action, VoiceAction.refreshHome);
      expect(t.spoken, contains('24 devices'));
    });
  });
}
