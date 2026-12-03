// =============================================================================
// SHE V3 — Dashboard quick-actions bottom sheet
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart's
// `_showQuickActions` (now a thin delegate on the screen). Long-press quick
// actions — the redesign keeps V3-DESIGN-SYSTEM §1.10's radial menu on the
// grid; this is a bottom sheet variant reachable from every tile, matching the
// prototype's QuickActionSheet.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../../../core/theme/v3_design_tokens.dart';
import '../../../l10n/app_localizations.dart';
import 'bento_card.dart' show QuickAction;

/// Long-press quick actions — the redesign keeps V3-DESIGN-SYSTEM §1.10's
/// radial menu on the grid; this is a bottom sheet variant reachable from
/// every tile, matching the prototype's QuickActionSheet.
void showDashboardQuickActions(
  BuildContext context,
  Map<String, dynamic> node,
  String homeId,
) {
    final nodeId = node['id']?.toString() ?? '';
    final name = node['name']?.toString() ??
        node['node_id']?.toString() ??
        'Device';
    HapticFeedback.mediumImpact();

    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        decoration:  BoxDecoration(
          color: V3Colors.surface2,
          borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
          border: Border(top: BorderSide(color: V3Colors.borderStrong)),
        ),
        padding: EdgeInsets.fromLTRB(
          V3Spacing.lg,
          V3Spacing.sm,
          V3Spacing.lg,
          V3Spacing.xl + MediaQuery.of(context).padding.bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: V3Colors.fillStrong,
                borderRadius: BorderRadius.circular(V3Radius.full),
              ),
            ),
            const SizedBox(height: 14),
            Text(
              name,
              style:  TextStyle(
                color: V3Colors.ink,
                fontSize: 15,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: V3Spacing.lg),
            Row(
              children: [
                QuickAction(
                  icon: Icons.tune,
                  label: AppLocalizations.of(context)?.navDevices ?? 'Devices',
                  onTap: () {
                    Navigator.of(context).pop();
                    context.push('/devices?homeId=$homeId');
                  },
                ),
                QuickAction(
                  icon: Icons.show_chart,
                  label: AppLocalizations.of(context)?.energy ?? 'Energy',
                  onTap: () {
                    Navigator.of(context).pop();
                    context.push('/node/$nodeId/energy');
                  },
                ),
                QuickAction(
                  icon: Icons.memory,
                  label: AppLocalizations.of(context)?.telemetry ?? 'Telemetry',
                  onTap: () {
                    Navigator.of(context).pop();
                    context.push('/node/$nodeId/telemetry');
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
}
