// =============================================================================
// SHE V3 — Dashboard Screen (prototype `home.tsx` · Home dashboard §7)
// =============================================================================
// MOB-15 (batch A) — SPLIT: this file was a single 2116-line hotspot. It now
// holds the screen only (state, providers, WS wiring, screen-level actions);
// the presentation widgets live in widgets/:
//   dashboard_header.dart · hero_status_card.dart · climate_sensors_cards.dart
//   scenes_row.dart · bento_card.dart · energy_weather_cards.dart
//   quick_actions_sheet.dart · home_groups_card.dart
//
// WHAT IS UNCHANGED (the split is mechanical — deliberate):
//   * `homeNodesProvider` — same provider, same endpoint, same family key. The
//     Devices screen, energy tab, provisioning, OTA and ws_client all still
//     import it from here.
//   * The WebSocket connect + `subscribeToHome` handshake, including the M4 fix
//     where the socket is re-pointed after the real home id resolves.
//   * `_loadHomes()` and the seeded default home id.
//   * `_activateScene()` — the real POST /scenes/{id}/activate with its
//     acceptedCount / failed[] reporting.
//   * `_openGroupEditor()` / `_deleteGroup()` — the async group actions stay
//     here (they need screen state); their card UI moved to
//     widgets/home_groups_card.dart and calls back through parameters.
//   * The PopScope(back = exit app) behaviour — owned by AppShell.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/v3_design_tokens.dart';
import '../../core/widgets/she_kit.dart';
import '../../core/entitlements/quota_service.dart' show quotaEpochProvider;
import '../../core/network/api_error.dart';
import '../../core/network/active_home.dart' show resolveActiveHomeId;
import '../../core/network/ws_client.dart';

import '../../l10n/app_localizations.dart';
import '../device_detail/device_groups.dart'
    show GroupEditResult, GroupEditorDialog, nodeDeviceGroupsProvider;
import '../device_detail/node_models.dart'
    show DeviceGroup, NodeDevice, NodeSummary;
import '../device_detail/node_service.dart';
import '../notifications/notification_store.dart';
import '../voice/voice_hold_button.dart';
import '../scenes/scene_service.dart';
import 'widgets/climate_sensors_cards.dart';
import 'widgets/dashboard_header.dart';
import 'widgets/energy_weather_cards.dart';
import 'widgets/hero_status_card.dart';
import 'widgets/home_groups_card.dart';
import 'widgets/quick_actions_sheet.dart';
import 'widgets/scenes_row.dart';

/// Node summaries for one home. Watches [quotaEpochProvider] so that a keeper
/// change (or any sweep-driven lock change) refetches the nodes — and, through
/// them, the flat device list on the Devices tab — instead of leaving stale
/// `is_locked` flags on screen.
final homeNodesProvider = FutureProvider.family<List<NodeSummary>, String>(
  (ref, homeId) {
    ref.watch(quotaEpochProvider);
    return ref.read(nodeServiceProvider).listNodesByHome(homeId);
  },
);

class DashboardScreen extends ConsumerStatefulWidget {
  const DashboardScreen({super.key});

  @override
  ConsumerState<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends ConsumerState<DashboardScreen> {
  // TODO: load real homes list. For now use default B2C tenant home.
  String _homeId = '00000000-0000-0000-0000-000000000001';

  // Sensors card is collapsed by default (only the Climate card shows on the
  // dashboard). The "View all" button in the "My Devices" header toggles this
  // to expand the full environmental readout in its usual spot below Climate.
  bool _showSensors = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // See more_screen.dart: logging out disposes every shell branch in one
      // frame while these callbacks are still queued. `ref` is dead by then.
      if (!mounted) return;
      // Pass the home so the socket auto-subscribes. A bare connect() produced a
      // live socket that was subscribed to NOTHING, so no node.state /
      // energy.update / node.presence events ever reached the UI.
      ref.read(wsClientProvider).connect(homeId: _homeId);
      _loadHomes();
    });
  }

  Future<void> _loadHomes() async {
    try {
      // Use the shared active-home resolver (same as Devices/Automations tabs):
      // it prefers the home that actually has nodes and remembers the choice.
      // homes.first is NOT safe — GET /homes is sorted newest-first, so a member
      // who owns their own (empty) home AND was added to a shared home would
      // pin the dashboard AND the WebSocket subscription to the empty home,
      // receiving no node.state / energy.update / node.presence events at all.
      final resolved = await resolveActiveHomeId(ref);
      if (resolved != null && resolved.isNotEmpty && mounted) {
        setState(() {
          _homeId = resolved;
        });
        // The socket is likely already connected (to the placeholder home id),
        // so re-point its subscription at the home we actually resolved —
        // otherwise the grid shows the right devices but never updates live.
        ref.read(wsClientProvider).subscribeToHome(resolved);
      }
    } catch (_) {
      // Expected offline — fall back to the default home; the provider handles
      // it gracefully.
    }
  }

  @override
  Widget build(BuildContext context) {
    final nodesAsync = ref.watch(homeNodesProvider(_homeId));
    // Watch the WS-reported Power at the TOP of build so the group cards (which
    // read it in a helper method) reliably rebuild on every device report.
    ref.watch(livePowerProvider);

    // NOTE (bugfix 2026-10-03): this screen deliberately has NO PopScope.
    //
    // It used to carry `PopScope(canPop: false)`, written when the dashboard was
    // a standalone route and Back there had to mean "exit, not go to login".
    // Under StatefulShellRoute.indexedStack that became a bug: all five branches
    // stay mounted, so this PopScope intercepted Back from EVERY tab. Blocking
    // the pop with no handler made the system fall through to the root
    // navigator, which popped the entire shell route; go_router then resolved to
    // its initialLocation (/splash -> /onboarding -> /login) — the "Back logs me
    // out" report.
    //
    // Back is now owned by a single PopScope in AppShell (app_shell.dart), which
    // is the only place that knows the tab layout. Keeping a second PopScope
    // here would double-handle the same gesture.
    return Scaffold(
      backgroundColor: V3Colors.background,
      // The floating voice button lives on the board page so a command can be
      // given while looking at the devices it controls (added previously and
      // kept).
      floatingActionButton: const VoiceHoldButton(),
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () => ref.refresh(homeNodesProvider(_homeId).future),
          color: V3Colors.primary,
          backgroundColor: V3Colors.surface,
          child: nodesAsync.when(
            loading: () => _buildLoading(),
            error: (err, _) => _buildError(err),
            data: (nodes) => _buildContent(nodes),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(List<NodeSummary> nodes) {
    final wsUp = ref.watch(wsConnectedProvider);
    final scenesAsync = ref.watch(homeScenesProvider(_homeId));
    // V53 — a paused board is physically reachable but not operable, so it
    // counts as neither "online" nor "offline". Counting it as online is what
    // made the free plan look untouched.
    final online = nodes.where((n) => n.isOnline && !n.isLocked).length;
    final offline = nodes.where((n) => !n.isOnline).length;

    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      slivers: [
        // ---- header (greeting + home + bell + avatar) ----
        SliverToBoxAdapter(
          child: DashboardHeader(
            online: online,
            total: nodes.length,
            // The bell used to push /more, which was simply the wrong screen.
            // Design sheet screen 15 is the real target.
            onNotifications: () =>
                context.push('/notifications?homeId=$_homeId'),
            onProfile: () => context.push('/more'),
            hasUnread: ref.watch(unreadNotificationCountProvider) > 0,
          ),
        ),

        // ---- hero status card ----
        SliverToBoxAdapter(
          child: HeroStatusCard(
            online: online,
            offline: offline,
            live: wsUp,
          ),
        ),

        // ---- weather (design sheet: dashboard carries a weather block) ----
        const SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
                V3Spacing.md, V3Spacing.md, V3Spacing.md, 0),
            child: WeatherCard(),
          ),
        ),

        // ---- scenes row ----
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.only(top: V3Spacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: V3Spacing.md),
                  child: SHESectionHeader(
                    title: AppLocalizations.of(context)?.scenesRowTitle ??
                        'Scenes',
                    action: 'View all',
                    onAction: () => context.push('/scenes?homeId=$_homeId'),
                  ),
                ),
                const SizedBox(height: 10),
                scenesAsync.when(
                  loading: () => const SizedBox(height: 84),
                  error: (_, __) => const SizedBox.shrink(),
                  data: (scenes) => scenes.isEmpty
                      ? const SizedBox.shrink()
                      : ScenesRow(
                          scenes: scenes,
                          onActivate: (sceneId) =>
                              _activateScene(sceneId, scenes),
                          onManage: () =>
                              context.push('/scenes?homeId=$_homeId'),
                        ),
                ),
              ],
            ),
          ),
        ),

        // ---- devices section ----
        // No per-device list on the home page (user request 2026-10-10): the
        // dashboard shows GROUPS instead, and the Groups section below is where
        // you act on devices. The "View all" action used to navigate to the
        // Devices tab; it now TOGGLES the Sensors card below (user request
        // 2026-10-28) so the dashboard defaults to only the Climate card, with
        // "Hide" to collapse it again.
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                V3Spacing.md, V3Spacing.lg, V3Spacing.md, 10),
            child: SHESectionHeader(
              title: 'My Devices',
              // Toggles the Sensors card (no navigation). The action must stay
              // visible in BOTH states — otherwise there is no way to collapse
              // the card again after expanding it.
              action: _showSensors ? 'Hide' : 'View all',
              onAction: () => setState(() => _showSensors = !_showSensors),
            ),
          ),
        ),

        if (nodes.isEmpty)
          SliverToBoxAdapter(
            child: SHEEmptyState(
              icon: Icons.home_outlined,
              title: 'No devices yet',
              body: 'Add your first SHE device to get started',
              actionLabel: 'Add Device',
              onAction: () => context.push('/provisioning'),
            ),
          )
        else
          // Indoor climate (temperature + humidity) from the home's sensors.
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: V3Spacing.md),
              child: ClimateCard(homeId: _homeId),
            ),
          ),

        if (_showSensors)
          // Full environmental readout: DHT22 (temp/humidity), soil moisture and
          // the MQ-135 gases. Collapsed by default — revealed when the user taps
          // "View all" in the "My Devices" header, appearing here just below the
          // Climate card (its original position).
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  V3Spacing.md, V3Spacing.sm, V3Spacing.md, 0),
              child: SensorsCard(homeId: _homeId),
            ),
          ),

        // ---- groups section ----
        // Moved here from the Devices tab: a group spans the whole home, so it
        // belongs on the home dashboard rather than buried under one board.
        // No SHESectionHeader here — GroupsSection draws its own "GROUPS" header
        // and "New group" button, and a second one would read as a duplicate.
        for (final node in nodes)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                  V3Spacing.md, V3Spacing.lg, V3Spacing.md, 0),
              child: HomeGroupsCard(
                node: node,
                homeId: _homeId,
                onOpenGroupEditor: _openGroupEditor,
                onDeleteGroup: _deleteGroup,
              ),
            ),
          ),

        // ---- energy mini card ----
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
                V3Spacing.md, V3Spacing.lg, V3Spacing.md, 0),
            child: EnergyMiniCard(homeId: _homeId),
          ),
        ),

        const SliverPadding(padding: EdgeInsets.only(bottom: 96)),
      ],
    );
  }

  /// Open the shared [GroupEditorDialog] against this node's devices. Used by
  /// both the dashboard "New" action and the per-card "Edit" menu.
  ///
  /// The dialog returns a [GroupEditResult] with the new name + device ids;
  /// we POST/PATCH the home-scoped groups endpoint, then invalidate so the home
  /// cards (and the node detail page, which watches the same provider) re-fetch.
  void _openGroupEditor(
    List<NodeDevice> devices, {
    DeviceGroup? existing,
  }) {
    showDialog<GroupEditResult>(
      context: context,
      builder: (_) => GroupEditorDialog(
        devices: devices,
        existing: existing,
      ),
    ).then((result) async {
      if (result == null || !mounted) return;
      try {
        final svc = ref.read(nodeServiceProvider);
        if (existing == null) {
          await svc.createDeviceGroup(
            _homeId,
            result.name,
            result.deviceIds,
            icon: result.icon,
            image: result.image,
          );
        } else {
          await svc.updateDeviceGroup(
            existing.id ?? '',
            result.name,
            result.deviceIds,
            icon: result.icon,
            image: result.image,
          );
        }
        if (!mounted) return;
        ref.invalidate(nodeDeviceGroupsProvider(_homeId));
        final l10n = AppLocalizations.of(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(existing == null
              ? l10n?.groupCreated(result.name, result.deviceIds.length) ??
                  '${result.name} created · ${result.deviceIds.length} device(s)'
              : l10n?.groupUpdated(result.name) ?? '${result.name} updated'),
        ));
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(apiErrorMessage(e)),
          backgroundColor: V3Colors.errorAlt,
        ));
      }
    });
  }

  /// Confirm + DELETE a group. Returns from the snackbar so the user knows it
  /// succeeded; surfaces a clean error otherwise.
  Future<void> _deleteGroup(DeviceGroup group) async {
    final name = group.name ?? 'this group';
    final id = group.id ?? '';
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            backgroundColor: V3Colors.surface,
            title: Text(l10n?.deleteGroupTitle ?? 'Delete group?',
                style: TextStyle(color: V3Colors.ink)),
            content: Text(
                l10n?.deleteGroupBody(name) ??
                    'This removes "$name". Devices are not changed.',
                style: TextStyle(color: V3Colors.text2)),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(l10n?.cancel ?? 'Cancel'),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(l10n?.delete ?? 'Delete',
                    style: TextStyle(color: V3Colors.errorAlt)),
              ),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    try {
      await ref.read(nodeServiceProvider).deleteDeviceGroup(id);
      if (!mounted) return;
      ref.invalidate(nodeDeviceGroupsProvider(_homeId));
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(l10n?.groupDeleted(name) ?? '$name deleted'),
      ));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(apiErrorMessage(e)),
        backgroundColor: V3Colors.errorAlt,
      ));
    }
  }

  /// Long-press quick actions — the redesign keeps V3-DESIGN-SYSTEM §1.10's
  /// radial menu on the grid; this is a bottom sheet variant reachable from
  /// every tile, matching the prototype's QuickActionSheet.
  ///
  /// The sheet itself lives in widgets/quick_actions_sheet.dart; this is the
  /// screen-side entry point.
  void _showQuickActions(NodeSummary node) {
    showDashboardQuickActions(context, node, _homeId);
  }

  /// Activate a scene and report the real outcome from the backend
  /// ({acceptedCount, failed[]}) instead of a fake "Activating scene..." toast.
  Future<void> _activateScene(String sceneId, List<Scene> scenes) async {
    final name =
        scenes.where((s) => s.id == sceneId).map((s) => s.name).firstOrNull;
    try {
      final result = await ref.read(sceneServiceProvider).activate(sceneId);
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final displayName = name ?? l10n?.sceneDefaultName ?? 'Scene';

      final message = result.isFullSuccess
          ? l10n?.sceneActivated(displayName, result.acceptedCount) ??
              '$displayName on · ${result.acceptedCount} device(s) updated'
          : l10n?.scenePartlyApplied(displayName, result.acceptedCount,
                  result.failed.length, result.failed.join(', ')) ??
              '$displayName partly applied · ${result.acceptedCount} ok, '
                  '${result.failed.length} failed: ${result.failed.join(', ')}';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
          backgroundColor:
              result.isFullSuccess ? V3Colors.surface2 : V3Colors.surface2,
        ),
      );

      // Refresh device state so the grid reflects the new values.
      ref.invalidate(homeNodesProvider(_homeId));
    } catch (e) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      final displayName = name ?? l10n?.sceneDefaultName ?? 'scene';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(l10n?.sceneActivateFailed(displayName, e.toString()) ??
              'Could not activate $displayName: $e'),
          duration: const Duration(seconds: 3),
          backgroundColor: V3Colors.errorAlt,
        ),
      );
    }
  }

  Widget _buildLoading() {
    return ListView(
      padding: const EdgeInsets.all(V3Spacing.md),
      children: const [
        SHESkeleton(height: 120),
        SizedBox(height: V3Spacing.md),
        SHESkeleton(height: 84),
        SizedBox(height: V3Spacing.md),
        Row(
          children: [
            Expanded(child: SHESkeleton(height: 130)),
            SizedBox(width: 12),
            Expanded(child: SHESkeleton(height: 130)),
          ],
        ),
      ],
    );
  }

  Widget _buildError(Object error) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SHEEmptyState(
          icon: Icons.wifi_off,
          tone: V3Colors.warningAlt,
          title: 'Cannot reach SHE cloud',
          body: 'Check your internet connection and try again.',
          actionLabel: 'Retry',
          onAction: () => ref.invalidate(homeNodesProvider(_homeId)),
        ),
      ],
    );
  }
}
