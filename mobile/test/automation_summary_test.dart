// =============================================================================
// SHE V3 — Automation summary tests
// =============================================================================
// The wizard's live banner is this function's only job: turn the draft into a
// sentence the user can verify. These tests pin the wording for every trigger
// type, the repeat variants, the location radius, the device-condition
// comparators and the action list joining — so a wording regression is caught
// before it reaches the screen.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/automations/automation_service.dart'
    show AutomationTriggerType;
import 'package:she_mobile/features/automations/automation_summary.dart';

void main() {
  group('describeAutomationDraft', () {
    test('manual trigger reads "When you tap Run"', () {
      final r = describeAutomationDraft(
        when: const AutomationWhen(kind: AutomationTriggerType.manual),
        actions: const [AutomationThen('turn on Bedroom light')],
      );
      expect(r!.when, 'When you tap Run');
      expect(r.then, 'turn on Bedroom light');
    });

    test('schedule trigger includes repeat and zero-padded time', () {
      final r = describeAutomationDraft(
        when: const AutomationWhen(
          kind: AutomationTriggerType.schedule,
          hour: 18,
          minute: 5,
          repeat: 'weekdays',
        ),
        actions: const [AutomationThen('turn off Socket 2')],
      );
      expect(r!.when, 'Weekdays at 18:05');
    });

    test('sunrise and sunset schedules drop the clock time', () {
      final sunrise = describeAutomationDraft(
        when: const AutomationWhen(
            kind: AutomationTriggerType.schedule, sunrise: true),
        actions: const [],
      );
      final sunset = describeAutomationDraft(
        when: const AutomationWhen(
            kind: AutomationTriggerType.schedule,
            sunrise: true,
            solarEvent: 'sunset'),
        actions: const [],
      );
      expect(sunrise!.when, 'At sunrise');
      expect(sunset!.when, 'At sunset');
    });

    test('location trigger names arrive or leave and the radius', () {
      final arrive = describeAutomationDraft(
        when: const AutomationWhen(
            kind: AutomationTriggerType.location, radiusM: 150),
        actions: const [],
      );
      final leave = describeAutomationDraft(
        when: const AutomationWhen(
            kind: AutomationTriggerType.location,
            locationMode: 'leave',
            radiusM: 0),
        actions: const [],
      );
      expect(arrive!.when, 'When you arrive home (within 150 m)');
      expect(leave!.when, 'When you leave home');
    });

    test('device trigger describes the watched device, param and state', () {
      final power = describeAutomationDraft(
        when: const AutomationWhen(
          kind: AutomationTriggerType.nodeState,
          sourceDeviceName: 'Hall motion',
          triggerValue: true,
        ),
        actions: const [],
      );
      final sensor = describeAutomationDraft(
        when: const AutomationWhen(
          kind: AutomationTriggerType.nodeState,
          sourceDeviceName: 'DHT22',
          sourceParam: 'Temperature',
          comparator: '>',
          valueText: '30',
        ),
        actions: const [],
      );
      expect(power!.when, 'When Hall motion turns on');
      expect(sensor!.when, 'When DHT22 Temperature rises above 30');
    });

    test('device trigger without a device stays generic instead of empty', () {
      final r = describeAutomationDraft(
        when: const AutomationWhen(kind: AutomationTriggerType.nodeState),
        actions: const [],
      );
      expect(r!.when, 'When a device changes');
    });

    test('actions are joined with commas and a final "and"', () {
      final r = describeAutomationDraft(
        when: const AutomationWhen(kind: AutomationTriggerType.manual),
        actions: const [
          AutomationThen('turn on Bedroom light'),
          AutomationThen('turn off Socket 2'),
          AutomationThen('dim Living room to 40%'),
        ],
      );
      expect(r!.then,
          'turn on Bedroom light, turn off Socket 2 and dim Living room to 40%');
    });

    test('no actions yields the "choose what happens" placeholder', () {
      final r = describeAutomationDraft(
        when: const AutomationWhen(kind: AutomationTriggerType.manual),
        actions: const [],
      );
      expect(r!.then, 'choose what happens');
    });
  });

  group('comparator words', () {
    test('every supported comparator has a human phrase', () {
      const cases = {
        '==': 'equals',
        '!=': 'does not equal',
        '>': 'rises above',
        '<': 'drops below',
        '>=': 'reaches',
        '<=': 'falls to',
      };
      for (final entry in cases.entries) {
        final r = describeAutomationDraft(
          when: AutomationWhen(
            kind: AutomationTriggerType.nodeState,
            sourceDeviceName: 'DHT22',
            sourceParam: 'Temperature',
            comparator: entry.key,
            valueText: '25',
          ),
          actions: const [],
        );
        expect(r!.when, 'When DHT22 Temperature ${entry.value} 25',
            reason: 'comparator ${entry.key}');
      }
    });
  });
}
