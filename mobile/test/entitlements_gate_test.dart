import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/core/entitlements/entitlement_service.dart';

/// The client-side gate must not treat a key the server omitted as allowed
/// once the server has told us which plan the customer is on.
///
/// Before 2026-12-10 `/me/entitlements` only listed keys the plan defined. The
/// Free plan has no `voice.wake_word` row, so the key was absent, and
/// `allows()` read the absence as "unknown feature — let it through". A Free
/// customer could switch Robi's hands-free wake word on. The server now
/// publishes the whole catalog, and the plan block is the marker that tells the
/// client the payload is complete.
void main() {
  group('Entitlements.allows with a complete payload', () {
    const plan = PlanInfo(
      id: 'plan_free',
      tier: 'FREE',
      name: 'Free',
      effectiveTier: 'FREE',
      isFree: true,
    );

    test('an absent key is denied when the plan block is present', () {
      const ents = Entitlements({}, plan, []);
      expect(ents.allows('voice.wake_word'), isFalse);
      expect(ents.hasRoom('voice.max_custom_commands'), isFalse);
    });

    test('a published key keeps its own verdict', () {
      const ents = Entitlements({
        'voice.manual_control': Entitlement(key: 'voice.manual_control', value: true),
        'voice.wake_word': Entitlement(
          key: 'voice.wake_word',
          value: false,
          lockedReason: 'PLAN',
        ),
      }, plan, []);
      expect(ents.allows('voice.manual_control'), isTrue);
      expect(ents.allows('voice.wake_word'), isFalse);
    });

    test('a boolean the plan grants is allowed', () {
      const ents = Entitlements({
        'voice.wake_word': Entitlement(key: 'voice.wake_word', value: true),
      }, plan, []);
      expect(ents.allows('voice.wake_word'), isTrue);
    });
  });

  group('Entitlements.allows with an older backend', () {
    test('no plan block keeps the fail-open behaviour', () {
      const ents = Entitlements({}, null, []);
      expect(ents.allows('voice.wake_word'), isTrue);
      expect(ents.hasRoom('voice.max_custom_commands'), isTrue);
    });
  });
}
