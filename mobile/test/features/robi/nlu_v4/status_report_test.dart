/// Status-report intent tests — capture #3 rows 11-18 and the shapes
/// the user will plausibly say next.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'fixtures.dart';
import 'package:she_mobile/features/robi/nlu_v4/status_report.dart';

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
      expect(r.spoken, contains('Socket 3'));
      expect(r.spoken, contains('Bedroom light'));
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

    test('everything on -> spoken says every on device by name', () {
      final r = parseStatusReport('tell me all my device status', home);
      expect(r!.spoken,
          'You have 5 devices. 1 is on: Socket 3. '
          '4 are off: Socket 1, Socket 2, Tv soket and Bedroom light.');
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
  });
}
