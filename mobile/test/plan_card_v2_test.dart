// =============================================================================
// SHE V3 — plan_card_v2 widget tests
// -----------------------------------------------------------------------------
// Pins the redesign contract of the kit in plan_card_v2.dart:
//   * Free plan        -> "Free" price, no purchase button on the current tier
//   * Paid plan        -> "400 ETB / month" (unit always named), CTA fires
//   * customPricing    -> "Custom per year" + Contact Sales (B2B mockup)
//   * featured         -> ribbon on top of the card
//   * toggle           -> annual flips the price and the "/ year" suffix
// The widget consumes the plan-map shape the picker already provides, so the
// fixtures below are exactly what /payments/plans answers.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:she_mobile/features/payments/plan_card_v2.dart';

const _free = {
  'code': 'B2C_FREE',
  'tier': 'FREE',
  'name': 'Free',
  'monthly': 0,
  'annual': 0,
  'customPricing': false,
  'highlights': ['5 devices', '2 scenes', '2 members'],
};

const _basic = {
  'code': 'B2C_BASIC',
  'tier': 'BASIC',
  'name': 'Basic',
  'monthly': 400,
  'annual': 3360,
  'customPricing': false,
  'highlights': ['15 devices', '5 automations', '4 members'],
};

const _b2b = {
  'code': 'B2B_100',
  'tier': 'BUSINESS_100',
  'name': 'Business 100 devices',
  'monthly': 5500,
  'annual': 55000,
  'customPricing': true,
  'highlights': [
    '100 devices',
    'Unlimited automations',
    'Custom voice commands'
  ],
};

Widget _wrap(Widget child) => MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 400,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: child,
          ),
        ),
      ),
    );

void main() {
  testWidgets('free plan: Free price, current tier has no purchase CTA',
      (tester) async {
    await tester.pumpWidget(_wrap(PlanCardV2(
      plan: _free,
      annual: false,
      isCurrent: true,
      onChoose: () {},
    )));

    // The plan is named "Free" and its price is "Free" — two Text widgets.
    expect(find.text('Free'), findsNWidgets(2));
    expect(find.text('/ month'), findsOneWidget);
    expect(find.text('Current plan'), findsNWidgets(2)); // chip + button
    expect(find.text('Choose Free'), findsNothing);
  });

  testWidgets(
      'free plan: not on it yet still shows Included, not a purchase CTA',
      (tester) async {
    await tester.pumpWidget(_wrap(PlanCardV2(
      plan: _free,
      annual: false,
      isCurrent: false,
      onChoose: () {},
    )));

    expect(find.text('Included'), findsOneWidget);
    expect(find.text('Choose Free'), findsNothing);
    final button = tester.widget<OutlinedButton>(find.byType(OutlinedButton));
    expect(button.onPressed, isNull);
  });

  testWidgets('paid plan: unit is part of the price and CTA fires',
      (tester) async {
    var chosen = false;
    await tester.pumpWidget(_wrap(PlanCardV2(
      plan: _basic,
      annual: false,
      isCurrent: false,
      onChoose: () => chosen = true,
    )));

    expect(find.text('400 ETB'), findsOneWidget);
    expect(find.text('/ month'), findsOneWidget);
    expect(find.text('Choose Basic'), findsOneWidget);

    await tester.tap(find.text('Choose Basic'));
    expect(chosen, isTrue);
  });

  testWidgets('annual flag flips price and suffix', (tester) async {
    await tester.pumpWidget(_wrap(PlanCardV2(
      plan: _basic,
      annual: true,
      isCurrent: false,
      onChoose: () {},
    )));

    expect(find.text('3,360 ETB'), findsNothing); // raw, unformatted
    expect(find.text('3360 ETB'), findsOneWidget);
    expect(find.text('/ year'), findsOneWidget);
  });

  testWidgets(
      'customPricing plan renders the B2B mockup: Custom + Contact Sales',
      (tester) async {
    var contacted = false;
    await tester.pumpWidget(_wrap(PlanCardV2(
      plan: _b2b,
      annual: true,
      isCurrent: false,
      onChoose: () {},
      onContactSales: () => contacted = true,
    )));

    expect(find.text('Custom'), findsOneWidget);
    expect(find.text('per year'), findsOneWidget);
    expect(find.text('Contact Sales'), findsOneWidget);

    await tester.tap(find.text('Contact Sales'));
    expect(contacted, isTrue);
  });

  testWidgets('featured plan shows the Most Popular ribbon', (tester) async {
    await tester.pumpWidget(_wrap(PlanCardV2(
      plan: _basic,
      annual: false,
      isCurrent: false,
      featured: true,
      onChoose: () {},
    )));

    expect(find.text('Most Popular'), findsOneWidget);
    // The featured card still works as a normal card.
    expect(find.text('Choose Basic'), findsOneWidget);
  });

  testWidgets('billing cycle toggle fires with the new value', (tester) async {
    bool? annual;
    await tester.pumpWidget(_wrap(BillingCycleToggleV2(
      annual: false,
      onChanged: (v) => annual = v,
      savingsLabel: '-17%',
    )));

    expect(find.text('Monthly'), findsOneWidget);
    expect(find.text('Annual'), findsOneWidget);

    await tester.tap(find.text('Annual'));
    expect(annual, isTrue);
  });

  testWidgets('why-upgrade banner renders title and message', (tester) async {
    await tester
        .pumpWidget(_wrap(const WhyUpgradeBannerV2(title: 'Why Upgrade?')));
    expect(find.text('Why Upgrade?'), findsOneWidget);
    expect(find.textContaining('smarter living'), findsOneWidget);
  });
}
