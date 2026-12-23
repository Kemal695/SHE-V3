/// Capture #17 — the customer's own observations, 2026-12-23, given
/// alongside `robi-capture-16.log` as the contract for v9.
///
/// The customer's words (verbatim, message order):
///
/// > "1, robi don't heard my command. after saying 'hey robi'
/// >    automatically say 'didn't hear you'
/// >  2, when i say socket 3 never ask me turn on of off
/// >  3, when i turn on light /socket never ask me which light or socket
/// >  4, most of the time the voce assistant translate 'is socket 2
/// >    on ?' into 'its ok two', 'socket three' into 'circuit three'
/// >  5, updating my home status is too long, i want update me in
/// >    short and precise way"
///
/// Observations 1-3 are fixed by the v8 layer (the capture #16
/// analysis) — the arbiter, the always-ask gate, the state answers.
/// This file pins them at the SESSION level and adds the two v9
/// layers: the phonetic/alias fixes for #4 and the short report #5.
library;

import 'package:she_mobile/features/robi/robi_assistant_v10.dart';
import 'package:flutter_test/flutter_test.dart';

/// The 24-device home exactly as the phone saw it in capture #16:
/// bedroom light, Light 2–16, Socket 2–8 (4, 6, 7 on), Tv soket.
List<Device> captureHome() => [
      Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++) Device('Light $i', isOn: false),
      for (var i = 2; i <= 8; i++)
        Device('Socket $i', isOn: i == 4 || i == 6 || i == 7),
      Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh() => RobiAssistant(home: captureHome());

void main() {
  group('observation 1 — "hey robi" then it acts like it heard nothing', () {
    // The capture #16 evidence: 12:20:10 "Go ahead." spoken and the
    // session went IDLE in the same second, 5 times — the double-start
    // race (the prompt's listenStart cue -> a second startListening ->
    // the loser's error path tore down the winner's capture). The v8
    // arbiter + speak-only prompt are the fix; these pins hold them.
    test('the wake prompt is speak-only — no cue that re-starts listening',
        () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      final r = s.onSilence();
      expect(r.spoken, isNotNull);
      expect(r.cues, isEmpty,
          reason: 'a listenStart cue here is what killed every '
              'post-wake capture in capture #16');
    });

    test('a second component cannot end the live capture (12:20:10)', () {
      final arb = CaptureArbiter();
      final wake = arb.request(CaptureOwner.wake);
      expect(wake.startPlatform, isTrue);
      // The prompt timer asks while the wake capture is live.
      final prompt = arb.promptSpeaksOnly();
      expect(prompt.grant, CaptureGrant.suppressed);
      // ... and must not be able to END it either.
      final end = arb.end(CaptureOwner.prompt);
      expect(end.grant, CaptureGrant.suppressed);
      expect(arb.isOpen, isTrue, reason: 'the wake capture survives');
    });

    test(
        'a junior partner starting while an answer round is open is suppressed',
        () {
      final arb = CaptureArbiter();
      arb.request(CaptureOwner.answer);
      final followUp = arb.request(CaptureOwner.followUp);
      expect(followUp.grant, CaptureGrant.suppressed,
          reason: 'capture #16 12:21:23: this shape killed the answer '
              'round 30 ms in');
      expect(arb.isOpen, isTrue);
    });
  });

  group('observation 2 — "socket 3" must ask on/off and SURVIVE', () {
    test('"socket three" fresh -> the on/off question', () {
      expect(fresh().handle('socket three').spoken, 'Socket 3 — on or off?');
    });

    test('the garbled "circuit three" -> the SAME question (was a reject)',
        () {
      // Observation 4 names this exact surface form. Soft-c keys
      // `circuit` to the socket skeleton.
      final t = fresh().handle('circuit three');
      expect(t.command.devices, ['Socket 3']);
      expect(t.spoken, 'Socket 3 — on or off?');
    });

    test('"circuit 7" -> Socket 7, never a reject (capture #16 12:17:19)',
        () {
      final t = fresh().handle('circuit 7');
      expect(t.command.devices, ['Socket 7']);
      expect(t.spoken, 'Socket 7 — on or off?');
    });

    test('the "93" answers keep the round alive (12:17:50-12:18:02)', () {
      // The customer answered three times, the recogniser emitted the
      // bare digits `93` (their "three"), and the round died on the
      // second miss. v9: the trailing digit of a bare multi-digit
      // token re-confirms the pending device.
      final a = fresh();
      a.handle('socket three');
      expect(a.handle('93').spoken, 'Socket 3 — on or off?');
      expect(a.handle('93').spoken, 'Socket 3 — on or off?',
          reason: 'the second garble must not kill the round');
      expect(a.handle('93').spoken, 'Socket 3 — on or off?',
          reason: 'nor the third (capture #16 had exactly three)');
      expect(a.awaitingAnswer, isTrue);
      // And the real answer still executes.
      final done = a.handle('on');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Socket 3']);
      expect(done.spoken, 'Socket 3 on.');
    });

    test('"97" in an open which-socket round EXECUTES (12:16:54)', () {
      // v10: the `turn on` the customer already said is carried by the
      // round — capture #17 16:18:12→16:18:19 proved the v9 drop: the
      // answer `socket 5` got "Socket 5 — on or off?" instead of the
      // turn-on. The garbled `97` now resolves to Socket 7 AND
      // executes the pending action.
      final a = fresh();
      a.handle('turn on socket'); // -> Which socket?
      final t = a.handle('97');
      expect(t.execute, isTrue);
      expect(t.command.action, VoiceAction.turnOn);
      expect(t.command.devices, ['Socket 7']);
      expect(t.spoken, 'Socket 7 on.');
    });

    test('a single-digit answer executes the carried action: "seven"', () {
      final a = fresh();
      a.handle('turn on socket');
      final t = a.handle('seven');
      expect(t.execute, isTrue);
      expect(t.command.devices, ['Socket 7']);
    });
  });

  group('observation 3 — bare class asks WHICH', () {
    test('"turn on light" asks which light, and the answer EXECUTES', () {
      final t = fresh().handle('turn on light');
      expect(t.command.decision, Decision.clarify);
      expect(t.spoken, 'Which light? Say "all lights" for every one, '
          'or one of Light 2 to Light 16.');
      // v10 (capture #17 16:18:12→19): the turn-on is carried — the
      // answer round executes instead of re-asking on/off.
      final a = fresh();
      a.handle('turn on light');
      final done = a.handle('light three');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Light 3']);
      expect(done.spoken, 'Light 3 on.');
    });

    test('"turn on socket" asks which socket', () {
      final t = fresh().handle('turn on socket');
      expect(t.command.decision, Decision.clarify);
      expect(t.spoken, 'Which socket? Say "all sockets" for every one, '
          'or one of Socket 2 to Socket 8.');
    });

    test('"all" still executes the group without asking', () {
      final t = fresh().handle('turn on all sockets');
      expect(t.command.action, VoiceAction.turnOnGroup);
      expect(t.command.decision, Decision.execute);
    });
  });

  group("observation 4 — the 'is socket 2 on?' garbles", () {
    // The customer's exact words: "'is socket 2 on ?' into
    // 'its ok two', 'socket three' into 'circuit three'".
    test('"its ok two" ANSWERS the state (was: on/off ask)', () {
      final t = fresh().handle('its ok two');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2']);
      expect(t.spoken, 'Socket 2 is off.');
    });

    test("'it's ok two' and 'is ok two' — the same family", () {
      expect(fresh().handle("it's ok two").spoken, 'Socket 2 is off.');
      expect(fresh().handle('is ok two').spoken, 'Socket 2 is off.');
    });

    test("the verb form is a QUESTION now: 'it's okay three on'", () {
      // RE-PINNED for v10. v9 kept `it's okay three on` as a command
      // (capture #1 row 3) on the theory that the trailing `on` was a
      // verb. Capture #17 settled it the other way, twice:
      // 16:18:54 `it's okay too on` EXECUTED turnOn(Socket 2) while
      // the customer asked "is socket 2 on?", and 16:21:46
      // `he's like three on` EXECUTED turnOn(Socket 3) for "is light
      // 3 on?" — wrong class and a question acted on. The trailing
      // on/own is part of the question; the real command
      // ("socket three on") transcribes cleanly (capture #17 heard
      // `socket 5`, `socket one` perfectly). PR #114's rule wins: a
      // question must never execute.
      final t = fresh().handle("it's okay three on");
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 3']);
      expect(t.spoken, 'Socket 3 is off.');
    });

    test("'circuitry'/'circuit three' resolve to the socket class", () {
      expect(fresh().handle('circuitry').command.decision, Decision.clarify);
      expect(fresh().handle('is circuitry off').command.devices.first,
          'Socket 2',
          reason: 'the phonetic layer recovers the class sound');
    });

    test("'suck it three' still resolves (the capture #16 surface form)",
        () {
      expect(fresh().handle('suck it three').command.devices, ['Socket 3']);
    });

    test("'suck it three' right after a command is NOT a pronoun", () {
      // The `it` of `suck it` is part of the socket SOUND. With
      // lastDevices=[Socket 6] from the previous command, v8 rewrote
      // it to `suck Socket 6 three` and lost the customer's "three".
      final a = fresh();
      a.handle("he's so cute 6 off"); // lastDevices = [Socket 6]
      final t = a.handle('suck it three');
      expect(t.command.devices, ['Socket 3'],
          reason: 'the garbled class sound wins over the pronoun');
      expect(t.spoken, 'Socket 3 — on or off?');
    });

    test("'turn it off' after a command is STILL a pronoun", () {
      final a = fresh();
      a.handle('turn on socket two');
      final t = a.handle('turn it off');
      expect(t.command.action, VoiceAction.turnOff);
      expect(t.command.devices, ['Socket 2']);
    });
  });

  group('observation 5 — short and precise status', () {
    test('the default report is one breath (24 devices)', () {
      final t = fresh().handle('tell me my home status');
      expect(t.spoken,
          'You have 24 devices. 3 are on: Socket 4, Socket 6 and Socket 7. '
          'The other 21 are off.');
      // Short: no off NAMES in the default line.
      expect(t.spoken, isNot(contains('bedroom light')));
      expect(t.spoken, isNot(contains('and 16 more')));
    });

    test('the refresh intent speaks the same short line', () {
      final a = fresh();
      a.syncHome([
        for (final d in captureHome())
          d.name == 'Socket 2' ? Device(d.name, isOn: true) : d,
      ]);
      // After the app refreshes providers and syncHome(fresh), the
      // spoken line is SHORT and FRESH.
      expect(a.statusReport(),
          'You have 24 devices. 4 are on: Socket 2, Socket 4, Socket 6 '
          'and Socket 7. The other 20 are off.');
    });

    test('"update my home status" stays the refresh intent', () {
      final t = fresh().handle('update my home status');
      expect(t.command.action, VoiceAction.refreshHome);
      expect(t.command.decision, Decision.execute);
    });

    test('"which are off" earns the capped off list on demand', () {
      final t = fresh().handle('which are off');
      expect(t.command.reportFilter, 'off');
      expect(t.spoken, contains('bedroom light'));
      expect(t.spoken, contains('and 16 more'),
          reason: 'an explicit request still caps its spoken list');
    });

    test('a uniform home gets the three-word report', () {
      final a = RobiAssistant(home: [
        for (final d in captureHome()) Device(d.name, isOn: true),
      ]);
      expect(a.handle('tell me my home status').spoken,
          'All 24 devices are on.');
    });

    test('a big on-half is capped in the default line too', () {
      // 9 of 10 on: the list caps at 5 + "and N more".
      final bigOn = RobiAssistant(home: [
        for (var i = 2; i <= 8; i++) Device('Socket $i', isOn: true),
        for (var i = 2; i <= 3; i++) Device('Light $i', isOn: true),
        Device('Tv soket', isOn: false),
      ]);
      final r = bigOn.handle('tell me my home status');
      expect(r.spoken,
          'You have 10 devices. 9 are on: Light 2, Light 3, Socket 2, '
          'Socket 3, Socket 4, and 4 more. The other 1 is off.');
    });

    test('the repeat window still applies to the short line', () {
      final a = fresh();
      a.handle('tell me my home status');
      final again = a.handle('tell me my home status');
      expect(again.spoken, 'Nothing has changed since I last checked.');
    });
  });

  group('observation 4/5 — the phonetic skeleton behind "circuit"', () {
    test('phoneticKey keys the soft c', () {
      expect(phoneticKey('circuit'), 'srkt');
      expect(phoneticKey('circuitry'), 'srktr');
      expect(phoneticKey('certain'), 'srtn');
      // Hard c is unchanged.
      expect(phoneticKey('socket'), 'skt');
      expect(phoneticKey('soket'), 'skt');
    });

    test('the socket skeleton covers the circuit forms', () {
      expect(subsequenceCoverage('skt', 'srkt'), 1.0);
    });
  });

  group('the question lists are short too (capture #16 12:18:09)', () {
    test('"light City" asks with a range, not 15 names', () {
      final t = fresh().handle('light City');
      expect(t.spoken, contains('Light 2 to Light 16'));
      expect(t.spoken, isNot(contains('Light 10, Light 11')));
    });

    test('"which socket" in the bare class question uses the range', () {
      final t = fresh().handle('socket');
      expect(t.spoken, contains('Socket 2 to Socket 8'));
    });

    test('mixed classes stay capped, never uncapped', () {
      // A near-misk on `soket` asks about the SOCKET class only, and
      // the socket range — not the whole home.
      final home = [
        Device('Fan', isOn: false),
        Device('Pump', isOn: false),
        Device('Tv soket', isOn: false),
        for (var i = 2; i <= 8; i++) Device('Socket $i', isOn: false),
      ];
      final t = RobiAssistant(home: home).handle('soket');
      expect(t.spoken, isNot(contains('Fan')));
      expect(t.spoken, isNot(contains('Pump')));
      expect(t.spoken, contains('Socket 2 to Socket 8'));
    });
  });
}
