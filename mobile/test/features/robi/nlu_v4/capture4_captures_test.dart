/// Every recogniser result from capture #4 (2026-12-17 20:19-20:22,
/// NLU v4 APK build, 19 results), replayed against the v4 pipeline.
///
/// Capture #4 ran on a different home from captures 1-3 (numbered
/// sockets AND numbered lights — see [capture4Home]) and exposed what
/// the shipped WIRING did wrong even where the v4 layers were right:
/// the legacy parser ran first, so its 0.60-confidence `queryState`
/// hijacked whole-home status questions (rows 8-12), and v4 clarify
/// results with no mapped device were dropped (rows 1, 13). The
/// package-side fixes are asserted here; the wiring order itself is
/// proven in `wiring_test.dart`.
///
/// Row 16 emitted no transcript (`(no match)`) — nothing to parse.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'fixtures.dart';

void main() {
  final robi = RobiNluV4(capture4Home);
  const allSix = [
    'Socket 1', 'Socket 2', 'Socket 3', 'Socket 4', 'Light 1', 'Light 2'
  ];

  void row(String label, String heard, VoiceAction action,
      Decision decision, List<String> devices) {
    test('capture $label: "$heard"', () {
      final r = robi.parse(heard);
      expect(r.action, action, reason: '$label got ${r.action}');
      expect(r.decision, decision, reason: '$label got ${r.decision}');
      expect(r.devices, devices, reason: '$label got ${r.devices}');
    });
  }

  void statusRow(String label, String heard) {
    test('capture $label: "$heard" -> whole-home report', () {
      final r = robi.parse(heard);
      expect(r.action, VoiceAction.queryState, reason: '$label: report');
      expect(r.decision, Decision.execute);
      expect(r.reportFilter, isNull, reason: 'the user asked for ALL');
      expect(r.devices, allSix, reason: 'a report covers every device');
      // Capture #17 ("short and precise"): the default report names
      // the ON devices and COUNTS the off half — the off names are a
      // `which are off` away, not part of the default line.
      for (final name in const ['Socket 2', 'Light 2']) {
        expect(r.spoken, contains(name), reason: '$label must say $name');
      }
      expect(r.spoken, contains('The other 4 are off'));
    });
  }

  group('capture 4 (19 results, NLU v4 build)', () {
    // 20:19 — the user asks "is socket three on?"; the recogniser
    // turns "three" into "Siri" (Amharic has no /th/). Pre-#114 the
    // alias destroyed the question marker; now the question is
    // ANSWERED.
    row('4-1', 'is okay Siri', VoiceAction.queryState, Decision.execute,
        ['Socket 3']);
    row('4-2', 'is okay Siri on', VoiceAction.queryState, Decision.execute,
        ['Socket 3']);

    // 20:20 — "socket two" attempts. (Row 4 was rejected by the
    // shipped app: trailing "own" for "on" blocked its bare rule; v4
    // treats unmatched trailing words as no barrier.)
    //
    // Capture #17 re-pins these as QUESTIONS — the customer's own
    // words: "the voice assistant translates 'is socket 2 on?' into
    // 'its ok two'". The `it's/he's okay <number>` family rewrites to
    // `is socket <number>` and the state is ANSWERED, not asked back —
    // v10 removed the verb/no-verb distinction entirely (capture #17
    // 16:18:54 executed the verb form as a turn-on while the customer
    // asked a question; corpus row 1-3's re-pin has the evidence).
    row("4-3", "it's okay to", VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    row('4-4', "it's okay to own", VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    row('4-5', "it's okay too", VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    // "he's okay for" = "is socket four on?" — `for` -> 4 is the
    // capture-4 number confusion; v10 answers the question like the
    // rest of the family.
    row('4-6', "he's okay for", VoiceAction.queryState, Decision.execute,
        ['Socket 4']);

    // 20:21 — the status cluster. Rows 8-12 were hijacked by the
    // legacy parser (queryState Socket 2 at 0.60); row 11's garble
    // ("not only talking to all device that has tell me") needs the
    // marker shape: `all` + `device[s]` + `tell me`.
    row('4-7', 'is Socket to on', VoiceAction.queryState, Decision.execute,
        ['Socket 2']);
    statusRow('4-8', 'tell me my home status');
    statusRow('4-9', 'tell me my home status');
    statusRow('4-10', 'all device status');
    statusRow('4-11', 'not only talking to all device that has tell me');
    statusRow('4-12', 'tell me all my devices status');

    // "not only is okay" — the phonetic layer heard the socket sound
    // but mapped no instance; pre-#114 the app dropped it silently.
    // Now it asks which socket (candidates in `devices`).
    test('capture 4-13: "not only is okay" -> which-socket question', () {
      final r = robi.parse('not only is okay');
      expect(r.decision, Decision.clarify);
      expect(r.layer, 'phonetic');
      expect(r.devices, ['Socket 1', 'Socket 2', 'Socket 3', 'Socket 4']);
      expect(r.spoken, contains('Which one'));
    });

    // Capture #13: the customer asked for the bare class to be a
    // question ("when I say turn on light/socket I want it to ask me
    // which socket/light") — the group execution the row used to pin
    // is the behaviour the customer reported as an error. v10: the
    // clarify carries the turn-on (capture #17 obs 3).
    row('4-14', 'turn on socket', VoiceAction.turnOn, Decision.clarify,
        ['Socket 1', 'Socket 2', 'Socket 3', 'Socket 4']);

    // "no it's okay three it's okay" = "no — is socket three on?":
    // heavy distortion. v10: the leading `no` before a question
    // starter is a correction/dispute marker (capture #17 16:19:41),
    // so the question shape survives and Socket 3's state is
    // ANSWERED.
    row('4-15', "no it's okay three it's okay", VoiceAction.queryState,
        Decision.execute, ['Socket 3']);

    // Row 16: `(no match)` — nothing to parse; correctly refused.

    row('4-17', 'turn on socket 2', VoiceAction.turnOn, Decision.execute,
        ['Socket 2']);
    row('4-18', 'turn on light two', VoiceAction.turnOn, Decision.execute,
        ['Light 2']);
    row('4-19', 'turn on light two', VoiceAction.turnOn, Decision.execute,
        ['Light 2']);
  });

  group('nothing that worked regresses', () {
    test('exact commands on the capture-4 home still execute', () {
      final r = robi.parse('turn off light two');
      expect(r.action, VoiceAction.turnOff);
      expect(r.devices, ['Light 2']);
    });

    test('noise still rejects on the capture-4 home', () {
      expect(robi.parse('the cat sat on the mat').decision,
          Decision.reject);
    });
  });
}
