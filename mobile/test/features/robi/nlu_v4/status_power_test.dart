/// Status-report power source tests — capture #25/#26.
///
/// Customer's hardware rule: a light's status must come from the AC feedback
/// circuit (`reported_value`), not the commanded relay state (`last_value`),
/// while sockets keep the relay-state contract from capture #17.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/status_power.dart';

void main() {
  group('statusPowerState — lights follow the feedback circuit', () {
    test('commanded ON but feedback OFF reports OFF (lamp never energised)', () {
      expect(
        statusPowerState(
          deviceName: 'Light 1',
          lastValue: true,
          reportedValue: false,
        ),
        isFalse,
      );
    });

    test('commanded OFF but feedback ON reports ON (wall switch flip)', () {
      expect(
        statusPowerState(
          deviceName: 'Light 16',
          lastValue: false,
          reportedValue: true,
        ),
        isTrue,
      );
    });

    test('both agree -> that state', () {
      expect(
        statusPowerState(
          deviceName: 'Light 4',
          lastValue: true,
          reportedValue: true,
        ),
        isTrue,
      );
      expect(
        statusPowerState(
          deviceName: 'Light 4',
          lastValue: false,
          reportedValue: false,
        ),
        isFalse,
      );
    });

    test('falls back to lastValue only when no feedback report exists', () {
      expect(
        statusPowerState(deviceName: 'Light 2', lastValue: true),
        isTrue,
      );
      expect(
        statusPowerState(deviceName: 'Light 2', lastValue: false),
        isFalse,
      );
    });

    test('classification is by hardware deviceName prefix, case-insensitive', () {
      // Socket 1 (hardware name) keeps the relay contract even if the user
      // renames its display to "bedroom light".
      expect(
        statusPowerState(
          deviceName: 'Socket 1',
          lastValue: true,
          reportedValue: false,
        ),
        isTrue,
      );
      // Light 1 (hardware name) keeps the feedback contract, even lowercase.
      expect(
        statusPowerState(
          deviceName: 'light 1',
          lastValue: true,
          reportedValue: false,
        ),
        isFalse,
      );
    });
  });

  group('statusPowerState — sockets keep the relay-state contract', () {
    test('commanded ON with lagging reported OFF reports ON (capture #17)', () {
      expect(
        statusPowerState(
          deviceName: 'Socket 5',
          lastValue: true,
          reportedValue: false,
        ),
        isTrue,
      );
    });

    test('commanded OFF with lagging reported ON reports OFF', () {
      expect(
        statusPowerState(
          deviceName: 'Socket 8',
          lastValue: false,
          reportedValue: true,
        ),
        isFalse,
      );
    });

    test('falls back to reportedValue when lastValue is absent', () {
      expect(
        statusPowerState(deviceName: 'Socket 3', reportedValue: true),
        isTrue,
      );
    });

    test('accepts numeric / string JSONB values', () {
      expect(
        statusPowerState(
          deviceName: 'Light 1',
          lastValue: true,
          reportedValue: 0,
        ),
        isFalse,
      );
      expect(
        statusPowerState(
          deviceName: 'Socket 2',
          lastValue: 'true',
          reportedValue: 'false',
        ),
        isTrue,
      );
    });

    test('null when neither reading carries a value', () {
      expect(statusPowerState(deviceName: 'Light 1'), isNull);
      expect(statusPowerState(deviceName: 'Socket 1'), isNull);
    });
  });
}
