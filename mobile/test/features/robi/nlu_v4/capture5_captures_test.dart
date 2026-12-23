/// Every recogniser result from capture #5 (21:42:38 – 21:47:21,
/// NLU v4.1 build, PR #115, master d3f7617 — the first capture where
/// the PR #114 wiring shipped: speak-only layers before the legacy
/// parser). 15 parsed results + 1 recognizer error.
///
/// What capture #5 PROVED (pinned here so it can never regress):
/// - whole-home status works: 7/7 status questions answered by the
///   v4 `status` layer with all 24 devices named (rows 3-6, 10-11,
///   16 — the capture #4 hijack is dead);
/// - `it's okay to own` clarifies (row 2) — reject in v4.0;
/// - every command row executed on the right device (rows 7-9,
///   12-15).
///
/// What it EXPOSED (fixed by PR #116 or the app port):
/// - row 3 `tell me my home stats` — the recogniser dropped the "us"
///   from "status"; v4.1's shape matched `\bstatus\b` only and
///   rejected a perfect hearing. Fixed in the package: `stats`/
///   `state` join the status shape (pinned below).
/// - rows 10-11 — the report LIED ("None is on") 69 s after Socket 2
///   was turned on, because the app builds the v4 home from a Hive
///   snapshot that voice commands never refresh. The report layer
///   answers with whatever state it is GIVEN — pinned below with the
///   capture's own turn-ons replayed, so the port has a contract to
///   wire against (README-APPLY-AND-PR.md §2A).
/// - row 1 — the recognizer itself never reported back (native
///   speech: error client (5)). Not an NLU failure; nothing to
///   replay. The app-side recovery is in README-APPLY-AND-PR.md §2C.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'fixtures.dart';

/// What the shipped (PR #115) app's legacy parser did with each
/// capture #5 utterance, per the capture log. `null` = returned
/// `unknown`, which is what let v4 run. The status utterances are
/// deliberately null: with the PR #114 order, the speak-only layers
/// pre-empted the legacy parser (that is why rows 4-6, 10-11, 16
/// logged `v4 layer=status`).
ParsedCommand? legacyParser(String heard) {
  switch (heard) {
    // Rows 7, 9: `turn on socket` -> the user's `socket` group, 0.85.
    case 'turn on socket':
      return const ParsedCommand(
        action: VoiceAction.turnOnGroup,
        devices: [],
        decision: Decision.execute,
        confidence: 0.85,
        layer: 'legacy',
      );
    // Rows 8, 13: `it's okay too on` -> Socket 2, 0.82.
    case "it's okay too on":
      return const ParsedCommand(
        action: VoiceAction.turnOn,
        devices: ['Socket 2'],
        decision: Decision.execute,
        confidence: 0.82,
        layer: 'legacy',
      );
    // Row 12: `turn on socket 2` -> Socket 2, 0.82.
    case 'turn on socket 2':
      return const ParsedCommand(
        action: VoiceAction.turnOn,
        devices: ['Socket 2'],
        decision: Decision.execute,
        confidence: 0.82,
        layer: 'legacy',
      );
    // Row 14: `he's okay to off` -> Socket 2 off, 0.82.
    case "he's okay to off":
      return const ParsedCommand(
        action: VoiceAction.turnOff,
        devices: ['Socket 2'],
        decision: Decision.execute,
        confidence: 0.82,
        layer: 'legacy',
      );
    // Row 15: `it's okay three on` -> Socket 3, 0.82.
    case "it's okay three on":
      return const ParsedCommand(
        action: VoiceAction.turnOn,
        devices: ['Socket 3'],
        decision: Decision.execute,
        confidence: 0.82,
        layer: 'legacy',
      );
    default:
      return null; // rows 2-6, 10-11, 16 -> unknown / pre-empted
  }
}

/// The PR #114 app order, as ported for capture #5 (same function the
/// app now runs; the legacy stub above is the part you delete).
ParsedCommand appInterpret(RobiNluV4 robi, String heard) {
  final speakOnly = robi.parseSpeakOnly(heard);
  if (speakOnly != null) return speakOnly;

  final legacy = legacyParser(heard);
  if (legacy != null) {
    final group = legacy.action == VoiceAction.turnOnGroup ||
        legacy.action == VoiceAction.turnOffGroup;
    if (group || legacy.devices.isNotEmpty) return legacy;
  }

  final v4 = robi.parse(heard);
  if (v4.decision != Decision.reject) return v4;
  return v4;
}

void main() {
  final robi = RobiNluV4(capture5Home);

  const sockets2to8 = [
    'Socket 2', 'Socket 3', 'Socket 4', 'Socket 5', 'Socket 6',
    'Socket 7', 'Socket 8',
  ];
  const all24 = [
    'Bedroom light', 'Light 2', 'Light 3', 'Light 4', 'Light 5',
    'Light 6', 'Light 7', 'Light 8', 'Light 9', 'Light 10', 'Light 11',
    'Light 12', 'Light 13', 'Light 14', 'Light 15', 'Light 16',
    'Tv soket', 'Socket 2', 'Socket 3', 'Socket 4', 'Socket 5',
    'Socket 6', 'Socket 7', 'Socket 8',
  ];

  ParsedCommand run(String heard) => appInterpret(robi, heard);

  group('capture 5 replayed (15 parsed rows)', () {
    // Row 1: (no result) — `native speech: error client (5)`, nothing
    // to parse. See README-APPLY-AND-PR.md §2C for the app-side
    // recovery; not an NLU row.

    test('5-2 "it\'s okay to own" -> v4 ANSWERS the state question, '
        'Socket 2 (was reject in v4.0, was an on/off ask in v8)', () {
      // Capture #17 (the customer's words): "is socket 2 on?" comes
      // back as `its ok two` — the no-verb `it's okay` family is a
      // QUESTION, so the state is answered instead of asked back.
      final r = run("it's okay to own");
      expect(r.action, VoiceAction.queryState);
      expect(r.decision, Decision.execute);
      expect(r.devices, ['Socket 2']);
      expect(r.layer, 'grammar');
      // The NLU returns the QUESTION; the assistant layer speaks the
      // state answer ("Socket 2 is off.") — pinned in the
      // robi_assistant tests.
      expect(r.spoken, isNull);
    });

    test('5-3 "tell me my home stats" -> full report (v4.1 REJECTED '
        'this — PR #116 fix; v8 caps the SPOKEN list, capture #16)', () {
      final r = run('tell me my home stats');
      expect(r.action, VoiceAction.queryState);
      expect(r.decision, Decision.execute);
      expect(r.reportFilter, isNull);
      expect(r.devices, all24);
      expect(r.layer, 'status');
      // Capture #17 ("too long, i want short and precise"): the
      // all-off capture-5 home gets the three-word report. The named
      // devices are still in `devices`; the names are one question
      // away (`which are off`).
      expect(r.spoken, 'All 24 devices are off.');
      expect(r.spoken, isNot(contains('Light 16')));
    });

    // Rows 4-6: the whole-home status cluster, now answered by the
    // v4 status layer with every device named.
    for (final (i, heard) in [
      'tell me my home status',
      'tell me my home status',
      'tell me my device status',
    ].indexed) {
      test('5-${i + 4} "$heard" -> whole-home report, all 24 named',
          () {
        final r = run(heard);
        expect(r.action, VoiceAction.queryState);
        expect(r.decision, Decision.execute);
        expect(r.reportFilter, isNull);
        expect(r.devices, all24);
        expect(r.layer, 'status', reason: 'v4 answered, not legacy');
        expect(r.spoken, contains('24 devices'));
      });
    }

    test('5-7 "turn on socket" -> asks which socket (capture #13: the '
        'bare class is a question, always)', () {
      final v4 = robi.parse('turn on socket');
      expect(v4.decision, Decision.clarify);
      // The candidates are the capture-5 socket class — Socket 1 does
      // not exist in this home.
      expect(v4.devices, sockets2to8);
      expect(v4.spoken, contains('Which socket'));
      expect(v4.spoken, contains('all sockets'));
    });

    test('5-8 "it\'s okay too on" -> turn on Socket 2', () {
      final r = run("it's okay too on");
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Socket 2']);
    });

    test('5-9 "turn on socket" -> the question again (kept)', () {
      expect(robi.parse('turn on socket').decision, Decision.clarify);
    });

    test('5-10/5-11 reports after the 21:45:04 turn-on — what the app '
        'SAID vs what fresh state says (§2A of the PR)', () {
      // What the app said: the snapshot was still all-off, so the
      // report (correctly, for the home it was GIVEN) said all off.
      // Pin the bug's surface honestly:
      final stale = RobiNluV4(capture5Home); // snapshot never refreshed
      final lie = stale.parse('tell me my home status');
      expect(lie.spoken, 'All 24 devices are off.',
          reason: 'the snapshot was all-off — the lie is upstream');

      // The same question against LIVE state (Socket 2 was turned on
      // at 21:45:04, 69 s before the 21:46:03 report) tells the truth.
      // This is the freshness contract the app port must satisfy:
      // build the v4 home from live state at interpret time.
      final fresh = RobiNluV4(withState(capture5Home, 'Socket 2', isOn: true));
      final truth = fresh.parse('tell me my home status');
      expect(truth.spoken, isNot(contains('None is on')));
      expect(truth.spoken, contains('1 is on: Socket 2'));
      expect(truth.spoken, contains('23 are off'));
    });

    test('5-12 "turn on socket 2" -> turn on Socket 2', () {
      final r = run('turn on socket 2');
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Socket 2']);
    });

    test('5-13 "it\'s okay too on" -> Socket 2 again (kept)', () {
      expect(run("it's okay too on").devices, ['Socket 2']);
    });

    test('5-14 "he\'s okay to off" -> turn off Socket 2', () {
      final r = run("he's okay to off");
      expect(r.action, VoiceAction.turnOff);
      expect(r.devices, ['Socket 2']);
    });

    test('5-15 "it\'s okay three on" -> turn on Socket 3', () {
      final r = run("it's okay three on");
      expect(r.action, VoiceAction.turnOn);
      expect(r.devices, ['Socket 3']);
    });

    test('5-16 "tell me my home status" -> whole-home report (kept)',
        () {
      final r = run('tell me my home status');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, all24);
      expect(r.layer, 'status');
    });
  });

  group('the stats/state family (PR #116, capture #5 row 3)', () {
    test('"tell me my device stats" -> full report', () {
      final r = robi.parse('tell me my device stats');
      expect(r.action, VoiceAction.queryState);
      expect(r.reportFilter, isNull);
      expect(r.devices, all24);
      expect(r.layer, 'status');
    });

    test('"tell me my home state" -> full report', () {
      final r = robi.parse('tell me my home state');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, all24);
    });

    test('"all device stats" -> full report', () {
      final r = robi.parse('all device stats');
      expect(r.action, VoiceAction.queryState);
      expect(r.reportFilter, isNull);
    });

    test('"socket three stats" stays a SINGLE-device question '
        '(companion guard)', () {
      final r = robi.parse('socket three stats');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 3'],
          reason: 'a device-first status question, never a report');
      expect(r.layer, 'grammar');
    });

    test('"socket three state" still the device question (kept)', () {
      final r = robi.parse('socket three state');
      expect(r.devices, ['Socket 3']);
    });
  });

  group('capture #6 preview — families still unverified on-device '
      '(en-059..en-064)', () {
    // The capture #5 log says these were NOT exercised. They are
    // pinned here in the package so the on-device capture #6 has a
    // deterministic expectation; on-device verification is the
    // trial's job, not the test suite's.
    test('en-060 "is socket three on" -> ANSWER, never a toggle', () {
      final r = run('is socket three on');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 3']);
      expect(r.decision, Decision.execute);
      expect(r.layer, 'grammar');
    });

    test('en-061 bare "socket two" -> the on/off question', () {
      final r = run('socket two');
      expect(r.decision, Decision.clarify);
      expect(r.devices, ['Socket 2']);
      expect(r.spoken, 'Socket 2 — on, off, or status?');
    });

    test('en-062 "hey siri" noise probe -> greeting, no device '
        'action', () {
      final r = run('hey siri');
      expect(r.decision, Decision.respond);
      expect(r.devices, isEmpty);
      expect(r.action == VoiceAction.queryState ||
          r.action == VoiceAction.help, isTrue);
    });

    test('en-063 the freshness pair: turn on, then report (the app '
        'port regression test)', () {
      final after = withState(capture5Home, 'Socket 2', isOn: true);
      final report = RobiNluV4(after).parse('tell me my home status');
      expect(report.spoken, contains('1 is on: Socket 2'));
    });
  });

  group('nothing that worked regresses (capture #5 home)', () {
    test('noise still rejects', () {
      expect(robi.parse('the cat sat on the mat').decision,
          Decision.reject);
    });

    test('exact commands still execute', () {
      final r = robi.parse('turn off light two');
      expect(r.action, VoiceAction.turnOff);
      expect(r.devices, ['Light 2']);
    });

    test('a missing instance still names the real candidates', () {
      final r = robi.parse('socket one');
      expect(r.decision, Decision.clarify);
      expect(r.spoken, contains("I don't have a Socket 1"));
      expect(r.spoken, contains('Socket 2'));
    });
  });
}
