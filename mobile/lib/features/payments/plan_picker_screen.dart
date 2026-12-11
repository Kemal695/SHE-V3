// =============================================================================
// SHE V3 — Plan picker
// =============================================================================
// Matches the approved design: a Monthly/Annual pill, one card per tier with an
// icon, a short tagline, the entitlements it actually grants, a price and one
// action. A "Most Popular" badge marks the cheapest paid tier, and a footer
// explains why upgrading matters.
//
// Everything FACTUAL comes from GET /api/v3/plans — the tiers, both prices, and
// the highlights, which the backend derives from each plan's entitlements. Only
// presentation lives here: icons and taglines, which are copy rather than data
// and would be translated with the rest of the UI.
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

  static IconData _iconFor(String tier) {
    switch (tier) {
      case 'FREE':
        return Icons.home_rounded;
      case 'BASIC':
        return Icons.bolt_rounded;
      case 'STANDARD':
        return Icons.shield_rounded;
      case 'PREMIUM':
        return Icons.workspace_premium_rounded;
      default:
        return Icons.apartment_rounded;
    }
  }

  /// "400 ETB" / "Custom" / "Free". The currency is part of the label: a bare
  /// number next to "per month" reads like a price in an unknown unit.
  static String _money(Object? raw, {required bool custom}) {
    if (custom) return 'Custom';
    if (raw == null) return '—';
    final n = raw is num ? raw : num.tryParse(raw.toString());
    if (n == null) return 'Custom';
    if (n == 0) return 'Free';
    final value = n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(2);
    return '$value ETB';
  }

  static bool _isFree(Map<String, dynamic> p) {
    if (p['customPricing'] == true) return false;
    final m = p['monthly'];
    return m == null || (m is num && m == 0);
  }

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
      appBar: AppBar(
          title: Text(AppLocalizations.of(context)?.chooseAPlan ?? 'Choose a Plan'),
          titleSpacing: 0),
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
          final currentPlan =
              ref.watch(entitlementsProvider).valueOrNull?.plan;
          final currentTier =
              currentPlan?.effectiveTier.isNotEmpty == true
                  ? currentPlan!.effectiveTier
                  : currentPlan?.tier;

          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
            children: [
              Text(
                'Unlock more features and get the most out of SHE',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 14),
              _CycleToggle(
                annual: annual,
                onChanged: (v) =>
                    setState(() => _cycle = v ? 'ANNUAL' : 'MONTHLY'),
              ),
              const SizedBox(height: 18),
              for (final p in plans) ...[
                _PlanCard(
                  plan: p,
                  annual: annual,
                  price: _money(annual ? p['annual'] : p['monthly'], custom: p['customPricing'] == true),
                  isFree: _isFree(p),
                  isCustom: p['customPricing'] == true,
                  featured: popular != null && p['code'] == popular,
                  isCurrent: currentTier != null && currentTier == (p['tier'] ?? ''),
                  tagline: _taglines[(p['tier'] ?? '') as String] ?? '',
                  icon: _iconFor((p['tier'] ?? '') as String),
                  onChoose: () =>
                      context.push('/payments/${p['code']}?cycle=$_cycle'),
                ),
                const SizedBox(height: 14),
              ],
              const SizedBox(height: 4),
              _WhyUpgrade(annual: annual),
            ],
          );
        },
      ),
    );
  }
}

// ---- cycle toggle ------------------------------------------------------------

class _CycleToggle extends StatelessWidget {
  const _CycleToggle({required this.annual, required this.onChanged});

  final bool annual;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(30),
      ),
      child: Row(
        children: [
          _segment(context, 'Monthly', !annual, () => onChanged(false)),
          _segment(context, 'Annual', annual, () => onChanged(true)),
        ],
      ),
    );
  }

  Widget _segment(
    BuildContext context,
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    final theme = Theme.of(context);
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: selected ? theme.colorScheme.surface : Colors.transparent,
            borderRadius: BorderRadius.circular(26),
          ),
          child: Center(
            child: Text(
              label,
              style: theme.textTheme.bodyMedium?.copyWith(
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                color: selected
                    ? theme.colorScheme.onSurface
                    : theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ---- one plan ----------------------------------------------------------------

class _PlanCard extends StatelessWidget {
  const _PlanCard({
    required this.plan,
    required this.annual,
    required this.price,
    required this.isFree,
    required this.isCustom,
    required this.featured,
    required this.isCurrent,
    required this.tagline,
    required this.icon,
    required this.onChoose,
  });

  final Map<String, dynamic> plan;
  final bool annual;
  final String price;
  final bool isFree;
  final bool isCustom;
  final bool featured;

  /// The customer is already on this tier — the card says so and its action
  /// becomes a label instead of a second purchase button.
  final bool isCurrent;
  final String tagline;
  final IconData icon;
  final VoidCallback onChoose;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    final highlights = plan['highlights'] is List
        ? (plan['highlights'] as List)
        : const [];

    final card = Container(
      decoration: BoxDecoration(
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: featured ? primary : theme.dividerColor.withValues(alpha: 0.35),
          width: featured ? 1.6 : 1,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(16, 18, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: primary.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(icon, color: primary, size: 27),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      (plan['name'] ?? '') as String,
                      style: theme.textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w700),
                    ),
                    if (isCurrent) ...[
                      const SizedBox(height: 2),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          AppLocalizations.of(context)?.currentPlan ??
                              'Current plan',
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: theme.colorScheme.primary,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                    if (tagline.isNotEmpty)
                      Text(
                        tagline,
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    price,
                    style: theme.textTheme.titleLarge?.copyWith(
                      color: primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  if (!isCustom)
                    Text(
                      annual ? 'per year' : 'per month',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                ],
              ),
            ],
          ),
          if (highlights.isNotEmpty) ...[
            const SizedBox(height: 14),
            Divider(height: 1, color: theme.dividerColor.withValues(alpha: 0.35)),
            const SizedBox(height: 12),
            for (final h in highlights.take(5))
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Icon(Icons.check_rounded, size: 16, color: primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(h.toString(), style: theme.textTheme.bodyMedium),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 12),
          SizedBox(width: double.infinity, child: _action(context, theme, primary)),
        ],
      ),
    );

    if (!featured) return card;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(padding: const EdgeInsets.only(top: 10), child: card),
        Positioned(
          top: 0,
          left: 16,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: primary,
              borderRadius: BorderRadius.circular(20),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.star_rounded, size: 13, color: Colors.white),
                SizedBox(width: 4),
                Text(
                  'Most Popular',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _action(BuildContext context, ThemeData theme, Color primary) {
    if (isCurrent) {
      return OutlinedButton.icon(
        onPressed: null,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: Text(AppLocalizations.of(context)?.currentPlan ??
            'Current plan'),
      );
    }
    if (isCustom) {
      return OutlinedButton.icon(
        onPressed: () => _contactSales(context),
        icon: const Icon(Icons.mail_outline_rounded, size: 18),
        label: Text(AppLocalizations.of(context)?.contactSales ?? 'Contact Sales'),
      );
    }
    if (isFree) {
      // Nothing to buy — the customer is already on it.
      return OutlinedButton.icon(
        onPressed: null,
        icon: const Icon(Icons.check_rounded, size: 18),
        label: Text(AppLocalizations.of(context)?.included ?? 'Included'),
      );
    }

    final label =
        AppLocalizations.of(context)?.choosePlan(plan['name'].toString()) ?? 'Choose ${plan['name']}';
    final child = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(label),
        const SizedBox(width: 6),
        const Icon(Icons.arrow_forward_rounded, size: 18),
      ],
    );
    return featured
        ? FilledButton(onPressed: onChoose, child: child)
        : OutlinedButton(onPressed: onChoose, child: child);
  }

  void _contactSales(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppLocalizations.of(context)?.businessPlans ?? 'Business plans'),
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

// ---- footer ------------------------------------------------------------------

class _WhyUpgrade extends StatelessWidget {
  const _WhyUpgrade({required this.annual});

  final bool annual;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.primary,
            theme.colorScheme.primary.withValues(alpha: 0.72),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          const Icon(Icons.rocket_launch_rounded, color: Colors.white, size: 32),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Why upgrade?',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                    fontSize: 16,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  annual
                      ? 'Annual billing is 30% cheaper — twelve months for the '
                          'price of ten.'
                      : 'More devices, more automations, and Robi doing the work '
                          'for you.',
                  style: const TextStyle(color: Colors.white70, fontSize: 13),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
