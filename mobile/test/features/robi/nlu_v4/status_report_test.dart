/// Status-report intent tests — capture #3 rows 11-18 and the shapes
/// the user will plausibly say next.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/status_report.dart';
import 'fixtures.dart';

void main() {
  final home = capture3Home; // Socket 3 on, rest off

  ParsedCommand status(String utterance) {
    final r = parseStatusReport(utterance, home);
    expect(r, isNotNull, reason: '"$utterance" must parse as a report');
    expect(r!.action, VoiceAction.queryState);
    expect(r.decision, Decision.execute);
    return r;
  }

  group('captured phrasings (capture #3 rows 11-18)', () {
    test('which device is on -> lists exactly the on devices', () {
      final r = status('tell me which device is on');
      expect(r.reportFilter, 'on');
      expect(r.spoken, contains('Socket 3'));
      expect(r.spoken, isNot(contains('Socket 2')));
    });

    test('which device is off -> lists exactly the off devices', () {
      final r = status('tell me which device is off');
      expect(r.reportFilter, 'off');
      expect(r.spoken, contains('Socket 1'));
      expect(r.spoken, contains('Tv soket'));
      expect(r.spoken, contains('Bedroom light'));
      expect(r.spoken, isNot(contains('Socket 3.')));
    });

    test('bare plural "tell me which devices" -> full report', () {
      final r = status('tell me which devices');
      expect(r.reportFilter, isNull);
      expect(r.spoken, contains('5 devices'));
    });

    test('"tell me all my device status" -> full report', () {
      final r = status('tell me all my device status');
      expect(r.reportFilter, isNull);
      // Capture #17 ("too long, i want short and precise"): the
      // default report names only the ON half; the off half is a
      // count. The off NAMES are one question away (`which are off`).
      expect(r.spoken, contains('Socket 3'));
      expect(r.spoken, isNot(contains('Bedroom light')));
    });
  });

  group('capture #4 rows 8-12 (the home-status cluster)', () {
    test('"tell me my home status" -> full report', () {
      final r = status('tell me my home status');
      expect(r.reportFilter, isNull);
      expect(r.spoken, contains('devices'));
    });

    test('"home status" (short form) -> full report', () {
      final r = status('home status');
      expect(r.reportFilter, isNull);
    });

    test('"all device status" -> full report', () {
      final r = status('all device status');
      expect(r.reportFilter, isNull);
      expect(r.spoken, contains('Socket'));
    });

    test('capture #4 row 11: garbled all-devices request', () {
      final r = status('not only talking to all device that has tell me');
      expect(r.reportFilter, isNull);
      expect(r.spoken, contains('devices'));
    });
  });

  group('plausible next phrasings', () {
    test('give me a status report', () => status('give me a status report'));
    test('status report', () => status('status report'));
    test("what's on", () => status("what's on"));
    test('what is off', () => status('what is off'));
    test('how many devices are on', () {
      final r = status('how many devices are on');
      expect(r.reportCount, isTrue);
      expect(r.spoken, contains('1'));
    });
    test('is anything on', () => status('is anything on'));
    test('show me every device that is on', () {
      final r = status('show me every device that is on');
      expect(r.reportFilter, 'on');
    });

    test('the default report is short and precise (capture #17)', () {
      // The customer's words, 2026-12-23: "updating my home status is
      // too long, i want update me in short and precise way". The
      // v7/v8 report read a capped version of BOTH halves; the v9
      // default names the on half, counts the off half.
      final r = parseStatusReport('tell me all my device status', home);
      expect(r!.spoken,
          'You have 5 devices. 1 is on: Socket 3. The other 4 are off.');
    });

    test('the off names are one question away: "which are off"', () {
      final r = status('which are off');
      expect(r.reportFilter, 'off');
      expect(r.spoken, contains('Bedroom light'));
      expect(r.spoken, isNot(contains('Socket 3.')));
    });

    test('"which are on" mirrors it', () {
      final r = status('which are on');
      expect(r.reportFilter, 'on');
      expect(r.spoken, contains('Socket 3'));
    });

    test('a uniform home gets the three-word report', () {
      final allOff = [
        for (final d in home) Device(d.name, isOn: false),
      ];
      final r = parseStatusReport('tell me my home status', allOff);
      expect(r!.spoken, 'All 5 devices are off.');
      final allOn = [
        for (final d in home) Device(d.name, isOn: true),
      ];
      expect(parseStatusReport('tell me my home status', allOn)!.spoken,
          'All 5 devices are on.');
    });
  });

  group('capture #5 (PR #116): the stats/state family', () {
    // Capture #5 row 3: the recogniser dropped the "us" from
    // "status" — "tell me my home stats" was REJECTED by v4.1 with a
    // perfect hearing on the log. `stats` and `state` now join the
    // status shape; the companion guard is unchanged.
    test('"tell me my home stats" -> full report (was v4.1 reject)',
        () {
      final r = status('tell me my home stats');
      expect(r.reportFilter, isNull);
      expect(r.spoken, contains('5 devices'));
    });

    test('"tell me my device stats" -> full report', () {
      final r = status('tell me my device stats');
      expect(r.reportFilter, isNull);
    });

    test('"all device stats" -> full report', () {
      final r = status('all device stats');
      expect(r.reportFilter, isNull);
    });

    test('"tell me my home state" -> full report', () {
      final r = status('tell me my home state');
      expect(r.reportFilter, isNull);
    });

    test('"give me a stats report" -> full report', () {
      final r = status('give me a stats report');
      expect(r.reportFilter, isNull);
    });
  });

  group('must NOT parse as a status report', () {
    test("what's on the TV is a device question, not a report", () {
      expect(parseStatusReport("what's on the TV", home), isNull);
    });
    test('turn on the bedroom light is a command', () {
      expect(parseStatusReport('turn on the bedroom light', home), isNull);
    });
    test('is socket two on is a single-device question', () {
      expect(parseStatusReport('is socket two on', home), isNull);
    });
    test('a command with "all devices" and "tell me" is NOT a report '
        '(PR #114 marker-shape guard)', () {
      expect(
          parseStatusReport(
              'turn on all devices and tell me when done', home),
          isNull);
    });
    test('socket one status is a device question, not a report', () {
      expect(parseStatusReport('socket one status', home), isNull);
    });
    test('socket one stats is a device question too (companion guard '
        'survives the PR #116 widening)', () {
      expect(parseStatusReport('socket one stats', home), isNull);
    });
  });
}
