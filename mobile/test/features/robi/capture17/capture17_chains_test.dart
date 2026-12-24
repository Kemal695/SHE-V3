/// Capture #17 — the CHAINS, replayed end to end (cap17_voice.txt,
/// 2026-12-23 16:15–16:22, 38 sessions on the v9 build).
///
/// The customer's verdict after reading the first analysis: *"both 2
/// and 3 is not working properly"*. Correct — the asks fired, the
/// CONVERSATIONS did not finish. This file pins each broken chain to
/// its fixed behaviour, row by row:
///
/// * 16:18:12→16:18:19 — `turn on socket` → "Which socket?" →
///   `socket 5` → the app asked "Socket 5 — on, off, or status?" (the turn-on
///   was dropped). v10: the action is carried; the answer executes.
/// * 16:17:36→16:17:44 — `so get three` → "Socket 3 — on, off, or status?" →
///   the answer round died on the first garble. v10: bare `on` still
///   closes it.
/// * 16:21:38→16:21:46 — "Did you mean the socket?" → `he's like
///   three on` ("is light 3 on?") → EXECUTED turnOn(Socket 3), wrong
///   class and a question acted on. v10: the question is answered.
/// * 16:18:51 — `it's okay too on` ("is socket 2 on?") → EXECUTED
///   turnOn(Socket 2). v10: the state is answered.
/// * 16:20:57 — `is nice to` → hard reject. v10: queryState Socket 2.
/// * 16:19:41 — `no it's okay too isn't on not on` (state dispute) →
///   re-asked on/off. v10: the state is re-read and answered.
/// * 16:16:45 — the reject hint is SHORT (the customer's ask #5).
library;

import 'package:she_mobile/features/robi/robi_assistant_v10.dart';
import 'package:flutter_test/flutter_test.dart';

/// The 24-device home exactly as the phone saw it in capture #17
/// (16:17:08: "All 24 devices are off."; 16:17:22: "Socket 5 is on."
/// was the assistant's local view after the earlier turn-on — the
/// fixture starts all-off and tests apply state as the chains do).
List<Device> capture17Home() => [
      Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++) Device('Light $i', isOn: false),
      for (var i = 2; i <= 8; i++) Device('Socket $i', isOn: false),
      Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh() => RobiAssistant(home: capture17Home());

void main() {
  group('chain 16:18:12 — `turn on socket` → `socket 5` EXECUTES (obs 3)', () {
    test('the turn-on survives the which-socket question', () {
      final a = fresh();
      final ask = a.handle('turn on socket');
      expect(ask.spoken,
          'Which socket? Say "all sockets" for every one, '
          'or one of Socket 2 to Socket 8.');
      expect(a.awaitingAnswer, isTrue);

      // v9 answered "Socket 5 — on, off, or status?" here — the action the
      // customer already said was dropped. v10 executes it.
      final done = a.handle('socket 5');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Socket 5']);
      expect(done.spoken, 'Socket 5 on.');
      expect(a.awaitingAnswer, isFalse);
    });

    test('same chain for lights: `turn on light` → `light three`', () {
      final a = fresh();
      a.handle('turn on light');
      final done = a.handle('light three');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Light 3']);
      expect(done.spoken, 'Light 3 on.');
    });

    test('the customer can still change their mind: `socket five off`', () {
      final a = fresh();
      a.handle('turn on socket');
      final done = a.handle('socket five off');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOff,
          reason: 'the on/off word in the answer overrides the pending '
              'turn-on — the last spoken word wins');
      expect(done.command.devices, ['Socket 5']);
    });

    test('a garbled answer keeps the round, then the number executes', () {
      final a = fresh();
      a.handle('turn on socket');
      // capture #17 16:18:25: the answer arrived as `socketful`. The
      // round stays open (the carried turn-on survives) and re-asks;
      // the capture's next answers were `socket for`, `socket one` —
      // a clean number or name still completes the chain.
      final t = a.handle('socketful');
      expect(t.command.decision, Decision.clarify);
      expect(t.spoken, contains('Which socket?'));
      expect(a.awaitingAnswer, isTrue);
      final done = a.handle('five');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Socket 5']);
    });
  });

  group('chain 16:17:36 — `socket three` → `on` (obs 2)', () {
    test('the on/off round completes on a bare answer', () {
      final a = fresh();
      expect(a.handle('so get three').spoken, 'Socket 3 — on, off, or status?');
      final done = a.handle('on');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Socket 3']);
      expect(done.spoken, 'Socket 3 on.');
    });

    test('`socket for` → Socket 4 → `on` (16:18:31)', () {
      final a = fresh();
      expect(a.handle('socket for').spoken, 'Socket 4 — on, off, or status?');
      final done = a.handle('on');
      expect(done.command.devices, ['Socket 4']);
      expect(done.command.action, VoiceAction.turnOn);
    });

    test('`socket one` gap answer, then the real device (16:18:35)', () {
      final a = fresh();
      a.handle('turn on socket'); // pending: turn-on + which socket
      expect(a.handle('socket one').spoken,
          "I don't have a Socket 1. I have Socket 2 to Socket 8.");
      // The turn-on SURVIVED the gap answer — v10 carries the action.
      final done = a.handle('socket two');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Socket 2']);
      expect(done.spoken, 'Socket 2 on.');
    });
  });

  group('the 16:21:46 misfire — a question is never a command', () {
    test('`he\'s like three on` = "is light 3 on?" — answered, not executed',
        () {
      // Chain: "Did you mean the socket? Which one — Socket 2 to
      // Socket 8?" pending, the customer asks about LIGHT 3.
      final a = fresh();
      a.handle('circuitry'); // -> "Did you mean the socket? Which one…"
      final t = a.handle("he's like three on");
      expect(t.execute, isFalse,
          reason: 'capture #17 executed turnOn(Socket 3) for this exact '
              'row — wrong class AND a question acted on');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Light 3']);
      expect(t.spoken, 'Light 3 is off.');
    });

    test('`it\'s okay too on` with a round open — answered (16:18:54)', () {
      final a = fresh();
      a.handle('socket two'); // -> "Socket 2 — on, off, or status?"
      final t = a.handle("it's okay too on");
      expect(t.execute, isFalse,
          reason: 'capture #17 16:18:54 executed turnOn(Socket 2) while '
              'the customer asked "is socket 2 on?"');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2']);
      expect(t.spoken, 'Socket 2 is off.');
      // c18 (capture #18): a question about the PENDING device is the
      // STATUS option of `on, off, or status?` — answering the state
      // COMPLETES the round (the customer's "either turn on/off or
      // update the real time status"). A later bare `on` is a new
      // utterance, not a stale answer — it does not toggle anything.
      expect(a.awaitingAnswer, isFalse);
      final done = a.handle('on');
      expect(done.execute, isFalse);
    });

    test('a second interjection retires the round quietly', () {
      final a = fresh();
      a.handle('socket two');
      a.handle("it's okay too on"); // interjection 1 — round open
      a.handle("he's okay to own"); // interjection 2 — round retires
      expect(a.awaitingAnswer, isFalse);
      // And a later bare `on` is just a short utterance, not a stale
      // answer — it does not toggle anything.
      final t = a.handle('on');
      expect(t.execute, isFalse);
    });

    test('the clean question works as itself: `is socket two on`', () {
      final a = fresh();
      final t = a.handle('is socket two on');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2']);
      expect(t.spoken, 'Socket 2 is off.');
    });
  });

  group('the remaining capture #17 surfaces', () {
    test('`is nice to` — was a hard reject (16:20:57)', () {
      final t = fresh().handle('is nice to');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2']);
      expect(t.spoken, 'Socket 2 is off.');
    });

    test('`his life too on` — was "Did you mean the light?" (16:21:04)', () {
      final t = fresh().handle('his life too on');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Light 2']);
      expect(t.spoken, 'Light 2 is off.');
    });

    test('`it\'s okay to five` still answers (16:17:22 pin)', () {
      final t = fresh().handle("it's okay to five");
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 5']);
    });

    test('`it\'s okay three` still answers (16:17:44 pin)', () {
      final t = fresh().handle("it's okay three");
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 3']);
      expect(t.spoken, 'Socket 3 is off.');
    });

    test('the doubled question 16:19:07 `it\'s okay it\'s okay to own`', () {
      final t = fresh().handle("it's okay it's okay to own");
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2']);
    });

    test('the state dispute 16:19:41 is re-read, not re-asked', () {
      final a = fresh();
      a.handle('socket two'); // open the round the customer disputes
      final t = a.handle("no it's okay too isn't on not on");
      expect(t.execute, isFalse);
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2']);
      expect(t.spoken, 'Socket 2 is off.');
    });

    test('`is that too on` (16:21:23) and `is the lights to own` (16:21:29)',
        () {
      expect(fresh().handle('is that too on').command.devices, ['Socket 2']);
      expect(fresh().handle('is the lights to own').command.devices,
          ['Light 2']);
    });
  });

  group('the reject hint is short (obs 5, 16:16:45)', () {
    test('"update my" — one line, one example', () {
      final t = fresh().handle('update my');
      expect(t.command.decision, Decision.reject);
      expect(t.spoken,
          "I heard 'update my' but didn't understand it. "
          "Try 'turn on socket two'.");
    });

    test('the second reject in a session is the plain line', () {
      final a = fresh();
      a.handle('update my');
      expect(a.handle('xyzzy plugh').spoken,
          "I heard 'xyzzy plugh' but didn't understand it.");
    });
  });

  group('the bias phrases (the ASR-side root fix)', () {
    test('questions come first — the zero-for-38 family', () {
      final names = [
        for (var i = 2; i <= 8; i++) 'Socket $i',
        for (var i = 2; i <= 16; i++) 'Light $i',
      ];
      // v11 raised the default budget to 512 (the deployed app already
      // runs 518); pass the v10 48 budget explicitly to pin the original
      // priority ordering.
      final phrases = robiBiasPhrases(deviceNames: names, max: 48);
      expect(phrases.length, 48);
      expect(phrases.first, 'is socket two on',
          reason: 'the question form has top priority');
      expect(phrases, contains('is light three on'));
      expect(phrases, contains('is socket eight on'));
      // Round answers are inside the budget.
      expect(phrases, contains('on'));
      expect(phrases, contains('off'));
      expect(phrases, contains('socket five'));
      // Status makes it; commands only get leftover budget.
      expect(phrases, contains("what's on"));
      expect(phrases, contains('update my home status'));
    });

    test('whole-name devices get their own forms', () {
      final phrases = robiBiasPhrases(
          deviceNames: ['bedroom light', 'Socket 2']);
      expect(phrases, contains('is bedroom light on'));
      expect(phrases, contains('turn on bedroom light'));
    });

    test('the list is deduplicated and capped', () {
      final phrases =
          robiBiasPhrases(deviceNames: ['Socket 2', 'Socket 2'], max: 48);
      expect(phrases.length, phrases.toSet().length);
      expect(phrases.length, lessThanOrEqualTo(48));
    });
  });

  group('regression pins — things that already worked', () {
    test('"socket 5" fresh still asks on/off (16:18:19 shape)', () {
      final t = fresh().handle('socket 5');
      expect(t.command.decision, Decision.clarify);
      expect(t.spoken, 'Socket 5 — on, off, or status?');
    });

    test('"turn on all sockets" still executes without asking', () {
      final t = fresh().handle('turn on all sockets');
      expect(t.command.action, VoiceAction.turnOnGroup);
      expect(t.command.decision, Decision.execute);
    });

    test('"turn on socket two" — the clean command — still executes', () {
      final t = fresh().handle('turn on socket two');
      expect(t.command.action, VoiceAction.turnOn);
      expect(t.command.devices, ['Socket 2']);
      expect(t.spoken, 'Socket 2 on.');
    });

    test('"socket two off" in the follow-up window executes (16:20:32)', () {
      final a = fresh();
      a.handle('turn on socket two');
      final t = a.handle('socket two off');
      expect(t.execute, isTrue);
      expect(t.command.action, VoiceAction.turnOff);
      expect(t.command.devices, ['Socket 2']);
    });

    test('the short status line is unchanged (16:16:54 pin)', () {
      expect(fresh().handle('updates my home status').spoken,
          'All 24 devices are off.');
    });
  });
}
