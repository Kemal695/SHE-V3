import 'package:she_mobile/features/robi/assistant/robi_assistant.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/siri/persona.dart';
import 'package:she_mobile/features/robi/siri/siri_session.dart';
import 'package:she_mobile/features/robi/siri/sound_cues.dart';
import 'package:flutter_test/flutter_test.dart';
import '../nlu_v4/fixtures.dart';

/// The Siri session — the full interaction machine: wake ladder,
/// one-shot wake-word commands, the follow-up window, enders,
/// barge-in, persona and follow-up reports, with the v5 assistant
/// underneath, unchanged.
void main() {
  var now = DateTime(2026, 12, 18, 13, 30);

  SiriSession newSession(
      {List<Device>? home, RobiPersona? persona, Duration? window}) {
    now = DateTime(2026, 12, 18, 13, 30);
    return SiriSession(
      assistant: RobiAssistant(home: home ?? capture5Home, now: () => now),
      persona: persona ?? RobiPersona(randomSeed: 3),
      now: () => now,
      followUpWindow: window ?? const Duration(seconds: 8),
    );
  }

  group('the wake ladder', () {
    test('wake from idle: chime, listening, nothing spoken', () {
      final s = newSession();
      final r = s.onWake();
      expect(r.phase, SiriPhase.listening);
      expect(r.cues, [SiriCue.wakeChime]);
      expect(r.spoken, isNull);
      expect(r.listen, isTrue);
      expect(s.phase, SiriPhase.listening);
    });

    test('first silence gets one Yes? prompt, second ends silently', () {
      final s = newSession();
      s.onWake();
      final first = s.onSilence();
      expect(first.phase, SiriPhase.listening);
      // v8 (capture #16, 12:21:01.607): the prompt is SPEAK-ONLY. The
      // v7 cue set carried `listenStart`, the app answered it with a
      // second `startListening` on the live capture, and the refused
      // start's teardown killed the capture — every `wake: miss` of
      // the background session was this, not a hearing fault.
      expect(first.cues, isEmpty);
      expect(first.spoken, isNotNull); // the yesPrompt pool
      expect(newSession().persona.pools[PersonaIntent.yesPrompt]!
              .contains(first.spoken),
          isTrue);

      final second = s.onSilence();
      expect(second.phase, SiriPhase.idle);
      expect(second.cues, [SiriCue.sessionEnd]);
      expect(second.spoken, isNull);
      expect(s.phase, SiriPhase.idle);
    });

    test('an empty transcript behaves like silence', () {
      final s = newSession();
      s.onWake();
      final r = s.onUtterance('   ');
      expect(r.spoken, isNotNull);
      expect(r.phase, SiriPhase.listening);
      expect(r.cues, isEmpty); // v8: the prompt never re-starts listening
    });

    test('wake-only utterance prompts once, then ends', () {
      final s = newSession();
      s.onWake();
      final a = s.onUtterance('hey robi');
      expect(a.spoken, isNotNull);
      expect(a.phase, SiriPhase.listening);

      final b = s.onUtterance('hey robi');
      expect(b.phase, SiriPhase.idle);
      expect(b.cues, [SiriCue.sessionEnd]);
      expect(b.spoken, isNull);
    });

    test('`hey robi` said from idle IS the wake', () {
      final s = newSession();
      final r = s.onUtterance('hey robi');
      expect(r.phase, SiriPhase.listening);
      expect(r.cues, [SiriCue.wakeChime]);
      expect(r.spoken, isNull);
      expect(s.phase, SiriPhase.listening);
    });

    test('wake while Robi is speaking barges in', () {
      final s = newSession();
      s.onUtterance('turn on socket two'); // -> speaking
      expect(s.phase, SiriPhase.speaking);
      final r = s.onWake();
      expect(r.cues, [SiriCue.speechCancelled, SiriCue.wakeChime]);
      expect(r.phase, SiriPhase.listening);
    });

    test('silence while idle is a no-op', () {
      final s = newSession();
      final r = s.onSilence();
      expect(r.phase, SiriPhase.idle);
      expect(r.cues, isEmpty);
    });
  });

  group('one-shot wake-word commands', () {
    test('`hey robi turn on socket two` executes without a second wake', () {
      final s = newSession();
      final r = s.onUtterance('hey robi, turn on socket two');
      expect(r.cues, [SiriCue.wakeChime, SiriCue.listenEnd]);
      expect(r.execute, isTrue);
      expect(r.command!.action, VoiceAction.turnOn);
      expect(r.command!.devices, ['Socket 2']);
      expect(r.spoken, 'Socket 2 on.');
      expect(r.heard, 'turn on socket two');
      expect(r.phase, SiriPhase.speaking);
    });

    test('accent alias one-shot: `hey ruby turn off the bedroom light`', () {
      // Bedroom light must be ON, or v5 idempotency rightly answers
      // `already off` instead of executing.
      final s = newSession(
          home: withState(capture5Home, 'Bedroom light', isOn: true));
      final r = s.onUtterance('hey ruby turn off the bedroom light');
      expect(r.execute, isTrue);
      expect(r.command!.action, VoiceAction.turnOff);
      expect(r.command!.devices, ['Bedroom light']);
      expect(r.spoken, 'Bedroom light off.');
    });

    test('joined alias one-shot: `row bee what is on`', () {
      final s = newSession();
      final r = s.onUtterance('row bee what is on');
      expect(r.spoken, 'Nothing is on.');
      expect(r.command!.action, VoiceAction.queryState);
    });

    test('a wake word mid-window does not re-chime', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onUtterance('robi turn off socket two');
      expect(r.cues, [SiriCue.listenEnd]); // no wakeChime mid-session
      expect(r.execute, isTrue);
      expect(r.command!.action, VoiceAction.turnOff);
    });

    test('a push-to-talk transcript from idle is handled (no wake word)', () {
      final s = newSession();
      final r = s.onUtterance('turn on socket two');
      expect(r.execute, isTrue);
      expect(r.cues, [SiriCue.listenEnd]);
      expect(r.spoken, 'Socket 2 on.');
    });
  });

  group('the follow-up window', () {
    test('opens after the answer finishes, with a listen tone', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      final r = s.onSpeechFinished();
      expect(r.phase, SiriPhase.followUp);
      expect(r.cues, [SiriCue.listenStart]);
      expect(r.listen, isTrue);
      expect(s.followUpActive, isTrue);
      expect(s.windowExpiresAt, now.add(const Duration(seconds: 8)));
    });

    test('a follow-up command needs no wake word: `turn it off`', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onUtterance('turn it off');
      expect(r.execute, isTrue);
      expect(r.command!.action, VoiceAction.turnOff);
      expect(r.command!.devices, ['Socket 2']);
    });

    test('the window re-arms after every answer', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final first = s.windowExpiresAt;

      now = now.add(const Duration(seconds: 3));
      s.onUtterance('turn it off');
      s.onSpeechFinished();
      final second = s.windowExpiresAt;

      expect(second!.isAfter(first!), isTrue);
    });

    test('timeout ends the session silently', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onFollowUpTimeout();
      expect(r.phase, SiriPhase.idle);
      expect(r.cues, [SiriCue.sessionEnd]);
      expect(s.phase, SiriPhase.idle);
      expect(s.windowExpiresAt, isNull);
    });

    test('silence during the window ends it too', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onSilence();
      expect(r.phase, SiriPhase.idle);
    });

    test('onEnd closes everything (app backgrounded)', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onEnd();
      expect(r.cues, [SiriCue.sessionEnd]);
      expect(s.phase, SiriPhase.idle);
    });

    test('the capture #7 clarification chain survives composition', () {
      final s = newSession();
      s.onWake();
      final a = s.onUtterance('socket');
      expect(a.command!.decision, Decision.clarify);
      expect(a.spoken, contains('Socket'));
      s.onSpeechFinished();

      final b = s.onUtterance('socket two');
      expect(b.command!.decision, Decision.clarify);
      expect(b.spoken, 'Socket 2 — on, off, or status?');
      s.onSpeechFinished();

      final c = s.onUtterance('on');
      expect(c.execute, isTrue);
      expect(c.command!.action, VoiceAction.turnOn);
      expect(c.command!.devices, ['Socket 2']);
      expect(c.spoken, 'Socket 2 on.');
      expect(c.command!.layer, 'clarification');
    });
  });

  group('enders', () {
    test('`stop` in the window ends silently', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onUtterance('stop');
      expect(r.phase, SiriPhase.idle);
      expect(r.cues, [SiriCue.sessionEnd]);
      expect(r.spoken, isNull);
      expect(s.phase, SiriPhase.idle);
    });

    test("`that's all` ends silently too", () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onUtterance("that's all");
      expect(r.phase, SiriPhase.idle);
      expect(r.spoken, isNull);
    });

    test('`thank you` answers, then ends after the line', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onUtterance('thank you');
      expect(r.phase, SiriPhase.speaking);
      expect(r.endAfterSpeech, isTrue);
      expect(
          s.persona.pools[PersonaIntent.thanks]!.contains(r.spoken), isTrue);

      final done = s.onSpeechFinished();
      expect(done.phase, SiriPhase.idle);
      expect(done.cues, [SiriCue.sessionEnd]);
    });

    test('`bye` says goodbye and ends', () {
      final s = newSession();
      s.onWake();
      s.onUtterance('bye');
      // 'bye' from listening is also an ender
      expect(s.phase, SiriPhase.speaking);
    });

    test('`good night` speaks and never changes a device', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final onBefore =
          s.assistant.home.where((d) => d.isOn).map((d) => d.name).toList();
      expect(onBefore, ['Socket 2']);

      final r = s.onUtterance('good night');
      expect(r.endAfterSpeech, isTrue);
      expect(
          s.persona.pools[PersonaIntent.goodNight]!.contains(r.spoken),
          isTrue);
      expect(r.command, isNull); // nothing to execute
      expect(s.onSpeechFinished().phase, SiriPhase.idle);

      // A greeting never mass-toggles: the same one device, still on.
      final onAfter =
          s.assistant.home.where((d) => d.isOn).map((d) => d.name).toList();
      expect(onAfter, ['Socket 2']);
    });

    test('`never mind` cancels an open clarification round', () {
      final s = newSession();
      s.onWake();
      s.onUtterance('socket');
      expect(s.assistant.awaitingAnswer, isTrue);
      final r = s.onUtterance('never mind');
      expect(r.spoken, 'Never mind.');
      expect(s.assistant.awaitingAnswer, isFalse);
      // The round is gone: 'on' no longer executes.
      s.onSpeechFinished();
      final after = s.onUtterance('on');
      expect(after.execute, isFalse);
    });
  });

  group('persona', () {
    test('a bare `hello` is answered with a time-aware greeting', () {
      final s = newSession(); // 13:30 -> afternoon
      s.onWake();
      final r = s.onUtterance('hello');
      expect(r.layer, 'persona');
      expect(s.persona.pools[PersonaIntent.goodAfternoon]!
              .contains(r.spoken),
          isTrue);
      expect(r.execute, isFalse);
    });

    test('the greeting tracks the clock', () {
      SiriSession at(int hour) {
        now = DateTime(2026, 12, 18, hour, 0);
        return SiriSession(
          assistant: RobiAssistant(home: capture5Home, now: () => now),
          persona: RobiPersona(randomSeed: 3),
          now: () => now,
        );
      }

      expect(at(8).onUtterance('hello').layer, 'persona');
      expect(at(8).persona.pools[PersonaIntent.goodMorning],
          contains(at(8).onUtterance('hello').spoken));

      final evening = at(18);
      evening.onWake();
      expect(evening.persona.pools[PersonaIntent.goodEvening],
          contains(evening.onUtterance('hello').spoken));

      final night = at(23);
      night.onWake();
      expect(night.persona.pools[PersonaIntent.greeting],
          contains(night.onUtterance('hello').spoken));
    });

    test('`good morning` mirrors the customer, whatever the clock', () {
      final s = newSession(); // 13:30 afternoon
      s.onWake();
      final r = s.onUtterance('good morning');
      expect(s.persona.pools[PersonaIntent.goodMorning]!.contains(r.spoken),
          isTrue);
    });

    test('identity, jokes, presence — pool lines, one shot each', () {
      final s = newSession();
      s.onWake();
      final who = s.onUtterance('who are you');
      expect(s.persona.pools[PersonaIntent.whoAreYou]!.contains(who.spoken),
          isTrue);

      s.onSpeechFinished();
      final maker = s.onUtterance('who made you');
      expect(
          s.persona.pools[PersonaIntent.whoMadeYou]!.contains(maker.spoken),
          isTrue);

      s.onSpeechFinished();
      final joke = s.onUtterance('tell me a joke');
      expect(s.persona.pools[PersonaIntent.joke]!.contains(joke.spoken),
          isTrue);

      s.onSpeechFinished();
      final canDo = s.onUtterance('what can you do');
      expect(s.persona.pools[PersonaIntent.whatCanYouDo]!
          .contains(canDo.spoken), isTrue);

      s.onSpeechFinished();
      final there = s.onUtterance('are you there');
      expect(
          s.persona.pools[PersonaIntent.areYouThere]!.contains(there.spoken),
          isTrue);
    });

    test('`make me laugh` is a joke, even though `make` is a verb', () {
      final s = newSession();
      s.onWake();
      final r = s.onUtterance('make me laugh');
      expect(r.layer, 'persona');
      expect(s.persona.pools[PersonaIntent.joke]!.contains(r.spoken),
          isTrue);
    });

    test('persona never eats a command: `turn on the light` clarifies', () {
      final s = newSession();
      s.onWake();
      final r = s.onUtterance('turn on the light');
      expect(r.layer, isNot('persona'));
      expect(r.command!.decision, Decision.clarify);
      expect(r.spoken, contains('Which light'));
    });

    test('persona after a one-shot wake: `hey robi hello`', () {
      final s = newSession();
      final r = s.onUtterance('hey robi hello');
      expect(r.layer, 'persona');
      expect(r.cues, [SiriCue.wakeChime, SiriCue.listenEnd]);
    });

    test('a rejected utterance keeps the v5 one-hint behaviour (SHORT)', () {
      final s = newSession();
      s.onWake();
      final r = s.onUtterance('flurble wozzle');
      expect(r.cues, [SiriCue.error]);
      expect(r.spoken, contains("didn't understand"));
      // v10 (capture #17, 16:16:45 — the customer's "short and precise"
      // ask): the hint is ONE example, not the capabilities pitch.
      expect(r.spoken, contains("Try 'turn on socket two'"));
      expect(r.spoken, isNot(contains('I can switch')));
      expect(r.phase, SiriPhase.speaking);
    });

    test('a second consecutive rejection ends the session politely', () {
      final s = newSession();
      s.onWake();
      s.onUtterance('flurble wozzle');
      s.onSpeechFinished();
      expect(s.phase, SiriPhase.followUp);

      final r = s.onUtterance('wugga blorp');
      expect(r.cues, [SiriCue.error]);
      expect(r.endAfterSpeech, isTrue);

      final done = s.onSpeechFinished();
      expect(done.phase, SiriPhase.idle);
      expect(done.cues, [SiriCue.sessionEnd]);
    });

    test('a good utterance resets the rejection ladder', () {
      final s = newSession();
      s.onWake();
      s.onUtterance('flurble wozzle');
      s.onSpeechFinished();
      s.onUtterance('turn on socket two'); // understood
      s.onSpeechFinished();
      final r = s.onUtterance('wugga blorp'); // first miss again
      expect(r.endAfterSpeech, isFalse);
      s.onSpeechFinished();
      expect(s.phase, SiriPhase.followUp);
    });
  });

  group('follow-up queries after a report', () {
    SiriSession reportSession() {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      s.onUtterance('what is on'); // '1 device is on: Socket 2.'
      s.onSpeechFinished();
      return s;
    }

    test('`and the lights?` answers with the class state', () {
      final s = reportSession();
      final r = s.onUtterance('and the lights?');
      expect(r.layer, 'followup');
      expect(r.execute, isFalse);
      expect(r.spoken, 'No lights are on.');
    });

    test('`what about the sockets?` after a turn-on knows the state', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      s.onUtterance('what is on'); // '1 device is on: Socket 2.'
      s.onSpeechFinished();
      final r = s.onUtterance('what about the sockets?');
      expect(r.spoken, '1 socket is on: Socket 2. 6 are off.');
    });

    test('`and socket two?` answers for the one device', () {
      final s = reportSession();
      final r = s.onUtterance('and socket two?');
      expect(r.layer, 'followup');
      // Socket 2 was turned on by the local state apply.
      expect(r.spoken, 'Socket 2 is on.');
    });

    test('`and the bedroom light?` resolves the full name', () {
      final s = reportSession();
      final r = s.onUtterance('and the bedroom light?');
      expect(r.spoken, 'Bedroom light is off.');
    });

    test('the report context survives a command in between', () {
      final s = reportSession();
      s.onUtterance('turn off socket two');
      s.onSpeechFinished();
      final r = s.onUtterance('and the lights?');
      expect(r.layer, 'followup');
      expect(r.spoken, 'No lights are on.');
    });

    test('without a report first, `and the lights` is a normal parse', () {
      final s = newSession();
      s.onWake();
      final r = s.onUtterance('and the lights');
      expect(r.layer, isNot('followup'));
      // The grammar asks which light — that is v5 behaviour.
      expect(r.command!.decision, Decision.clarify);
    });

    test('`and the lights on` is a COMMAND, not a question', () {
      final s = reportSession();
      final r = s.onUtterance('and the lights on');
      expect(r.layer, isNot('followup'));
      // Falls to the assistant: a class word with no `all` asks which
      // one — that is v5's ambiguity gate, unchanged.
      expect(r.command!.decision, Decision.clarify);
    });
  });

  group('brightness follow-ups', () {
    test('`brighter` proposes a level for the last device', () {
      final home = [
        const Device('Bedroom light', isOn: false, brightness: 40),
        const Device('Socket 2', isOn: false),
      ];
      final s = newSession(home: home);
      s.onUtterance('hey robi turn on bedroom light');
      s.onSpeechFinished();
      final r = s.onUtterance('brighter');
      expect(r.layer, 'followup');
      expect(r.execute, isFalse);
      expect(r.spoken,
          "Bedroom light is at 40 percent. To go brighter, say 'set it to 60'.");
    });

    test('`dimmer` proposes down', () {
      final home = [
        const Device('Bedroom light', isOn: false, brightness: 40),
      ];
      final s = newSession(home: home);
      s.onUtterance('hey robi turn on bedroom light');
      s.onSpeechFinished();
      final r = s.onUtterance('dimmer');
      expect(r.spoken,
          "Bedroom light is at 40 percent. To go dimmer, say 'set it to 20'.");
    });

    test('a device without a dimmer gets an honest answer', () {
      final s = newSession(); // capture5Home: Bedroom light, no dimmer
      s.onUtterance('hey robi turn on bedroom light');
      s.onSpeechFinished();
      final r = s.onUtterance('dimmer');
      expect(r.spoken,
          'Bedroom light does not have a dimmer — I can switch it on or off.');
    });

    test("`set it to 20` executes through the pronoun path", () {
      final home = [
        const Device('Bedroom light', isOn: true, brightness: 40),
      ];
      final s = newSession(home: home);
      s.onWake();
      s.onUtterance('set bedroom light to 60');
      s.onSpeechFinished();
      final r = s.onUtterance('set it to 20');
      expect(r.execute, isTrue);
      expect(r.command!.action, VoiceAction.setBrightness);
      expect(r.command!.devices, ['Bedroom light']);
    });
  });

  group('barge-in', () {
    test('a transcript while speaking cancels the speech first', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      expect(s.phase, SiriPhase.speaking);
      final r = s.onUtterance('turn off socket two');
      expect(r.cues.first, SiriCue.speechCancelled);
      expect(r.cues, [SiriCue.speechCancelled, SiriCue.listenEnd]);
      expect(r.execute, isTrue);
      expect(r.command!.action, VoiceAction.turnOff);
    });

    test('`stop` while speaking is silent and immediate', () {
      final s = newSession();
      s.onUtterance('hey robi what is on');
      expect(s.phase, SiriPhase.speaking);
      final r = s.onUtterance('stop');
      expect(r.cues, [SiriCue.speechCancelled, SiriCue.sessionEnd]);
      expect(r.spoken, isNull);
      expect(r.phase, SiriPhase.idle);
    });

    test('the mic stays open while speaking (barge-in support)', () {
      final s = newSession();
      s.onUtterance('hey robi what is on');
      expect(s.phase, SiriPhase.speaking);
      // A transcript while speaking first cuts the speech.
      final r = s.onUtterance('x');
      expect(r.cues.first, SiriCue.speechCancelled);
    });
  });

  group('logging', () {
    test('reactions serialise for the JSONL row', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onUtterance('what is on');
      final json = r.toJson();
      expect(json['event'], 'siri');
      expect(json['phase'], 'speaking');
      expect(json['cues'], ['listenEnd']);
      expect(json['spoken'], '1 device is on: Socket 2.');
      expect(json['execute'], true);
      expect(json['heard'], 'what is on');
      expect(json['layer'], 'status');
    });

    test('cue events serialise', () {
      final e = SiriCueEvent(cue: SiriCue.sessionEnd, phase: 'idle');
      expect(e.toJson()['cue'], 'sessionEnd');
    });
  });

  group('v5 behaviours preserved through the session', () {
    test('`okay` still maps to the socket class question (alias family)', () {
      final s = newSession();
      s.onWake();
      final r = s.onUtterance('okay');
      expect(r.command!.decision, Decision.clarify);
      expect(r.spoken, contains('Socket'));
    });

    test('idempotency: turning on an on device answers, no execute', () {
      final s = newSession();
      s.onUtterance('hey robi turn on socket two');
      s.onSpeechFinished();
      final r = s.onUtterance('turn on socket two');
      expect(r.execute, isFalse);
      expect(r.spoken, 'Socket 2 is already on.');
      expect(r.command!.decision, Decision.respond);
    });

    test('a complaint is acknowledged, not repeated', () {
      final s = newSession();
      s.onUtterance('tell me my home status');
      s.onSpeechFinished();
      final r = s.onUtterance('your status is wrong');
      expect(r.spoken, contains('Sorry about that'));
      expect(r.command!.decision, Decision.respond);
    });
  });
}
