/// Capture #18 (robi-capture-18.log + cap18_voice.txt, 2026-12-23
/// 18:22–18:26, 30 sessions) replayed as the two conversations the
/// customer asked for, in their own words:
///
/// 1. "when I say socket 4 I want it to ask me turn on/off or do you
///    want know the status then must execute my command either turn
///    on/off or update the real time status"
/// 2. "if I say turn off light/socket I want it to ask me which
///    device"
///
/// The capture's proof rows (all failed in the deployed app):
///   18:23:13 `he is socket for`   -> `Socket 4 — on, off, or status?`    asked
///   18:23:20 `it's okay for phone`-> `Socket 4 is off.`         round died
///   18:25:02 `84`                 -> `I heard '84' but didn't
///                                    understand it.`            rejected
///   18:24:28 `okay 7`             -> `Light 7 on.`              executed
///   18:26:07 `turn on lights`     -> `Which light? ...`         looped
library;

import 'package:she_mobile/features/robi/robi_assistant_v8.dart';
import 'package:flutter_test/flutter_test.dart';

/// The capture #18 home: the status report named 24 devices with
/// Socket 2 and Socket 5 on (18:23:26).
List<Device> capture18Home() => [
      Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++) Device('Light $i', isOn: false),
      for (var i = 2; i <= 8; i++)
        Device('Socket $i', isOn: i == 2 || i == 5),
      Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh() => RobiAssistant(home: capture18Home());

void main() {
  group('flow 1 — "socket 4" asks on/off/status, then EXECUTES', () {
    test('the question offers all three options (18:23:13)', () {
      final a = fresh();
      final q = a.handle('socket four');
      expect(q.spoken, 'Socket 4 — on, off, or status?');
      expect(a.awaitingAnswer, isTrue);
    });

    test('`on` executes — the round the capture never completed', () {
      final a = fresh();
      a.handle('socket four');
      final on = a.handle('on');
      expect(on.execute, isTrue);
      expect(on.command.action, VoiceAction.turnOn);
      expect(on.command.devices, ['Socket 4']);
      expect(on.spoken, 'Socket 4 on.');
      expect(a.awaitingAnswer, isFalse);
    });

    test('`off` executes turnOff', () {
      final a = fresh();
      a.handle('socket four');
      final off = a.handle('off');
      expect(off.command.action, VoiceAction.turnOff);
      expect(off.command.devices, ['Socket 4']);
    });

    test('`turn on` — the bare verb is the answer, not a dead end '
        '(18:23:55 said `turn on` and got "didn\'t understand it")', () {
      final a = fresh();
      a.handle('socket four');
      final on = a.handle('turn on');
      expect(on.execute, isTrue);
      expect(on.command.action, VoiceAction.turnOn);
      expect(on.command.devices, ['Socket 4']);
    });

    test('`status` answers the state from the live home', () {
      final a = fresh();
      a.handle('socket four');
      final status = a.handle('status');
      expect(status.command.action, VoiceAction.queryState);
      expect(status.spoken, 'Socket 4 is off.');
      expect(status.execute, isFalse);
      expect(a.awaitingAnswer, isFalse);
    });

    test('`is it on` — the pronoun question is the status answer', () {
      final a = fresh();
      a.handle('socket four');
      final r = a.handle('is it on');
      expect(r.spoken, 'Socket 4 is off.');
      expect(a.awaitingAnswer, isFalse);
    });

    test('the accent query about the PENDING device closes the round '
        '(18:23:20: `it\'s okay for phone` answered the state but left '
        'the round dangling)', () {
      final a = fresh();
      a.handle('socket four');
      final r = a.handle("it's okay for phone");
      // The state answer is spoken — one of the customer's two
      // accepted outcomes — and the round is CLOSED, not dropped.
      expect(r.spoken, 'Socket 4 is off.');
      expect(a.awaitingAnswer, isFalse);
    });

    test('a question about ANOTHER device is an interjection (answered, '
        'round survives one miss)', () {
      // v11 (capture #20 13:08:10): a question mid-round is answered
      // but costs a miss rather than killing the round — the bare
      // answer still completes it. The second interjection retires it.
      final a = fresh();
      a.handle('socket four');
      final r = a.handle('is socket two on');
      expect(r.command.action, VoiceAction.queryState);
      expect(r.spoken, 'Socket 2 is on.');
      expect(a.awaitingAnswer, isTrue);
      expect(a.handle('is socket two on').command.decision, isNot(Decision.clarify));
    });

    test('a garbled answer re-asks — never rejects (18:25:02: `84` '
        'got "I heard \'84\' but didn\'t understand it.")', () {
      final a = fresh();
      a.handle('socket four');
      final garbled = a.handle('84');
      expect(garbled.command.decision, Decision.clarify);
      expect(garbled.spoken, 'Socket 4 — on, off, or status?');
      expect(a.awaitingAnswer, isTrue);
      // The second garble ends the round WITH the three ways to say
      // it — not with an error line.
      final giveUp = a.handle('84');
      expect(giveUp.command.decision, Decision.respond);
      expect(giveUp.spoken, contains("'Socket 4 on'"));
      expect(a.awaitingAnswer, isFalse);
    });

    test('the live refresh contract: status answers track syncHome',
        () {
      final a = fresh();
      a.handle('socket four');
      a.handle('on'); // Socket 4 on, applied locally
      a.handle('socket two');
      final r = a.handle('status');
      expect(r.spoken, 'Socket 2 is on.');
      // After a live refresh the app re-derives the line:
      a.syncHome(capture18Home());
      expect(a.deviceStateLine(['Socket 4']), 'Socket 4 is off.');
    });
  });

  group('flow 2 — "turn on light" asks which, then EXECUTES', () {
    test('the question (18:24:02)', () {
      final a = fresh();
      final q = a.handle('turn on light');
      // v9 range-list win preserved (capture #17 "short and precise"):
      // a numbered class is spoken as "Light 2 to Light 16", not a
      // 5-name teaser with "and 10 more".
      expect(q.spoken,
          'Which light? Say "all lights" for every one, or one of '
          'Light 2 to Light 16.');
      expect(a.awaitingAnswer, isTrue);
    });

    test('`seven` executes — the clean number answer', () {
      final a = fresh();
      a.handle('turn on light');
      final r = a.handle('seven');
      expect(r.execute, isTrue);
      expect(r.command.action, VoiceAction.turnOn);
      expect(r.command.devices, ['Light 7']);
      expect(r.spoken, 'Light 7 on.');
    });

    test('`okay 7` executes — the accent number answer (18:24:28, the '
        'capture\'s ONE completed round)', () {
      final a = fresh();
      a.handle('turn on light');
      final r = a.handle('okay 7');
      expect(r.command.action, VoiceAction.turnOn);
      expect(r.command.devices, ['Light 7']);
    });

    test('`light five` answers with the device', () {
      final a = fresh();
      a.handle('turn on light');
      final r = a.handle('light five');
      expect(r.command.action, VoiceAction.turnOn);
      expect(r.command.devices, ['Light 5']);
    });

    test('`it\'s okay too` answers the SOCKET round with Socket 2 '
        '(18:23:46 answered a status question instead)', () {
      final a = fresh();
      a.handle('turn on socket');
      final r = a.handle("it's okay too");
      expect(r.command.action, VoiceAction.turnOn);
      expect(r.command.devices, ['Socket 2']);
    });

    test('the class round with an unknown action chains to '
        'on/off/status (18:23:42 -> 18:23:46 died as a status answer)',
        () {
      final a = fresh();
      a.handle('socket'); // bare class -> which one?
      final r = a.handle("it's okay too");
      expect(r.command.decision, Decision.clarify);
      expect(r.spoken, 'Socket 2 — on, off, or status?');
      final on = a.handle('on');
      expect(on.command.action, VoiceAction.turnOn);
      expect(on.command.devices, ['Socket 2']);
    });

    test('a repeated PLURAL command means the whole class — the '
        '18:26:01 -> 18:26:07 loop ends', () {
      final a = fresh();
      a.handle('turn on light');
      final r = a.handle('turn on lights');
      expect(r.execute, isTrue);
      expect(r.command.action, VoiceAction.turnOnGroup);
      expect(r.command.devices, hasLength(15));
    });

    test('`all lights` executes the group', () {
      final a = fresh();
      a.handle('turn on light');
      final r = a.handle('all lights');
      expect(r.command.action, VoiceAction.turnOnGroup);
      // capture #24: `all` includes the named light too (16, not 15).
      expect(r.command.devices, hasLength(16));
    });

    test('`light one` names the gap (18:24:48, kept)', () {
      final a = fresh();
      a.handle('turn on light');
      final r = a.handle('light one');
      expect(r.spoken, contains("I don't have a Light 1"));
    });
  });

  group('the bare verb round — `turn on` alone (18:23:55)', () {
    test('asks for the class, then chains to the device', () {
      final a = fresh();
      final q = a.handle('turn on');
      expect(q.spoken,
          "Turn on what? Say 'lights' or 'sockets', or a device like "
          'socket two.');
      final cls = a.handle('socket');
      expect(cls.spoken, startsWith('Which socket?'));
      // The action (`turn on`) was remembered: the pick executes.
      final pick = a.handle('socket five');
      expect(pick.command.action, VoiceAction.turnOn);
      expect(pick.command.devices, ['Socket 5']);
      expect(pick.spoken, 'Socket 5 on.');
    });

    test('`lights` (plural) turns on every light directly', () {
      final a = fresh();
      a.handle('turn on');
      final r = a.handle('lights');
      expect(r.command.action, VoiceAction.turnOnGroup);
      expect(r.command.devices, hasLength(15));
    });
  });

  group('the capture\'s queries still answer (the progress the '
      'customer validated)', () {
    for (final (heard, line) in [
      ("it's okay to own", 'Socket 2 is on.'),
      ("it's okay to", 'Socket 2 is on.'),
      ("it's okay too", 'Socket 2 is on.'),
      ("it's okay at 5:00", 'Socket 5 is on.'),
      ("it's okay for phone", 'Socket 4 is off.'),
      ("it's okay three", 'Socket 3 is off.'),
      ("it's okay for", 'Socket 4 is off.'),
      ('he is socket for', 'Socket 4 — on, off, or status?'),
    ]) {
      test('"$heard" -> "$line"', () {
        expect(fresh().handle(heard).spoken, line);
      });
    }
  });

  group('status answers are LIVE — the round reads the home it holds',
      () {
    test('after `on` executes, `status` says on (16:21:46 vs 16:21:53 '
        'in capture #17: the answer said off 7 s after a turn-on)', () {
      final a = fresh();
      a.handle('socket three');
      a.handle('on');
      final r = a.handle('is socket three on');
      expect(r.spoken, 'Socket 3 is on.');
    });
  });
}
