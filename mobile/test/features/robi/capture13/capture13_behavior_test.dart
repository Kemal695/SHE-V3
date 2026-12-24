/// Capture #13 (2026-12-19 15:55–16:05, robi-capture-13.log, TECNO LE6,
/// the v6 build running as `et.she.v3.she_mobile`): the customer's own
/// words, pinned as tests.
///
///   "i want update my home/my devices status, when i say turn on
///    light/socket i want ask me which socket/light, when i say
///    light/socket one i want ask me turn on or off"
///
/// Plus the two errors the capture itself recorded that the customer
/// did not have words for: `turn on all device` (twice — both fell to
/// phonetic noise) and the recogniser lifecycle races (pinned in
/// test/asr/asr_session_test.dart, not here).
library;

import 'package:she_mobile/features/robi/assistant/robi_assistant.dart';
import 'package:she_mobile/features/robi/nlu_v4/clarification.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'package:she_mobile/features/robi/siri/siri_session.dart';
import 'package:flutter_test/flutter_test.dart';
import '../nlu_v4/fixtures.dart';

void main() {
  final robi = RobiNluV4(capture5Home);

  group('ask #1 — "turn on light/socket" asks me which socket/light', () {
    for (final heard in ['turn on socket', 'turn on sockets', 'turn off socket',
      'turn on light', 'turn off lights']) {
      test('"$heard" -> the which-question, never a silent group toggle',
          () {
        final r = robi.parse(heard);
        expect(r.decision, Decision.clarify, reason: heard);
        expect(r.spoken, contains('Which '), reason: heard);
      });
    }

    test('`turn on all sockets` still executes the whole class', () {
      final r = robi.parse('turn on all sockets');
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOnGroup);
      // capture #24: the whole class includes `Tv soket` (8, not 7).
      expect(r.devices, hasLength(8));
      expect(r.devices, contains('Tv soket'));
    });

    test('a class with exactly one member executes — asking "which one?" '
        'about one device would be noise', () {
      final one = [
        const Device('Socket 2', isOn: false),
        const Device('Tv soket', isOn: true),
      ];
      final r = RobiNluV4(one).parse('turn off tv');
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOffGroup);
      expect(r.devices, ['Tv soket']);
    });
  });

  group('ask #2 — "light/socket one" asks me turn on or off', () {
    test('`socket two` -> "Socket 2 — on, off, or status?" (capture 16:01:59)', () {
      final r = robi.parse('socket two');
      expect(r.decision, Decision.clarify);
      expect(r.devices, ['Socket 2']);
      expect(r.spoken, 'Socket 2 — on, off, or status?');
    });

    test('`light five` -> "Light 5 — on, off, or status?"', () {
      final r = robi.parse('light five');
      expect(r.decision, Decision.clarify);
      expect(r.spoken, 'Light 5 — on, off, or status?');
    });

    test('the answer `on` executes — the round the capture kept losing',
        () {
      final a = RobiAssistant(home: capture5Home);
      final q = a.handle('socket two');
      expect(q.spoken, 'Socket 2 — on, off, or status?');
      final on = a.handle('on');
      expect(on.execute, isTrue);
      expect(on.command.action, VoiceAction.turnOn);
      expect(on.command.devices, ['Socket 2']);
    });

    test('`socket one` on the 24-device home: this home HAS no Socket 1 — '
        'the honest answer names the gap (capture #8 behaviour, kept)', () {
      final r = robi.parse('socket one');
      expect(r.decision, Decision.clarify);
      expect(r.spoken, contains("I don't have a Socket 1"));
    });
  });

  group('ask #3 — "update my home/my devices status" refreshes', () {
    for (final heard in [
      'update my home status',
      'update my devices',
      'update my device status',
      'refresh my home',
      'refresh my devices',
      'sync my devices',
      'can you update my devices',
    ]) {
      test('"$heard" -> refreshHome, execute', () {
        final r = robi.parse(heard);
        expect(r.action, VoiceAction.refreshHome, reason: heard);
        expect(r.decision, Decision.execute, reason: heard);
        expect(r.layer, 'status', reason: heard);
        expect(r.spoken, contains('24 devices'), reason: heard);
      });
    }

    test('a complaint about the status stays a complaint (capture #7, kept)',
        () {
      final r = robi.parse('update my home status correctly');
      expect(r.action, VoiceAction.queryState);
      expect(r.layer, 'complaint');
      expect(r.decision, Decision.respond);
    });

    test('the app contract: refresh -> syncHome -> speak the FRESH line',
        () {
      final a = RobiAssistant(home: capture5Home);
      final turn = a.handle('update my home status');
      expect(turn.execute, isTrue);
      expect(turn.command.action, VoiceAction.refreshHome);
      // turn.spoken is the pre-refresh line; the app refreshes its
      // providers, syncs, and speaks THIS instead:
      a.syncHome(withState(capture5Home, 'Socket 2', isOn: true));
      expect(a.statusReport(), contains('1 is on: Socket 2'));
    });

    test('a refresh is never swallowed by the 30 s repeat window', () {
      final a = RobiAssistant(home: capture5Home);
      a.handle('tell me my home status'); // arms the repeat window
      final second = a.handle('update my home status');
      expect(second.spoken, isNot(contains('Nothing has changed')));
      expect(second.spoken, contains('24 devices'));
    });

    test('a plain report right after a refresh CAN repeat-suppress', () {
      final a = RobiAssistant(home: capture5Home);
      a.handle('tell me my home status');
      a.handle('update my home status');
      final again = a.handle('tell me my home status');
      expect(again.spoken, 'Nothing has changed since I last checked.');
    });
  });

  group('the capture\'s own gap — `turn on all device` (16:04:34, 16:04:46)',
      () {
    for (final heard in [
      'turn on all device',
      'turn on all devices',
      'turn off all devices',
      'turn everything off',
      'turn everything on',
      'switch all the devices on',
    ]) {
      test('"$heard" -> the confirmation question, never a silent mass '
          'toggle', () {
        final r = robi.parse(heard);
        expect(r.decision, Decision.clarify, reason: heard);
        expect(r.spoken, contains('are you sure?'), reason: heard);
      });
    }

    test('"tell me all device status" stays a report, not a toggle', () {
      final r = robi.parse('tell me all device status');
      expect(r.action, VoiceAction.queryState);
      expect(r.decision, Decision.execute);
      expect(r.layer, 'status');
    });

    test('`yes` executes the confirmed whole-home toggle', () {
      final a = RobiAssistant(home: capture5Home);
      final q = a.handle('turn on all device');
      expect(q.spoken, 'Turn on all 24 devices — are you sure?');
      final yes = a.handle('yes');
      expect(yes.execute, isTrue);
      expect(yes.command.action, VoiceAction.turnOnGroup);
      expect(yes.command.devices, hasLength(24));
      // Applied locally: the next report is truthful at once —
      // capture #17: the uniform home gets the three-word report.
      expect(a.statusReport(), 'All 24 devices are on.');
    });

    test('`no` cancels — never a turn-off (the on/off words must not '
        'leak into a confirmation answer)', () {
      final a = RobiAssistant(home: capture5Home);
      a.handle('turn off all device');
      final no = a.handle('no');
      expect(no.execute, isFalse);
      expect(no.command.decision, Decision.respond);
      expect(no.spoken, 'Cancelled.');
      expect(a.statusReport(), 'All 24 devices are off.');
    });

    test('the pending group confirmation survives `yes please`', () {
      final s = ClarificationSession(home: capture5Home)
        ..ask(PendingClarification(
          devices: ['Socket 2', 'Socket 3'],
          action: VoiceAction.turnOnGroup,
          question: 'Turn on 2 devices — are you sure?',
        ));
      final r = s.answer('yes please');
      expect(r!.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOnGroup);
    });
  });

  group('the capture\'s accent rows keep working (the "okay" alias family)',
      () {
    // 15:58:45 — "turn off light three" heard perfectly.
    test('"turn off light three" -> turnOff Light 3', () {
      final r = robi.parse('turn off light three');
      expect(r.action, VoiceAction.turnOff);
      expect(r.devices, ['Light 3']);
    });

    // 16:03:45 — "socket four" heard as "it's okay for". Capture
    // #17 reclassifies the no-verb `it's okay` family as the
    // question "is socket four on?" — the state is answered.
    test('"it\'s okay for" -> the Socket 4 state question', () {
      final r = robi.parse("it's okay for");
      expect(r.action, VoiceAction.queryState);
      expect(r.decision, Decision.execute);
      expect(r.devices, ['Socket 4']);
      // The assistant layer speaks: "Socket 4 is off." (capture5Home)
      expect(r.spoken, isNull);
    });

    // 16:05:00 — "is socket two on" heard as "is it okay to on".
    test('"is it okay to on" -> the Socket 2 state question', () {
      final r = robi.parse('is it okay to on');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 2']);
    });

    // 16:00:49 — "is socket two on" heard as "it's okay too on".
    // RE-PINNED v10: capture #17 16:18:54 proved this surface is a
    // QUESTION — the same transcript EXECUTED turnOn(Socket 2) while
    // the customer asked "is socket 2 on?". The trailing `on` belongs
    // to the question; the command form ("socket two on") transcribes
    // cleanly (capture #17 heard `socket 5`, `socket one` perfectly).
    test('"it\'s okay too on" -> the Socket 2 state question', () {
      final r = robi.parse("it's okay too on");
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 2']);
    });
  });

  group('mic discipline — SiriReaction.micOwner (the HAL contention fix)',
      () {
    late SiriSession s;
    setUp(() {
      s = SiriSession(assistant: RobiAssistant(home: capture5Home));
    });

    test('idle reaction hands the mic back to the wake spotter', () {
      final r = s.onEnd();
      expect(r.micOwner, MicOwner.wake);
      expect(r.toJson()['mic'], 'wake');
    });

    test('every active phase owns the mic for the recogniser — the wake '
        'spotter must be PAUSED (capture #13 ran the KWS through live '
        'sessions: createCaptureHandler NULL x37, AudioRecord -38 x3)',
        () {
      final wake = s.onWake();
      expect(wake.micOwner, MicOwner.recognizer);

      final said = s.onUtterance('turn on socket two');
      expect(said.micOwner, MicOwner.recognizer); // speaking, barge-in mic

      final follow = s.onSpeechFinished();
      expect(follow.micOwner, MicOwner.recognizer); // follow-up window

      final end = s.onFollowUpTimeout();
      expect(end.micOwner, MicOwner.wake);
    });

    test('the JSONL row carries the mic owner for the next capture', () {
      s.onWake();
      expect(s.onUtterance('turn on socket two').toJson()['mic'],
          'recognizer');
    });
  });
}
