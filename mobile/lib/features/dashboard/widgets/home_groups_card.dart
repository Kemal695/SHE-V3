// =============================================================================
// SHE V3 — Dashboard home groups card
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart. One premium
// card per group (Scenes-pattern tile: icon, name, on-count, corner bloom).
// The async actions (open editor / delete) stay on the screen and are passed
// in as callbacks; this file only builds the UI and watches the live-power /
// devices / groups providers.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/network/ws_client.dart' show livePowerProvider;
import '../../../core/theme/v3_design_tokens.dart';
import '../../../core/widgets/she_kit.dart';
import '../../../core/widgets/she_icon_or_image.dart';
import '../../../l10n/app_localizations.dart';
import '../../device_detail/device_detail_screen.dart'
    show nodeDeviceParamsProvider, nodeDevicesProvider;
import '../../device_detail/device_groups.dart'
    show kGroupIconChoices, nodeDeviceGroupsProvider;

/// Signature of the screen's group-editor opener (dashboard_screen.dart's
/// `_openGroupEditor`): opens the shared GroupEditorDialog against the node's
/// devices and persists the result.
typedef GroupEditorOpener = void Function(
  List<Map<String, dynamic>> devices, {
  Map<String, dynamic>? existing,
});

/// One premium card PER GROUP, each opening its own detail page.
///
/// This replaces the shared GroupsSection that used to sit here: that rendered
/// every group as a plain row inside one block, and its per-device control was
/// hidden behind an inline expansion. The user asked for the Scenes pattern
/// instead — a card per item, and a page of its own when you tap it.
///
/// GroupsSection is still used on the node detail page; this is additive.
class HomeGroupsCard extends ConsumerWidget {
  const HomeGroupsCard({
    super.key,
    required this.node,
    required this.homeId,
    required this.onOpenGroupEditor,
    required this.onDeleteGroup,
  });

  final Map<String, dynamic> node;
  final String homeId;
  final GroupEditorOpener onOpenGroupEditor;
  final Future<void> Function(Map<String, dynamic> group) onDeleteGroup;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nodeId = node['id']?.toString();
    if (nodeId == null) return const SizedBox.shrink();

    final groupsAsync = ref.watch(nodeDeviceGroupsProvider(homeId));
    final raw = ref.watch(nodeDevicesProvider(nodeId)).valueOrNull ??
        const <Map<String, dynamic>>[];

    return groupsAsync.when(
      loading: () => const SizedBox.shrink(),
      // A group failure must not take the whole dashboard down with it.
      error: (_, __) => const SizedBox.shrink(),
          data: (groups) {
            if (groups.isEmpty) return const SizedBox.shrink();

            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(bottom: V3Spacing.sm),
                  child: SHESectionHeader(
                    title: 'Groups',
                    action: 'New',
                    onAction: () => onOpenGroupEditor(raw),
                  ),
                ),
                // 2-up grid, the same layout the Scenes page uses — the user
                // asked for the identical card, so the tile is _sceneCard's
                // shape verbatim (icon tile, name, count, corner bloom).
                GridView.count(
                  // 2-up on phones, 3-up on tablets, 4-up on foldables
                  // (audit screens #24/#25).
                  crossAxisCount:
                      switch (V3Breakpoints.sizeClass(context)) {
                    V3SizeClass.compact => 2,
                    V3SizeClass.medium => 3,
                    V3SizeClass.expanded => 4,
                  },
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  mainAxisSpacing: V3Spacing.sm,
                  crossAxisSpacing: V3Spacing.sm,
                  childAspectRatio: 1.02,
                  children: [
                    for (final g in groups) _groupCard(context, ref, nodeId, g, raw),
                  ],
                ),
              ],
            );
          },
    );
  }

  Widget _groupCard(
    BuildContext context,
    WidgetRef ref,
    String nodeId,
    Map<String, dynamic> group,
    List<Map<String, dynamic>> raw,
  ) {
    final id = group['id'].toString();
    final name = group['name']?.toString() ?? 'Group';
    final rawIds =
        (group['device_ids'] ?? group['deviceIds']) as List<dynamic>? ??
            const <dynamic>[];
    final ids = rawIds.map((e) => e.toString()).toList();

    // Resolve members from the list already loaded, so the card can show a real
    // on-count and the right icon without another round trip.
    final members =
        raw.where((d) => ids.contains(d['id'].toString())).toList();

    // Live Power per member — the provider `ws_client` invalidates on every
    // node.state event, so the count follows the board rather than the last tap.
    var onCount = 0;
    var anySocket = false;
    var anyLight = false;
    for (final d in members) {
      final did = d['id'].toString();
      final label = (d['device_name'] ?? d['display_name'] ?? '')
          .toString()
          .toLowerCase();
      if (label.contains('socket') || label.contains('outlet')) {
        anySocket = true;
      } else if (label.contains('light') || label.contains('lamp')) {
        anyLight = true;
      }
      // Prefer the WS-reported value (instant); fall back to the REST param when
      // no event has arrived for this device yet.
      final ws = ref.watch(livePowerProvider)[did];
      if (ws == true) {
        onCount++;
      } else if (ws == null) {
        ref.watch(nodeDeviceParamsProvider('$nodeId|$did')).whenData((params) {
          final p = params.cast<Map<String, dynamic>?>().firstWhere(
                (x) => x?['param_name'] == 'Power',
                orElse: () => null,
              );
          if (p != null && p['last_value'] == true) onCount++;
        });
      }
    }

    final allOn = members.isNotEmpty && onCount == members.length;
    // A folder with a plug reads as a socket group, a bulb as a light group —
    // so the icon says what the group actually is — UNLESS the group has an
    // explicit icon chosen in the editor, which wins over the derivation.
    final String? chosenIconKey = group['icon']?.toString();
    final icon = (chosenIconKey != null &&
            chosenIconKey != 'auto' &&
            kGroupIconChoices.containsKey(chosenIconKey))
        ? kGroupIconChoices[chosenIconKey]!
        : (anySocket && !anyLight
            ? Icons.power_outlined
            : anyLight && !anySocket
                ? Icons.lightbulb_outline
                : Icons.folder_special_outlined);

    // Deliberately the same visual language as the Scenes page's _sceneCard:
    // vertical tile, 44px icon, name, count, radial bloom in the corner, and a
    // primary border + glow when everything in the group is on. Tapping opens the
    // group's own page, exactly as a scene card opens the scene detail.
    //
    // CONTRAST: the old card was `surface` + a 6%/8% hairline, which on navy
    // (dark) and on the near-white page (light) was almost the same value as the
    // background — the tile read as a flat rectangle. It now sits on a raised
    // surface with a brand-tinted border and a soft drop shadow in both modes.
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GestureDetector(
      onTap: () => context.push(
        '/groups/$id?homeId=$homeId&nodeId=$nodeId'
        '&name=${Uri.encodeComponent(name)}',
      ),
      child: Container(
        // The corner bloom is positioned outside the tile (-24/-32), and a
        // Container does not clip its child by default — the glow spilled past
        // the rounded corner and left a sharp square edge at the top-right.
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: allOn
              ? V3Colors.primary.withValues(alpha: isDark ? 0.22 : 0.13)
              : (isDark ? V3Colors.surface2 : V3Colors.surface),
          borderRadius: BorderRadius.circular(V3Radius.xl),
          border: Border.all(
            color: allOn
                ? V3Colors.primary.withValues(alpha: 0.75)
                : V3Colors.primary.withValues(alpha: isDark ? 0.18 : 0.22),
          ),
          boxShadow: allOn
              ? [
                  BoxShadow(
                    color: V3Colors.primary.withValues(alpha: 0.45),
                    blurRadius: 30,
                    spreadRadius: -6,
                  ),
                ]
              : [
                  BoxShadow(
                    color: Colors.black
                        .withValues(alpha: isDark ? 0.30 : 0.06),
                    blurRadius: isDark ? 20 : 14,
                    offset: const Offset(0, 6),
                  ),
                ],
        ),
        child: Stack(
          children: [
            Positioned(
              right: -24,
              top: -32,
              child: Container(
                width: 96,
                height: 96,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(colors: [
                    V3Colors.primary
                        .withValues(alpha: allOn ? 0.34 : 0.16),
                    Colors.transparent,
                  ]),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(V3Spacing.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: allOn
                          ? V3Colors.primary
                          : V3Colors.primary.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(V3Radius.md),
                    ),
                    child: Center(
                      child: SheIconOrImage(
                        value: chosenIconKey,
                        fallbackIcon: icon,
                        size: 22,
                        color: allOn ? V3Colors.night : V3Colors.primary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:  TextStyle(
                          color: V3Colors.ink,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700)),
                  const SizedBox(height: 2),
                  Text(
                    '${members.length} device(s) · $onCount on',
                    // `dim` was ~2.4:1 on the card — too faint at 11px.
                    style:
                         TextStyle(color: V3Colors.text2, fontSize: 11),
                  ),
                ],
              ),
            ),
            // Same top-right affordance the scene cards carry: a ⋮ menu for
            // Edit / Delete. The card itself is the "open the detail page"
            // gesture; the menu has its own hit zone so tapping it does not
            // navigate.
            Positioned(
              right: 0,
              top: 0,
              child: PopupMenuButton<String>(
                tooltip: AppLocalizations.of(context)?.manageGroup ??
                    'Manage group',
                icon: Icon(
                  Icons.more_vert,
                  size: 18,
                  color: allOn ? V3Colors.primary : V3Colors.dim,
                ),
                color: V3Colors.surface2,
                onSelected: (v) {
                  if (v == 'edit') onOpenGroupEditor(raw, existing: group);
                  if (v == 'delete') onDeleteGroup(group);
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                      value: 'edit',
                      child: Text(
                          AppLocalizations.of(context)?.edit ?? 'Edit')),
                  PopupMenuItem(
                      value: 'delete',
                      child: Text(
                          AppLocalizations.of(context)?.delete ?? 'Delete')),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
