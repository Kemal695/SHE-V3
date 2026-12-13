// =============================================================================
// SHE V3 — Plan picker
// =============================================================================
// Matches the approved design: a Monthly/Annual pill, one card per tier with an
// icon, a short tagline, the entitlements it actually grants, a price and one
// action. A "Most Popular" badge marks the cheapest paid tier, and a footer
// explains why upgrading matters. The presentation kit lives in plan_card_v2.dart.
//
// Everything FACTUAL comes from GET /api/v3/plans — the tiers, both prices, and
// the highlights, which the backend derives from each plan's entitlements. Only
// presentation lives in the kit: icons and taglines, which are copy rather than
// data and would be translated with the rest of the UI.
//
// The badge is derived, not configured: "most popular" is the cheapest tier that
// costs something. Pinning it to Basic in code would silently point at the wrong
// card the day the price list changes.
//
// Business tiers arrive with customPricing = true and no prices; they render as
// "Custom" / "Contact Sales" because there is nothing to charge.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'payment_service.dart';
import 'plan_card_v2.dart';
import '../../core/entitlements/entitlement_service.dart';
import '../../l10n/app_localizations.dart';

class PlanPickerScreen extends ConsumerStatefulWidget {
  const PlanPickerScreen({super.key});

  @override
  ConsumerState<PlanPickerScreen> createState() => _PlanPickerScreenState();
}

class _PlanPickerScreenState extends ConsumerState<PlanPickerScreen> {
  late Future<List<Map<String, dynamic>>> _future;
  String _cycle = 'MONTHLY';

  @override
  void initState() {
    super.initState();
    _future = ref.read(paymentServiceProvider).listPlans();
  }

  // ---- presentation helpers -------------------------------------------------

  /// Copy per tier. No numbers live here — those come from the server.
  static const Map<String, String> _taglines = {
    'FREE': 'Perfect for getting started',
    'BASIC': 'More control, more possibilities',
    'STANDARD': 'The complete smart home solution',
    'PREMIUM': 'Everything, without limits',
    'BUSINESS': 'For properties and teams',
  };

  /// The cheapest tier that costs something — the one worth pointing at.
  static String? _mostPopular(List<Map<String, dynamic>> plans) {
    num? best;
    String? bestCode;
    for (final p in plans) {
      if (p['customPricing'] == true) continue;
      final m = p['monthly'];
      if (m is! num || m <= 0) continue;
      if (best == null || m < best) {
        best = m;
        bestCode = (p['code'] ?? '') as String;
      }
    }
    return bestCode;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final annual = _cycle == 'ANNUAL';

    return Scaffold(
      // The V2 kit renders the "Choose a Plan" title in the body; keep the
      // app bar for navigation only so the title is not shown twice.
      appBar: AppBar(titleSpacing: 0),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not load plans.\n${snap.error}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            );
          }

          final plans = snap.data ?? const <Map<String, dynamic>>[];
          if (plans.isEmpty) {
            return Center(
                child: Text(AppLocalizations.of(context)?.noPlansAvailable ??
                    'No plans are available right now'));
          }

          final popular = _mostPopular(plans);
          // Which card is the customer already on? Read from the same
          // entitlements the rest of the app uses — a plan picker that cannot
          // say "you are here" makes the customer compare against a mystery.
          // effectiveTier, not tier: a lapsed Premium customer is effectively on
          // Free, and the picker must say "you are here" on the Free card.
          final currentPlan = ref.watch(entitlementsProvider).valueOrNull?.plan;
          final currentTier = currentPlan?.effectiveTier.isNotEmpty == true
              ? currentPlan!.effectiveTier
              : currentPlan?.tier;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              PlanPickerHeaderV2(
                title: AppLocalizations.of(context)?.chooseAPlan ??
                    'Choose a Plan',
              ),
              const SizedBox(height: 18),
              BillingCycleToggleV2(
                annual: annual,
                onChanged: (v) =>
                    setState(() => _cycle = v ? 'ANNUAL' : 'MONTHLY'),
              ),
              const SizedBox(height: 18),
              for (final p in plans) ...[
                PlanCardV2(
                  plan: p,
                  annual: annual,
                  featured: popular != null && p['code'] == popular,
                  isCurrent:
                      currentTier != null && currentTier == (p['tier'] ?? ''),
                  subtitle: _taglines[(p['tier'] ?? '') as String],
                  onChoose: () =>
                      context.push('/payments/${p['code']}?cycle=$_cycle'),
                  onContactSales: () => _contactSales(context),
                ),
                const SizedBox(height: 18),
              ],
              const SizedBox(height: 4),
              WhyUpgradeBannerV2(
                message: annual
                    ? 'Annual billing is 30% cheaper — twelve months for the price of ten.'
                    : 'More devices, more automations, and Robi doing the work for you.',
              ),
            ],
          );
        },
      ),
    );
  }

  /// Business tiers are quoted, not bought — reuse the picker's existing
  /// contact-sales dialog from the V2 card.
  void _contactSales(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
            AppLocalizations.of(context)?.businessPlans ?? 'Business plans'),
        content: Text(
          AppLocalizations.of(context)?.businessPlansBody ??
              'Business tiers are quoted per property. Contact the SHE team and we '
                  'will size a plan for your buildings and devices.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(AppLocalizations.of(context)?.close ?? 'Close'),
          ),
        ],
      ),
    );
  }
}
