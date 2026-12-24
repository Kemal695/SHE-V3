/// Capture #20 — the chains, replayed end to end (cap20_voice.txt,
/// 2026-12-24 13:06–13:13, 67 sessions on the deployed v10-derived
/// build).
///
/// The customer's verdict: *"still no change with conversational
/// command (socket two — turn on, off or status — turn on) never
/// work"*. The capture agrees, and it names the two breaks:
///
/// * 13:07:49.692 — "Light 2 — on, off, or status?" is spoken, then
///   NOTHING listens: no capture, no probe, no cue for 7.6 seconds
///   (the full-system log has zero recogniser rows in the window).
///   The customer's spoken answer died in a dead mic; ten clarify
///   prompts in the capture, nine dead mics. v11: the answer round
///   ANNOUNCES itself — [SiriCue.awaitAnswer] on speech-finish, and
///   the app opens `CaptureOwner.answer` on that cue.
/// * 13:12:17→13:12:31 — the ONE chain that finished, and only after
///   the customer re-woke twice: `light 9` → "Light 9 — on, off, or
///   status?" → (dead mic, re-wake) → re-ask → (re-wake) → `turn on
///   light` → "Light 9 on." The v10 answer-round guard read a bare
///   `turn on` as a NEW TOPIC and cleared the round; v11 passes bare
///   on/off answers through to the round.
/// * 13:08:34→13:08:41 — the which-one round that DID hear its
///   answer (`it's okay Siri off` → "Socket 3 off.") — pinned here so
///   the one working path never regresses.
library;

import 'package:she_mobile/features/robi/robi_assistant_v11.dart';
import 'package:flutter_test/flutter_test.dart';

/// The 24-device home exactly as the phone saw it in capture #20
/// (13:07:24: "All 24 devices are off.").
List<Device> capture20Home() => [
      Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++) Device('Light $i', isOn: false),
      for (var i = 2; i <= 8; i++) Device('Socket $i', isOn: false),
      Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh() => RobiAssistant(home: capture20Home());

void main() {
  group('the acceptance flow — `socket two` → `turn on`', () {
    test('the bare-device ask is the three-way question', () {
      final a = fresh();
      final ask = a.handle('socket two');
      expect(ask.command.decision, Decision.clarify);
      expect(ask.spoken, 'Socket 2 — on, off, or status?');
      expect(a.awaitingAnswer, isTrue);
    });

    test('the bare `turn on` answer EXECUTES (13:12:31, without the re-wakes)', () {
      final a = fresh();
      a.handle('socket two');
      final done = a.handle('turn on');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Socket 2']);
      expect(done.spoken, 'Socket 2 on.');
      expect(a.awaitingAnswer, isFalse);
    });

    test('`turn on light` answers the Light round (the deployed 13:12:31 row)', () {
      final a = fresh();
      a.handle('light 9');
      final done = a.handle('turn on light');
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOn);
      expect(done.command.devices, ['Light 9']);
      expect(done.spoken, 'Light 9 on.');
    });

    test('`turn on socket` during a Light round is a mind change', () {
      final a = fresh();
      a.handle('light 9');
      final t = a.handle('turn on socket');
      expect(t.spoken, contains('Which socket?'));
    });

    test('the `status` answer reports and completes the round', () {
      // c18 (capture #18) contract preserved: status is one of the two
      // accepted outcomes of `on, off, or status?` ("either turn on/off
      // or update the real time status"), so answering the state closes
      // the round rather than leaving it dangling.
      final a = fresh();
      a.handle('socket two');
      final t = a.handle('status');
      expect(t.execute, isFalse);
      expect(t.spoken, 'Socket 2 is off.');
      expect(a.awaitingAnswer, isFalse);
    });

    test('a full command during the round is still a new topic (cap17 pin)', () {
      final a = fresh();
      a.handle('socket two');
      final t = a.handle('turn on socket three');
      expect(t.execute, isTrue);
      expect(t.command.action, VoiceAction.turnOn);
      expect(t.command.devices, ['Socket 3']);
      expect(t.spoken, 'Socket 3 on.');
    });
  });

  group('the dead-mic fix — the answer round announces itself', () {
    test('speech-finish after a clarify cues awaitAnswer, not silence', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      final ask = s.onUtterance('socket two');
      expect(ask.spoken, 'Socket 2 — on, off, or status?');
      expect(s.assistant.awaitingAnswer, isTrue);

      // v10 returned NO cue here — the app's re-listen never fired,
      // and cap20's 13:07:49.692 dead mic was the result.
      final r = s.onSpeechFinished();
      expect(r.phase, SiriPhase.followUp);
      expect(r.cues, [SiriCue.awaitAnswer]);
    });

    test('speech-finish after a normal answer still cues listenStart', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      s.onUtterance('turn on socket 3');
      final r = s.onSpeechFinished();
      expect(r.cues, [SiriCue.listenStart]);
    });

    test('the whole flow runs without a re-wake: ask → cue → answer', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      s.onUtterance('socket two');
      s.onSpeechFinished(); // <- the app opens the answer capture here
      final done = s.onUtterance('turn on');
      expect(done.execute, isTrue);
      expect(done.spoken, 'Socket 2 on.');
      expect(s.assistant.awaitingAnswer, isFalse);
    });

    test('the window extends while an answer is awaited, once per round', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      s.onUtterance('socket two');
      s.onSpeechFinished();
      final first = s.onFollowUpTimeout();
      expect(first.phase, SiriPhase.followUp);
      final second = s.onFollowUpTimeout();
      expect(second.phase, SiriPhase.idle);
    });

    test('a NEW question re-arms the extension (v10 budgeted one per session)', () {
      final s = SiriSession(assistant: fresh());
      s.onWake();
      // Round one: ask, extend, answer.
      s.onUtterance('socket two');
      s.onSpeechFinished();
      expect(s.onFollowUpTimeout().phase, SiriPhase.followUp);
      s.onUtterance('turn on');
      s.onSpeechFinished();
      // Round two in the same session: the extension budget is fresh.
      s.onUtterance('light three');
      s.onSpeechFinished();
      expect(s.onFollowUpTimeout().phase, SiriPhase.followUp,
          reason: 'capture #20: a long conversation asks several '
              'rounds; the second round must not hit a spent budget');
    });
  });

  group('the 13:12:17→31 chain — `light 9`, twice', () {
    test('a garbled re-ask keeps the round, then the answer executes', () {
      final a = fresh();
      expect(a.handle('light 9').spoken, 'Light 9 — on, off, or status?');
      // 13:12:24: the customer repeated the device (heard `lifetime`);
      // the round re-asks instead of dying.
      final reask = a.handle('lifetime');
      expect(reask.command.decision, Decision.clarify);
      expect(reask.spoken, 'Light 9 — on, off, or status?');
      expect(a.awaitingAnswer, isTrue);
      // 13:12:31: `turn on light` — now without the two re-wakes.
      final done = a.handle('turn on light');
      expect(done.execute, isTrue);
      expect(done.command.devices, ['Light 9']);
      expect(done.spoken, 'Light 9 on.');
    });
  });

  group('the 13:08:34→41 chain — the which-one round that worked', () {
    test('the garbled answer resolves to the pending class (pinned)', () {
      final a = fresh();
      // 13:08:34: `is Circuit City off` ("is socket three off")
      // asked which socket.
      final ask = a.handle('is Circuit City off');
      expect(ask.command.decision, Decision.clarify);
      expect(ask.spoken,
          'Did you mean the socket? Which one — Socket 2 to Socket 8?');
      // 13:08:41: `it's okay Siri off` — "socket three off" — resolved.
      final done = a.handle("it's okay Siri off");
      expect(done.execute, isTrue);
      expect(done.command.action, VoiceAction.turnOff);
      expect(done.command.devices, ['Socket 3']);
      expect(done.spoken, 'Socket 3 off.');
    });

    test("`he's okay three off` resolves too (13:09:17 and 13:09:54)", () {
      final a = fresh();
      a.handle('turn on socket');
      final done = a.handle("he's okay three off");
      expect(done.execute, isTrue);
      expect(done.command.devices, ['Socket 3']);
      expect(done.command.action, VoiceAction.turnOff,
          reason: 'the customer\'s on/off word overrides the carried '
              'turn-on — cap17 pin, still true');
    });
  });

  group('the 13:08:10 mis-execution — a question never executes', () {
    test("`tell me we suck it is on` does NOT turn Light 2 on", () {
      final a = fresh();
      // 13:07:49→13:08:10: with a Light-2 round open, the customer
      // asked "tell me, is socket three on?"; the deployed build
      // EXECUTED turnOn(Light 2) — twice. The question guard must
      // answer the question and keep the round.
      a.handle('socket two');
      final t = a.handle('tell me we suck it is on');
      expect(t.execute, isFalse,
          reason: 'a question must never switch a device (PR #114)');
      // c18 (capture #18): `_ask` sets lastDevices to the pending
      // device, so a question about the pending device answers its state
      // and closes the round — one of the two accepted outcomes.
      expect(t.spoken, 'Socket 2 is off.');
      expect(a.awaitingAnswer, isFalse);
    });
  });
}
