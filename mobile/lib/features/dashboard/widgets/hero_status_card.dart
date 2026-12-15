// =============================================================================
// SHE V3 — Dashboard hero status card
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart. Gradient
// panel with online/offline counts and live socket state, plus the [Stat] dot
// row it renders. Presentation only.
// =============================================================================

import 'package:flutter/material.dart';

import '../../../core/theme/v3_design_tokens.dart';
import '../../../core/widgets/she_kit.dart';

// -----------------------------------------------------------------------------
// Hero status card — gradient panel with online/offline and live socket state.
// -----------------------------------------------------------------------------
class HeroStatusCard extends StatelessWidget {
  const HeroStatusCard({
    super.key,
    required this.online,
    required this.offline,
    required this.live,
  });

  final int online;
  final int offline;
  final bool live;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: V3Spacing.md),
      child: Container(
        padding: const EdgeInsets.all(V3Spacing.md),
        decoration: BoxDecoration(
          gradient:  LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              V3Colors.heroTop,
              V3Colors.heroMid,
              V3Colors.heroBottom,
            ],
          ),
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: V3Colors.border, width: 1),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                 Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SHEOverline('Home status'),
                      const SizedBox(height: 3),
                      Text(
                        'My Home',
                        style: TextStyle(
                          color: V3Colors.ink,
                          fontSize: 19,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: V3Colors.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(V3Radius.full),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: live
                              ? V3Colors.successAlt
                              : V3Colors.warningAlt,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        live ? 'Live' : 'Offline',
                        style:  TextStyle(
                          color: V3Colors.primary,
                          fontSize: V3Typography.chip,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Stat(
                  label: 'Online',
                  value: '$online',
                  tint: V3Colors.successAlt,
                ),
                const SizedBox(width: 22),
                Stat(
                  label: 'Offline',
                  value: '$offline',
                  tint: offline > 0 ? V3Colors.warningAlt : V3Colors.dim,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class Stat extends StatelessWidget {
  const Stat({super.key, required this.label, required this.value, required this.tint});

  final String label;
  final String value;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 6,
          height: 6,
          decoration: BoxDecoration(color: tint, shape: BoxShape.circle),
        ),
        const SizedBox(width: 7),
        Text(
          value,
          style:  TextStyle(
            color: V3Colors.ink,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style:  TextStyle(
            color: V3Colors.text2,
            fontSize: V3Typography.meta,
          ),
        ),
      ],
    );
  }
}
