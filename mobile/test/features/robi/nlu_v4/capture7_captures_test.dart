import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'package:flutter_test/flutter_test.dart';
import 'fixtures.dart';

/// Capture #7 (2026-12-18, PR #118 build `f6bed96`): 19 recognised
/// utterances on the 24-device home (Bedroom light, Light 2..16, Tv soket,
/// Socket 2..8 — 15 lights, 7 sockets). The four customer-reported failures
/// are rows 1-2 and 4; the rest prove nothing regressed.
void main() {
  final robi = RobiNluV4(capture5Home);

  ParsedCommand parse(String heard) => robi.parse(heard);

  group('1. `turn on light` must ask which light, not switch all 15', () {
    test('the verb form clarifies', () {
      final r = parse('turn on light');
      expect(r.decision, Decision.clarify);
      // v10 (capture #17 obs 3): the turn-on is carried into the
      // pending round — `light two` now executes instead of
      // re-asking on/off.
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, hasLength(15));
      expect(r.spoken, contains('Which light'));
      expect(r.spoken, contains('all lights'));
    });

    test('the short form clarifies too', () {
      expect(parse('on light').decision, Decision.clarify);
      expect(parse('turn off light').decision, Decision.clarify);
    });

    test('`all lights` still executes the group', () {
      final r = parse('turn on all lights');
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOnGroup);
      // capture #24: the whole class includes `Bedroom light` (16, not 15).
      expect(r.devices, hasLength(16));
    });

    test('a numbered light still executes', () {
      final r = parse('turn on light two');
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Light 2']);
    });

    test('the bare noun still clarifies (capture #7, 13:33:28)', () {
      final r = parse('light');
      expect(r.decision, Decision.clarify);
    });
  });

  group('2. `turn on socket` asks which socket (capture #13)', () {
    test('7 sockets ask instead of executing — the customer\'s words: '
        '"when I say turn on light/socket I want it to ask me which '
        'socket/light"', () {
      final r = parse('turn on socket');
      expect(r.decision, Decision.clarify);
      // v10 (capture #17 obs 3): the clarify CARRIES the turn-on so
      // the answer round executes instead of re-asking on/off.
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, hasLength(7));
      expect(r.spoken, contains('Which socket'));
    });

    test('`turn on socket two` still executes one socket', () {
      final r = parse('turn on socket two');
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Socket 2']);
    });

    test('`turn off socket` asks too', () {
      final r = parse('turn off socket');
      expect(r.decision, Decision.clarify);
      expect(r.spoken, contains('Which socket'));
    });

    test('`turn on all sockets` still executes the group', () {
      final r = parse('turn on all sockets');
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.turnOnGroup);
    });
  });

  group('3. the `soket 2` chain', () {
    test('`socket` asks which socket', () {
      final r = parse('socket');
      expect(r.decision, Decision.clarify);
      expect(r.spoken, contains('Which one'));
    });

    test('`socket two` asks on or off', () {
      final r = parse('socket two');
      expect(r.decision, Decision.clarify);
      expect(r.devices, ['Socket 2']);
      expect(r.spoken, 'Socket 2 — on, off, or status?');
    });

    test("`it's okay to` resolves to Socket 2 as a QUESTION (capture "
        "#6 row 13; capture #17: it is 'is socket two on?')", () {
      final r = parse("it's okay to");
      expect(r.action, VoiceAction.queryState);
      expect(r.decision, Decision.execute);
      expect(r.devices, ['Socket 2']);
    });

    test('`light five` asks on or off for Light 5', () {
      final r = parse('light five');
      expect(r.decision, Decision.clarify);
      expect(r.devices, ['Light 5']);
    });
  });

  group('4. a complaint about the report is not a report request', () {
    test('`update my home status correctly` acknowledges instead of repeating', () {
      final r = parse('update my home status correctly');
      expect(r.layer, 'complaint');
      expect(r.decision, Decision.respond);
      expect(r.spoken, contains('Sorry'));
      expect(r.spoken, contains('re-read'));
    });

    test('`updating my home status is incorrect` acknowledges', () {
      final r = parse('updating my home status is incorrect');
      expect(r.layer, 'complaint');
      expect(r.spoken, contains('Sorry'));
    });

    test('`you telling me my home status is incorrect` acknowledges', () {
      final r = parse('you telling me my home status is incorrect');
      expect(r.layer, 'complaint');
      expect(r.decision, Decision.respond);
    });

    test('a plain status question is still a report', () {
      final r = parse('tell me my home status');
      expect(r.layer, 'status');
      expect(r.decision, Decision.execute);
      expect(r.spoken, contains('24 devices'));
    });

    test('`wrong` outside the status family is not hijacked', () {
      // No status word: the complaint shape must not eat it.
      expect(parse('the weather is wrong').layer, isNot('complaint'));
    });
  });

  group('5. capture #7 commands that worked keep working', () {
    test('turn on socket asks (capture #13 contract)', () {
      expect(parse('turn on socket').decision, Decision.clarify);
    });
    test('turn off socket asks (capture #13 contract)', () {
      expect(parse('turn off socket').decision, Decision.clarify);
    });
    test("`it's okay one on` names the missing Socket 1 (this home has none)", () {
      // Capture #7 executed this on a home that had a Socket 1; on the
      // 24-device fixture the honest answer is the candidate list.
      final r = parse("it's okay one on");
      expect(r.decision, Decision.clarify);
      expect(r.spoken, contains("Socket 1"));
      expect(r.spoken, contains("Socket 2"));
    });

    test("`it's okay two on` still executes Socket 2", () {
      final r = parse("it's okay two on");
      expect(r.decision, Decision.execute);
      expect(r.devices, ['Socket 2']);
    });
    test('status report is still whole-home', () {
      final r = parse('tell me my device status');
      expect(r.layer, 'status');
      expect(r.devices, hasLength(24));
    });
  });
}
