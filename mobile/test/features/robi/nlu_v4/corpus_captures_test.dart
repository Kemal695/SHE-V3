/// Every recogniser result from all three live captures, replayed
/// against the v4 pipeline. This is the regression corpus: if a change
/// makes a row that used to work fail, the suite goes red.
///
/// Expected values are what the CUSTOMER wanted, cross-checked with
/// what the shipped app actually did (where it worked). The failure
/// rows assert the NEW v4 behaviour.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'fixtures.dart';

void main() {
  final robi = RobiNluV4(capture3Home);

  void row(String label, String heard, VoiceAction action,
      Decision decision, List<String> devices,
      {bool anyDevice = false}) {
    test('capture $label: "$heard"', () {
      final r = robi.parse(heard);
      expect(r.action, action, reason: '$label got ${r.action}');
      expect(r.decision, decision, reason: '$label got ${r.decision}');
      if (anyDevice) {
        expect(r.devices, isNotEmpty, reason: '$label expected devices');
      } else {
        expect(r.devices, devices, reason: '$label got ${r.devices}');
      }
    });
  }

  group('capture 1 (2026-12-17, 4 results)', () {
    // Row 1: user said "turn on the bedroom light"; ASR dropped the
    // verb. v1 rejected; PR #112 and v4 ask the question.
    row('1-1', 'bedroom light', VoiceAction.unknown, Decision.clarify,
        ['Bedroom light']);
    row('1-2', 'bedroom light on', VoiceAction.turnOn, Decision.execute,
        ['Bedroom light']);
    // Row 3: "socket three on" heard as "it's okay three on".
    // RE-PINNED v10: this is a QUESTION ("is socket three on?").
    // Capture #17 settled the family: 16:18:54 `it's okay too on`
    // EXECUTED turnOn(Socket 2) while the customer asked "is socket
    // 2 on?", and 16:21:46 `he's like three on` executed turnOn for
    // a question about LIGHT 3. The trailing on/off belongs to the
    // question; the real command ("socket three on", row 1-2's
    // shape) transcribes cleanly.
    row('1-3', "it's okay three on", VoiceAction.queryState,
        Decision.execute, ['Socket 3']);
    row('1-4', 'so get three', VoiceAction.unknown, Decision.clarify,
        ['Socket 3']);
  });

  group('capture 2 (9 results)', () {
    // Row 1: the pre-#112 brightness false positive. PR #112 and v4
    // ask instead — never setBrightness without a spoken level.
    row('2-1', 'sockets to', VoiceAction.unknown, Decision.clarify,
        ['Socket 2']);
    row('2-2', 'socket three', VoiceAction.unknown, Decision.clarify,
        ['Socket 3']);
    // Capture #17: the `it's okay <number>` family is the customer's
    // "is socket two on?" — a QUESTION, with or without a trailing
    // verb (row 1-3's re-pin has the evidence).
    row('2-3', "it's okay to", VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    row('2-4', "it's a good one", VoiceAction.unknown, Decision.clarify,
        ['Socket 1']);
    // Row 5: recogniser emitted no match at all — correctly refused.
    row('2-5', '(no match)', VoiceAction.unknown, Decision.reject, []);
    row('2-6', '81', VoiceAction.unknown, Decision.reject, []);
    // Capture #13: the customer asked for the bare class to be a
    // question — "when I say turn on light/socket I want it to ask me
    // which socket/light". Three sockets > one member, so v7 asks.
    // v10: the clarify CARRIES the turn-on (capture #17 obs 3) —
    // action turnOn, decision still clarify.
    row('2-7', 'turn on socket', VoiceAction.turnOn, Decision.clarify,
        ['Socket 1', 'Socket 2', 'Socket 3']);
    // Row 8: "socket five" — the home has no Socket 5. v4 names the
    // real candidates instead of rejecting.
    row('2-8', 'okay five', VoiceAction.unknown, Decision.clarify, []);
    row('2-9', "it's okay at 5:00", VoiceAction.unknown, Decision.clarify,
        []);
  });

  group('capture 3 (24 results, post PR #112 build)', () {
    row('3-1', 'turn on socket three', VoiceAction.turnOn, Decision.execute,
        ['Socket 3']);
    row('3-2', 'also get three', VoiceAction.unknown, Decision.clarify,
        ['Socket 3']);
    // Capture #13 (see 2-7): the bare class asks, even short form —
    // v10 carries the on/off into the pending round.
    row('3-3', 'on socket', VoiceAction.turnOn, Decision.clarify,
        ['Socket 1', 'Socket 2', 'Socket 3']);
    // Row 4: "socket" again — v4 asks WHICH socket (candidates in
    // the devices field for the clarify dialogue).
    row('3-4', 'also cat', VoiceAction.unknown, Decision.clarify,
        ['Socket 1', 'Socket 2', 'Socket 3']);
    row('3-5', 'on socket', VoiceAction.turnOn, Decision.clarify,
        ['Socket 1', 'Socket 2', 'Socket 3']);
    row('3-6', 'also get', VoiceAction.unknown, Decision.clarify,
        ['Socket 1', 'Socket 2', 'Socket 3']);
    // "socket three" heard as "is okay sweet" — sweet -> 3 is the
    // captured accent confusion. PR #114: the alias now keeps the
    // `is`, so this QUESTION is answered (queryState) instead of
    // the pre-#114 clarify round-trip — "don't make me repeat
    // myself" was the capture #4 complaint.
    row('3-7', 'is okay sweet', VoiceAction.queryState, Decision.execute,
        ['Socket 3']);
    // v10: the `he's okay <number>` family is a question like the
    // `it's okay` one (capture #17 16:21:46 executed this shape as a
    // turn-on — see 1-3's re-pin).
    row('3-8', "he's okay to", VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    row('3-9', 'is Socket to', VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    row('3-10', 'please okay three on', VoiceAction.turnOn, Decision.execute,
        ['Socket 3']);

    // Rows 11-18: the status-query cluster. Perfect recognition,
    // wrong answer before v4 (queryState scoped to Socket 3 at 0.60).
    row('3-11', 'tell me which device is on', VoiceAction.queryState,
        Decision.execute, [], anyDevice: true);
    row('3-12', 'tell me which device is on', VoiceAction.queryState,
        Decision.execute, [], anyDevice: true);
    // Row 13: bare plural, no copula — rejected by the shipped
    // grammar. v4: full report.
    row('3-13', 'tell me which devices', VoiceAction.queryState,
        Decision.execute, [], anyDevice: true);
    row('3-14', 'tell me which device is off', VoiceAction.queryState,
        Decision.execute, [], anyDevice: true);
    row('3-15', 'tell me which device is off', VoiceAction.queryState,
        Decision.execute, [], anyDevice: true);
    row('3-16', 'tell me all my device status', VoiceAction.queryState,
        Decision.execute, [], anyDevice: true);
    // Row 17: conversational — v4 answers with capabilities.
    test('capture 3-17: "is there anything else"', () {
      final r = robi.parse('is there anything else');
      expect(r.decision, Decision.respond);
      expect(r.action, VoiceAction.help);
      expect(r.spoken, contains('status'));
    });
    row('3-18', 'tell me all my device status', VoiceAction.queryState,
        Decision.execute, [], anyDevice: true);
    row('3-19', "is if it's okay to", VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    row('3-20', 'is TV socket on', VoiceAction.queryState, Decision.execute,
        ['Tv soket']);
    // Row 21: heavy distortion; v4 recovers at least the class and
    // asks which socket — no more dead end.
    row('3-21', "high so if it's okay it is", VoiceAction.unknown,
        Decision.clarify, ['Socket 1', 'Socket 2', 'Socket 3']);
    row('3-22', 'is TV socket on', VoiceAction.queryState, Decision.execute,
        ['Tv soket']);
    // Capture #17: same question reclassification as row 2-3.
    row('3-23', "it's okay too", VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    // PR #114 behavior change, deliberate: `is okay to off` =
    // "is socket two off?" — a QUESTION. Pre-#114 the destroyed `is`
    // let the device-first command shapes execute turnOff for a
    // question. A question must be ANSWERED (queryState), never
    // toggled. See capture #4 rows 1-2 for the same family.
    row('3-24', 'is okay to off', VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
  });
}
