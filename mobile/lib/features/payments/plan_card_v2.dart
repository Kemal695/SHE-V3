// =============================================================================
// SHE V3 — Plan picker redesign kit (plan_card_v2)
// =============================================================================
// The mockup-driven restyle of the "Choose a Plan" screen (2026-12-13):
// gradient cards with an icon thumb, a "Most Popular" ribbon on the featured
// plan, a 2-column benefit grid, a price row that always names the unit
// ("400 ETB / month"), a segmented Monthly/Annual toggle and the
// "Why Upgrade?" banner. B2C and B2B audiences get the same card: a
// customPricing plan (B2B_*) renders "Custom per year" + a Contact Sales
// button, exactly like the mockups.
//
// This file is a SELF-CONTAINED widget kit — it deliberately has no imports
// beyond the Flutter SDK, so it can land as one patch and cannot break
// against app-internal APIs. It consumes exactly the plan-map shape the
// picker already uses (proven by the plans-benefits series):
//
//   p['code']           'B2C_BASIC'
//   p['tier']           'BASIC'
//   p['name']           'Basic'            (optional, falls back to tier)
//   p['monthly']        400                (num or String)
//   p['annual']         3360               (num or String)
//   p['customPricing']  true               (B2B custom-priced plans)
//   p['highlights']     ['15 devices', …]  (optional List<String> — the
//                                           same entitlement-derived rows
//                                           /payments/quote carries)
//
// Wiring (see PLAN-PICKER-REDESIGN.md): swap the private _PlanCard call in
// plan_picker_screen.dart for PlanCardV2, keep your onChoose logic, and
// pass _contactSales for customPricing plans. Optional: PlanPickerHeaderV2,
// BillingCycleToggleV2 and WhyUpgradeBannerV2 around the list.
//
// Colors follow the app theme (colorScheme) with translucent layering, so
// the card reads correctly in both light and dark mode; the featured accent
// and the ribbon match the approved mockups.
// =============================================================================

import 'package:flutter/material.dart';

// ── public widget kit ─────────────────────────────────────────────────────────

/// Screen title block: "Choose a Plan" + subtitle, as in the mockups.
class PlanPickerHeaderV2 extends StatelessWidget {
  const PlanPickerHeaderV2({
    super.key,
    this.title = 'Choose a Plan',
    this.subtitle = 'Unlock more features and get the best out of SHE',
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 8),
        Text(
          title,
          textAlign: TextAlign.center,
          style: theme.textTheme.headlineSmall
              ?.copyWith(fontWeight: FontWeight.w800, letterSpacing: .2),
        ),
        const SizedBox(height: 6),
        Text(
          subtitle,
          textAlign: TextAlign.center,
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.textTheme.bodySmall?.color?.withValues(alpha: .65),
          ),
        ),
      ],
    );
  }
}

/// Segmented Monthly / Annual pill. [onChanged] fires on every flip.
class BillingCycleToggleV2 extends StatelessWidget {
  const BillingCycleToggleV2({
    super.key,
    required this.annual,
    required this.onChanged,
    this.annualLabel = 'Annual',
    this.monthlyLabel = 'Monthly',
    this.savingsLabel,
  });

  final bool annual;
  final ValueChanged<bool> onChanged;
  final String annualLabel;
  final String monthlyLabel;

  /// e.g. '−17%' — rendered inside the annual segment when present.
  final String? savingsLabel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: theme.colorScheme.onSurface.withValues(alpha: .06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: theme.colorScheme.onSurface.withValues(alpha: .08),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _segment(
              context,
              label: monthlyLabel,
              selected: !annual,
              onTap: () => onChanged(false),
            ),
            _segment(
              context,
              label: annualLabel,
              selected: annual,
              onTap: () => onChanged(true),
              badge: savingsLabel,
            ),
          ],
        ),
      ),
    );
  }

  Widget _segment(
    BuildContext context, {
    required String label,
    required bool selected,
    required VoidCallback onTap,
    String? badge,
  }) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? primary : Colors.transparent,
          borderRadius: BorderRadius.circular(999),
        ),
        child: Row(
          children: [
            Text(
              label,
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.w600,
                color: selected
                    ? theme.colorScheme.onPrimary
                    : theme.textTheme.labelMedium?.color?.withValues(alpha: .7),
              ),
            ),
            if (badge != null) ...[
              const SizedBox(width: 6),
              Text(
                badge,
                style: theme.textTheme.labelSmall?.copyWith(
                  color: selected ? theme.colorScheme.onPrimary : primary,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One plan card. B2C and B2B renderings differ only by customPricing:
/// custom-priced plans (B2B_*) show "Custom per year" + Contact Sales.
class PlanCardV2 extends StatelessWidget {
  const PlanCardV2({
    super.key,
    required this.plan,
    required this.annual,
    required this.onChoose,
    required this.isCurrent,
    this.featured = false,
    this.onContactSales,
    this.subtitle,
    this.ribbonLabel = 'Most Popular',
    this.b2bRibbonLabel = 'Recommended',
  });

  /// The plan map exactly as the picker list already provides it.
  final Map<String, dynamic> plan;

  /// Whether the annual price is shown (shared toggle state).
  final bool annual;

  /// The card CTA: your existing choose/checkout callback.
  final VoidCallback onChoose;

  /// The customer is on this tier already (effectiveTier, see 0003).
  final bool isCurrent;

  /// The "Most Popular" / "Recommended" ribbon shows on this card.
  final bool featured;

  /// For customPricing plans — your existing contact-sales flow.
  final VoidCallback? onContactSales;

  /// Short line under the plan name; defaults to a per-audience tagline.
  final String? subtitle;

  final String ribbonLabel;
  final String b2bRibbonLabel;

  // ── plan-map accessors (defensive: backend shapes evolve) ──────────────────

  String get _code => (plan['code'] ?? '').toString();

  bool get _isCustom => plan['customPricing'] == true;

  /// Nothing to buy on the free tier — keep the old picker's "Included"
  /// state instead of offering a checkout for a zero-price plan.
  bool get _isFree {
    if (_isCustom) return false;
    final m = plan['monthly'];
    return m == null || (m is num && m == 0);
  }

  String get _name {
    final n = plan['name'];
    if (n is String && n.trim().isNotEmpty) return n.trim();
    final t = (plan['tier'] ?? '').toString();
    if (t.isEmpty) return _code;
    return t[0] + t.substring(1).toLowerCase();
  }

  bool get _isB2B => _code.startsWith('B2B_') || _isCustom;

  List<String> get _highlights {
    final h = plan['highlights'];
    if (h is List) {
      return h.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
    }
    return const [];
  }

  IconData get _icon {
    final code = _code;
    if (code.startsWith('B2B_')) {
      if (code.contains('UNLIMITED')) return Icons.all_inclusive_rounded;
      if (code.contains('1000')) return Icons.apartment_rounded;
      return Icons.home_work_rounded;
    }
    switch (code) {
      case 'B2C_BASIC':
        return Icons.rocket_launch_rounded;
      case 'B2C_STANDARD':
        return Icons.landscape_rounded;
      case 'B2C_PREMIUM':
        return Icons.workspace_premium_rounded;
      case 'B2C_FAMILY':
        return Icons.family_restroom_rounded;
      case 'B2C_FREE':
      default:
        return Icons.home_rounded;
    }
  }

  String get _defaultSubtitle {
    if (_isB2B) {
      if (_code.contains('UNLIMITED')) return 'Enterprise & SLA';
      if (_code.contains('1000')) return 'Multi-property portfolios';
      return 'Small buildings & single tenants';
    }
    switch (_code) {
      case 'B2C_BASIC':
        return 'Everyday comfort on autopilot';
      case 'B2C_STANDARD':
        return 'Your whole home, fully wired';
      case 'B2C_PREMIUM':
        return 'The full smart home';
      case 'B2C_FAMILY':
        return 'Premium for the whole household';
      case 'B2C_FREE':
      default:
        return 'Start smart, stay in control';
    }
  }

  /// Same rules as the picker's `_money`: 0 = Free, customPricing = Custom,
  /// otherwise "400 ETB" (trailing zeros trimmed).
  String get _price {
    if (_isCustom) return 'Custom';
    final raw = annual ? plan['annual'] : plan['monthly'];
    if (raw == null) return '—';
    final n = raw is num ? raw : num.tryParse(raw.toString());
    if (n == null) return 'Custom';
    if (n == 0) return 'Free';
    final v =
        n == n.roundToDouble() ? n.toStringAsFixed(0) : n.toStringAsFixed(2);
    return '$v ETB';
  }

  String get _per => _isCustom
      ? 'per year'
      : annual
          ? '/ year'
          : '/ month';

  // ── build ───────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(22),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: featured
                  ? [
                      primary.withValues(alpha: .32),
                      primary.withValues(alpha: .10),
                    ]
                  : [
                      theme.colorScheme.onSurface.withValues(alpha: .09),
                      theme.colorScheme.onSurface.withValues(alpha: .045),
                    ],
            ),
            border: Border.all(
              color: featured
                  ? primary.withValues(alpha: .65)
                  : theme.colorScheme.onSurface.withValues(alpha: .12),
              width: 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _head(theme, primary),
              const SizedBox(height: 14),
              Row(
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    _price,
                    style: theme.textTheme.headlineSmall?.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    _per,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.textTheme.bodySmall?.color
                          ?.withValues(alpha: .65),
                    ),
                  ),
                ],
              ),
              if (_highlights.isNotEmpty) ...[
                const SizedBox(height: 12),
                _benefitGrid(theme, primary),
              ],
              const SizedBox(height: 16),
              _cta(theme, primary),
            ],
          ),
        ),
        if (featured)
          Positioned(
            top: -11,
            left: 0,
            right: 0,
            child: Center(child: _ribbon(theme)),
          ),
      ],
    );
  }

  Widget _ribbon(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFFFFB020), Color(0xFFFF8E3C)],
        ),
        borderRadius: BorderRadius.circular(999),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFFFF9628).withValues(alpha: .4),
            blurRadius: 16,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Text(
        _isB2B ? b2bRibbonLabel : ribbonLabel,
        style: theme.textTheme.labelSmall?.copyWith(
          color: const Color(0xFF4A2800),
          fontWeight: FontWeight.w800,
          letterSpacing: .6,
        ),
      ),
    );
  }

  Widget _head(ThemeData theme, Color primary) {
    return Row(
      children: [
        Container(
          width: 46,
          height: 46,
          decoration: BoxDecoration(
            color: theme.colorScheme.onSurface.withValues(alpha: .10),
            borderRadius: BorderRadius.circular(15),
            border: Border.all(
              color: theme.colorScheme.onSurface.withValues(alpha: .10),
            ),
          ),
          child: Icon(
            _icon,
            size: 24,
            color: featured ? const Color(0xFFFFD27D) : primary,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _name,
                style: theme.textTheme.titleMedium
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 2),
              Text(
                subtitle ?? _defaultSubtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color:
                      theme.textTheme.bodySmall?.color?.withValues(alpha: .60),
                ),
              ),
            ],
          ),
        ),
        if (isCurrent)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3.5),
            decoration: BoxDecoration(
              color: const Color(0xFF7FD1A8).withValues(alpha: .10),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: const Color(0xFF7FD1A8).withValues(alpha: .45),
              ),
            ),
            child: Text(
              'Current plan',
              style: theme.textTheme.labelSmall?.copyWith(
                color: const Color(0xFF7FD1A8),
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
      ],
    );
  }

  /// Two-column grid of entitlement-derived rows ("15 devices", …),
  /// the same content /payments/quote already publishes as highlights.
  Widget _benefitGrid(ThemeData theme, Color primary) {
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 12.0;
        final itemWidth = (constraints.maxWidth - gap) / 2;
        return Wrap(
          spacing: gap,
          runSpacing: 8,
          children: [
            for (final h in _highlights)
              SizedBox(
                width: itemWidth,
                child: Row(
                  children: [
                    Container(
                      width: 26,
                      height: 26,
                      decoration: BoxDecoration(
                        color:
                            theme.colorScheme.onSurface.withValues(alpha: .08),
                        borderRadius: BorderRadius.circular(9),
                      ),
                      child: Icon(
                        Icons.check_rounded,
                        size: 15,
                        color: primary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        h,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall?.copyWith(
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _cta(ThemeData theme, Color primary) {
    if (isCurrent) {
      return OutlinedButton.icon(
        onPressed: null,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          side: BorderSide(
            color: const Color(0xFF7FD1A8).withValues(alpha: .45),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('Current plan'),
      );
    }
    if (_isCustom) {
      return OutlinedButton.icon(
        onPressed: onContactSales ?? onChoose,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          foregroundColor: theme.colorScheme.onSurface,
          side: BorderSide(
            color: theme.colorScheme.onSurface.withValues(alpha: .25),
            width: 1.5,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: const Icon(Icons.mail_outline_rounded, size: 18),
        label: const Text('Contact Sales'),
      );
    }
    if (_isFree) {
      return OutlinedButton.icon(
        onPressed: null,
        style: OutlinedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
        icon: const Icon(Icons.check_rounded, size: 18),
        label: const Text('Included'),
      );
    }
    return FilledButton(
      onPressed: onChoose,
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(48),
        backgroundColor: primary,
        foregroundColor: theme.colorScheme.onPrimary,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
      child: Text(
        'Choose $_name',
        style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
      ),
    );
  }
}

/// The bottom banner: "Why Upgrade?" / "Upgrade Your Smart Home Experience".
class WhyUpgradeBannerV2 extends StatelessWidget {
  const WhyUpgradeBannerV2({
    super.key,
    this.title = 'Why Upgrade?',
    this.message =
        'Get more devices, automate your home, and enjoy a smarter living experience.',
  });

  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            primary.withValues(alpha: .30),
            primary.withValues(alpha: .12),
          ],
        ),
        border: Border.all(color: primary.withValues(alpha: .30)),
      ),
      child: Row(
        children: [
          Container(
            width: 64,
            height: 64,
            decoration: BoxDecoration(
              color: primary.withValues(alpha: .14),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Icon(
              Icons.night_shelter_rounded,
              size: 34,
              color: primary.withValues(alpha: .9),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleMedium
                      ?.copyWith(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 4),
                Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.textTheme.bodySmall?.color
                        ?.withValues(alpha: .70),
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
