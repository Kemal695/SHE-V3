/// Capture #16 (robi-capture-16.log, TECNO LE6, 2026-12-23 12:12–12:23)
/// replayed as tests — every row is a real utterance with the home
/// state the phone had (Socket 4, Socket 6, Socket 7 on; everything
/// else off).
///
/// The capture had TWO process generations:
///
/// * pid 3411 (12:13:25–12:17:01): the foreground app, the in-app mic
///   (12 tap-wakes — every wake had an APP_TOUCH hint before it), 17
///   utterances, and the SIGSEGV that killed it;
/// * pid 5967 (12:17:10–12:23:06): the restarted app, then background
///   headless KWS from 12:19:27 — 13 `kws matched`, 6 wake episodes,
///   every answer round killed by the double-start race.
library;

import 'package:she_mobile/features/robi/robi_assistant_v10.dart';
import 'package:flutter_test/flutter_test.dart';

/// The 24-device home exactly as the phone saw it (the status report
/// named every member): bedroom light, Light 2–16, Socket 2–8, Tv soket.
List<Device> captureHome() => [
      Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++) Device('Light $i', isOn: false),
      for (var i = 2; i <= 8; i++)
        Device('Socket $i', isOn: i == 4 || i == 6 || i == 7),
      Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh() => RobiAssistant(home: captureHome());

void main() {
  group('capture 16 — the state questions that answered "Done."', () {
    // 12:15:04.595 `heard="is Socket 3"` -> action=queryState
    // devices=[Socket 3] decision=execute, `stage: execute 0ms`,
    // spoken "Done." — five times in a row (12:15:04, 12:15:12,
    // 12:15:19, 12:15:27, 12:15:35). v8: a state question is a
    // question.
    test('"is Socket 3" answers the state, never "Done." (12:15:04)', () {
      final t = fresh().handle('is Socket 3');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.spoken, 'Socket 3 is off.');
      // And it must not pretend a switch happened.
      expect(t.command.decision, Decision.respond);
    });

    test('"is okay too on" (is socket two on, 12:15:12) answers honestly',
        () {
      final t = fresh().handle('is okay too on');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.spoken, 'Socket 2 is off.');
    });

    test('"is socket for" (is socket four on, 12:15:19)', () {
      expect(fresh().handle('is socket for').spoken, 'Socket 4 is on.');
    });

    test('"is socket6" via phonetics (12:15:27)', () {
      final t = fresh().handle('is socket6');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.spoken, 'Socket 6 is on.');
    });

    test('"is so cute six" via phonetics (12:15:35)', () {
      expect(fresh().handle('is so cute six').spoken, 'Socket 6 is on.');
    });

    test('no path may answer "Done." for a state question', () {
      final t = fresh().handle('is socket two on');
      expect(t.spoken, isNot('Done.'));
    });
  });

  group('capture 16 — the only executed command (12:15:57)', () {
    test('"he\'s so cute 6 off" turns Socket 6 off and says so', () {
      final a = fresh();
      final t = a.handle("he's so cute 6 off");
      expect(t.command.action, VoiceAction.turnOff);
      expect(t.command.devices, ['Socket 6']);
      expect(t.command.decision, Decision.execute);
      expect(t.spoken, 'Socket 6 off.');
    });

    test('after it, "is socket6" says off (local apply is truthful)', () {
      final a = fresh();
      a.handle("he's so cute 6 off");
      // The phone's report 4 minutes later still said Socket 6 was on
      // (speak-only execution — see the report). v8's local apply at
      // least keeps the assistant's OWN answers truthful.
      expect(a.handle('is socket6').spoken, 'Socket 6 is off.');
    });
  });

  group('capture 16 — the "it\'s okay to" family after a command', () {
    test('"it\'s okay to 7" answers about Socket 7, not Socket 2 (12:17:29)',
        () {
      // The alias carried `to` = TWO; the customer said SEVEN. The
      // trailing digit wins — AND capture #17 reclassifies the
      // no-verb `it's okay` family as the question "is socket seven
      // on?", so the state is answered, not asked back.
      final t = fresh().handle("it's okay to 7");
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 7']);
      expect(t.spoken, 'Socket 7 is on.');
    });

    test('pronoun resolution must not eat the "it" of "it\'s"', () {
      // After a power command, lastDevices=[Socket 6]; v7's
      // `\b(it)\b` matched the `it` of `it's` and rewrote the
      // utterance to the LAST device. Refused by the lookahead —
      // and capture #17 makes the no-verb form a question, so the
      // answer is the Socket 2 STATE.
      final a = fresh();
      a.handle("he's so cute 6 off");
      final t = a.handle("it's okay to");
      expect(t.command.action, VoiceAction.queryState);
      expect(t.command.devices, ['Socket 2']);
      expect(t.spoken, 'Socket 2 is off.');
    });

    test('"it\'s okay to own" answers the Socket 2 state (12:14:32)', () {
      // Capture #17: this is the customer's "is socket two on?" —
      // `own` is the recogniser's rendering of `on`, not a command
      // verb, so the question split applies.
      final t = fresh().handle("it's okay to own");
      expect(t.command.action, VoiceAction.queryState);
      expect(t.spoken, 'Socket 2 is off.');
    });
  });

  group('capture 16 — questions the customer asked (regression pins)', () {
    test('"tell me my home status" reports SHORT and precise (capture #17)',
        () {
      // The customer's words: "updating my home status is too long,
      // i want update me in short and precise way". The v7 line read
      // 21 off names; the v9 default names the on half, counts the
      // off half. `which are off` speaks the names on demand.
      final t = fresh().handle('tell me my home status');
      expect(t.command.action, VoiceAction.queryState);
      expect(t.spoken,
          'You have 24 devices. 3 are on: Socket 4, Socket 6 and Socket 7. '
          'The other 21 are off.');
      expect(fresh().handle('which are off').spoken,
          contains('bedroom light'));
    });

    test('"update my home status" is the refresh intent (12:20:31)', () {
      final t = fresh().handle('update my home status');
      expect(t.command.action, VoiceAction.refreshHome);
      expect(t.command.decision, Decision.execute);
    });

    test('bare "turn on light" asks which light (12:16:23)', () {
      expect(fresh().handle('turn on light').spoken,
          'Which light? Say "all lights" for every one, or one of '
          'Light 2 to Light 16.');
    });

    test('bare "turn on socket" asks which socket (12:16:37)', () {
      expect(fresh().handle('turn on socket').spoken,
          'Which socket? Say "all sockets" for every one, or one of '
          'Socket 2 to Socket 8.');
    });

    test('"socket seven" asks on or off (12:16:05)', () {
      expect(fresh().handle('socket seven').spoken, 'Socket 7 — on, off, or status?');
    });

    test('"is a light one on" gets the honest gap answer (12:22:46)', () {
      final t = fresh().handle('is a light one on');
      expect(t.spoken,
          "I don't have a Light 1. I have Light 2 to Light 16.");
    });

    test('"is socketry" asks which socket (12:14:47)', () {
      final t = fresh().handle('is socketry');
      expect(t.command.decision, Decision.clarify);
      expect(t.spoken, contains('Which one'));
    });

    test('"is circuitry off" recovers as the socket class (12:14:55)', () {
      // Capture #17 ("socket three" heard as "circuit three"):
      // soft-c keys `circuitry` to the socket skeleton, so the class
      // question replaces the old reject. Still never a toggle.
      final t = fresh().handle('is circuitry off');
      expect(t.command.decision, Decision.clarify);
      expect(t.command.devices.first, 'Socket 2');
      expect(t.spoken, contains('Did you mean the socket?'));
    });
  });

  group('capture 16 — the answer that lost its question (12:17:01)', () {
    test('a class clarify survives the follow-up window once', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      // `turn on socket` -> "Which socket?"
      final q = s.onUtterance('turn on socket');
      expect(q.spoken, contains('Which socket?'));
      s.onSpeechFinished(); // the question was spoken -> followUp
      // The 8 s window expires with NO answer. v7 ended the session
      // here; the pending question died; the customer's answer landed
      // as a fresh parse on Light 7.
      final r = s.onFollowUpTimeout();
      expect(r.phase, SiriPhase.followUp,
          reason: 'the question outranks the window');
      // The answer — "socket seven", heard as "flight 7" — now resolves
      // INSIDE the round: the pending class is sockets, ordinal 7.
      // v10: the round also carries the turn-on, so the answer
      // EXECUTES instead of re-asking "on or off?" (capture #17 obs 3).
      final a = s.onUtterance('flight 7');
      expect(a.spoken, 'Socket 7 on.');
      expect(a.execute, isTrue);
    });

    test('a second timeout with no answer finally ends', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      s.onUtterance('turn on socket');
      s.onSpeechFinished();
      s.onFollowUpTimeout(); // extension 1
      final r = s.onFollowUpTimeout(); // no more extensions
      expect(r.phase, SiriPhase.idle);
      expect(r.cues, [SiriCue.sessionEnd]);
    });
  });

  group('capture 16 — the wake ladder (pid 5967, background)', () {
    test('a killed capture is not a miss: sensitivity does not move', () {
      final p = WakePolicy();
      expect(p.sensitivity, 0.55);
      final d = p.onAttempt(WakeOutcome.killed);
      expect(p.sensitivity, 0.55, reason: 'an ownership race is not hearing');
      expect(d.restartAudioSession, isTrue, reason: 'the state IS broken');
      expect(d.reason, contains('ownership race'));
    });

    test('killed attempts are counted separately from misses', () {
      final log = WakeStatsLog();
      final p = WakePolicy(statsLog: log);
      p.onAttempt(WakeOutcome.killed);
      p.onAttempt(WakeOutcome.detected);
      final stats = log.stats;
      expect(stats.misses, 0);
      expect(stats.killed, 1);
      expect(stats.detected, 1);
      expect(log.toJson()['killed'], 1);
    });

    test('the ladder stays honest: real misses still climb', () {
      final p = WakePolicy();
      p.onAttempt(WakeOutcome.miss);
      expect(p.sensitivity, 0.65);
      p.onAttempt(WakeOutcome.killed);
      expect(p.sensitivity, 0.65, reason: 'killed does not raise it');
      p.onAttempt(WakeOutcome.miss);
      expect(p.sensitivity, 0.75);
    });
  });

  group('capture 16 — the siri prompt and answer-round cues', () {
    test('the silence prompt is speak-only (12:21:01.607)', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      final r = s.onSilence();
      expect(r.spoken, isNotNull);
      expect(r.cues, isEmpty,
          reason: 'listenStart made the app kill its own capture');
    });

    test('TTS-finished after a question emits awaitAnswer (v11 / capture #20)',
        () {
      // v11 reversed the v10 mute: the double-start race is now the
      // arbiter's job (a suppressed junior request never kills the live
      // capture), so the answer round ANNOUNCES itself with awaitAnswer
      // and the app opens CaptureOwner.answer on that cue. That fixed
      // capture #20's nine dead mics.
      final s = SiriSession(assistant: fresh());
      s.onWake();
      final q = s.onUtterance('turn on socket');
      expect(q.command!.decision, Decision.clarify);
      final r = s.onSpeechFinished();
      expect(r.phase, SiriPhase.followUp);
      expect(r.cues, [SiriCue.awaitAnswer]);
    });

    test('TTS-finished after a statement still re-opens the window', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      s.onUtterance('tell me my home status');
      final r = s.onSpeechFinished();
      expect(r.cues, [SiriCue.listenStart]);
    });
  });

  group('capture 16 — the notification budget', () {
    test('a burst of posts coalesces into one immediate + held rest', () {
      var now = DateTime(2026, 12, 23, 12, 18, 0);
      final b = NotificationBudget(now: () => now);
      expect(b.post().postNow, isTrue); // the burst's first goes at once
      now = now.add(const Duration(milliseconds: 50));
      expect(b.post().postNow, isFalse); // held
      now = now.add(const Duration(milliseconds: 100));
      expect(b.post().postNow, isFalse); // held
      expect(b.suppressed, 2);
      now = now.add(const Duration(milliseconds: 400));
      expect(b.flushDue(), isTrue);
    });

    test('a service restart resets the budget (the first post is free)', () {
      var now = DateTime(2026, 12, 23, 12, 18, 0);
      final b = NotificationBudget(now: () => now);
      b.post();
      now = now.add(const Duration(milliseconds: 10));
      b.reset(); // restart
      expect(b.post().postNow, isTrue,
          reason: 'startForeground after a restart must never be held');
    });
  });
}
