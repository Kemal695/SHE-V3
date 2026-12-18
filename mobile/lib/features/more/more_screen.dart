// =============================================================================
// SHE V3 — More screen (redesigned, 2026-10-27)
// =============================================================================
// Rebuilt to mirror the desktop/web Settings page: a clean, sectioned list of
// destinations instead of the old cramped control hub.
//
// Per the redesign brief:
//   • KEEP & surface the pages the user likes (local admin / OTA, Settings,
//     Profile, Parent devices, Alerts, Telemetry) — each routes to an EXISTING
//     destination; this screen adds no new screens, only surfaces them.
//   • REMOVE Add device / Automations / Scenes / Energy (they live in the
//     bottom-nav tabs / dashboard, so listing them here was redundant).
//   • MERGE the voice cluster (Robi, Voice language, Voice control, Voice
//     commands) into a single "Voice & Robi" section.
//
// Telemetry is per-node in this app, so the tile deep-links the active home's
// first board; if none resolve yet it falls back to the device list.
// =============================================================================

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/dio_client.dart';
import '../../core/entitlements/entitlement_service.dart';
import '../../core/entitlements/quota_service.dart';
import '../../core/logging/app_logger.dart';
import '../../core/offline/command_queue.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/widgets/she_kit.dart';
import '../../l10n/app_localizations.dart';
import '../../core/network/active_home.dart';
import '../../features/device_detail/node_service.dart';
import '../../features/robi/data/robi_tts.dart';
import '../../features/robi/voice/voice_profile.dart';
import '../../features/settings/robi_wake_tile.dart';
import '../../features/settings/plan_card.dart';
import '../../features/settings/server_settings_dialog.dart';
import '../../core/network/base_url_provider.dart';
import '../../core/storage/secure_storage.dart';
import '../../core/storage/settings_store.dart';
import '../../core/providers/profile_provider.dart';
import '../../routing/app_router.dart';
import '../auth/auth_service.dart';
import '../payments/subscription_provider.dart';

/// Email of the signed-in user, when the backend exposes it.
/// Best-effort: returns null rather than throwing, so the header still renders.
final _profileEmailProvider = FutureProvider<String?>((ref) async {
  try {
    final res = await ref.read(dioProvider).get('/api/v3/users/me');
    final data = (res.data['data'] as Map?) ?? const {};
    return (data['email'] ?? data['phone'])?.toString();
  } catch (e) {
    // Expected offline — the header renders without an email.
    appLogger.d('more screen: profile email read failed: $e');
    return null;
  }
});

/// Voice recognition language: null = auto (follow the UI locale), 'en', 'am'.
/// Separate from the UI locale so someone can read Amharic but speak English.
final _voiceLocaleProvider =
    FutureProvider<String?>((ref) => SecureStorage.getVoiceLocale());

/// The current user's role in the active home, straight from
/// `GET /api/v3/homes` → `HomeResponse.role`. Do NOT derive this by comparing
/// ownerUserId with the signed-in id: that makes every non-owner a MEMBER and
/// silently mislabels an ADMIN or GUEST.
final _activeHomeRoleProvider =
    FutureProvider.family<String?, String>((ref, homeId) async {
  final homes = await ref.read(nodeServiceProvider).listHomes();
  for (final h in homes) {
    if (h.id == homeId) return h.role;
  }
  return null;
});

/// Small role pill shown beside the home name in the identity header.
///
/// Hidden (rather than showing a wrong label) when the backend predates the
/// `role` field or the caller has no membership — a platform admin may read
/// any home in the tenant without belonging to it.
class _RoleBadge extends StatelessWidget {
  const _RoleBadge(this.role);

  final String? role;

  @override
  Widget build(BuildContext context) {
    final raw = role?.trim();
    if (raw == null || raw.isEmpty) return const SizedBox.shrink();
    final upper = raw.toUpperCase();
    final label = upper[0] + upper.substring(1).toLowerCase();
    final Color fg;
    switch (upper) {
      case 'OWNER':
        fg = V3Colors.warning;
        break;
      case 'ADMIN':
        fg = V3Colors.primary;
        break;
      case 'MEMBER':
        fg = V3Colors.successAlt;
        break;
      default:
        fg = V3Colors.dim;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: fg.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: fg.withValues(alpha: 0.35)),
      ),
      child: Text(
        label,
        style: TextStyle(
          color: fg,
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.3,
        ),
      ),
    );
  }
}

class MoreScreen extends ConsumerStatefulWidget {
  const MoreScreen({super.key});

  @override
  ConsumerState<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends ConsumerState<MoreScreen> {
  static const _defaultHomeId = '00000000-0000-0000-0000-000000000001';
  String _homeId = _defaultHomeId;
  String? _nodeId;

  @override
  void initState() {
    super.initState();
    // Entering More is the user's explicit "what plan am I on?" moment. Drop
    // cached plan/quota reads from earlier in the session (or from a failed
    // fetch while the backend was restarting) so the card reflects the live
    // subscription instead of silently hiding itself.
    ref.invalidate(currentSubscriptionProvider);
    ref.invalidate(entitlementsProvider);
    ref.invalidate(quotaProvider);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // `ref` is dead once this screen is disposed. Logging out tears down the
      // whole shell — all five branches at once — and every queued post-frame
      // callback still runs afterwards. Without this guard the callback hit a
      // disposed ref ("Bad state: Cannot use ref after the widget was
      // disposed"), which left the tree broken and surfaced as a black
      // "Something went wrong" screen right after logging back in.
      if (!mounted) return;
      _resolveContext();
    });
  }

  /// Resolve the ACTIVE home (not `homes.first`, which is arbitrary for a
  /// tenant with many "My Home" husks) and, from it, the first board so the
  /// Telemetry tile can deep-link straight to its history.
  Future<void> _resolveContext() async {
    // Guard the FIRST line too: `resolveActiveHomeId(ref)` touches `ref`
    // before any await, so a dispose between the frame callback and this call
    // would throw before the `mounted` check below could run.
    if (!mounted) return;
    final homeId = await resolveActiveHomeId(ref);
    if (!mounted) return;
    setState(() => _homeId = homeId ?? _defaultHomeId);

    if (homeId != null) {
      try {
        final nodes =
            await ref.read(nodeServiceProvider).listNodesByHome(homeId);
        if (mounted && nodes.isNotEmpty) {
          final id = nodes.first.id ?? nodes.first.nodeId;
          if (id != null && id.isNotEmpty) setState(() => _nodeId = id);
        }
      } catch (_) {
        // Expected: no nodes or offline — the Telemetry tile falls back to the
        // device list.
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context);
    final emailAsync = ref.watch(_profileEmailProvider);
    final roleAsync = ref.watch(_activeHomeRoleProvider(_homeId));
    final queuedCount = ref.watch(commandQueueProvider).length;
    final profileImage = ref.watch(profileImageProvider);

    return Scaffold(
      backgroundColor: V3Colors.background,
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: V3Spacing.xxl),
          children: [
            SHEAppBar(title: l?.moreTitle ?? 'More', large: true),

            // ---- identity header ----
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  V3Spacing.md, V3Spacing.sm, V3Spacing.md, V3Spacing.md),
              child: Row(
                children: [
                  profileImage != null
                      ? ClipOval(
                          child: Image.memory(
                            profileImage,
                            width: 56,
                            height: 56,
                            fit: BoxFit.cover,
                          ),
                        )
                      : const SHEAvatar(name: 'SHE', size: 56),
                  const SizedBox(width: V3Spacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                l?.dashboard ?? 'My Home',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: V3Colors.ink,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                            const SizedBox(width: V3Spacing.sm),
                            roleAsync.when(
                              data: _RoleBadge.new,
                              loading: () => const SizedBox.shrink(),
                              error: (_, __) => const SizedBox.shrink(),
                            ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        emailAsync.when(
                          loading: () => Text(
                            'Loading…',
                            style: TextStyle(
                                color: V3Colors.dim,
                                fontSize: V3Typography.meta),
                          ),
                          error: (_, __) => const SizedBox.shrink(),
                          data: (email) => Text(
                            email ?? 'Addis Ababa, Ethiopia',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: V3Colors.text2,
                              fontSize: V3Typography.meta,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),

            // ---- Current plan (SEC-06) ----
            // The plan card was mounted only on SettingsScreen, and this build's
            // More tab has no route to /settings — so the card existed but was
            // unreachable, and "which plan am I on?" had no answer in the app.
            // Surface it here, next to the Subscription tile that sells it.
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: V3Spacing.lg),
              child: PlanCard(),
            ),

            // ---- Account ----
            _sectionHeader(AppLocalizations.of(context)?.account ?? 'Account'),
            _tile(
              icon: Icons.person_outline,
              title: AppLocalizations.of(context)?.profile ?? 'Profile',
              subtitle: AppLocalizations.of(context)?.profileMoreSubtitle ??
                  'Your account, password & details',
              onTap: () => context.push('/profile'),
            ),
            _tile(
              icon: Icons.workspace_premium,
              iconColor: V3Colors.warning,
              title:
                  AppLocalizations.of(context)?.subscription ?? 'Subscription',
              subtitle: AppLocalizations.of(context)?.subscriptionSubtitle ??
                  'Plan, billing & Premium',
              onTap: () => context.push('/plans'),
            ),
            const Divider(indent: 16, endIndent: 16),

            // ---- Devices ----
            _sectionHeader(AppLocalizations.of(context)?.devices ?? 'Devices'),
            _tile(
              icon: Icons.router_outlined,
              title: AppLocalizations.of(context)?.parentDevices ??
                  'Parent devices',
              subtitle: AppLocalizations.of(context)?.parentDevicesSubtitle ??
                  'Every board provisioned in this home',
              onTap: () => context.push('/parent-devices?homeId=$_homeId'),
            ),
            _tile(
              icon: Icons.group_outlined,
              title: AppLocalizations.of(context)?.members ?? 'Members',
              subtitle: AppLocalizations.of(context)?.membersMoreSubtitle ??
                  'People with access to this home',
              onTap: () => context.push('/home/$_homeId/members'),
            ),
            _tile(
              icon: Icons.admin_panel_settings_outlined,
              title: AppLocalizations.of(context)?.localAdminTitle ??
                  'Local admin',
              subtitle: AppLocalizations.of(context)?.localAdminSubtitle ??
                  'Server & local Wi-Fi control',
              onTap: () => context.push('/local-admin'),
            ),
            // Local-first control (2026-10-28). Reachable while signed in too —
            // the whole point is that the board can be driven over Wi-Fi even
            // when the cloud is unreachable, so this must never depend on it.
            _tile(
              icon: Icons.wifi_tethering,
              title:
                  AppLocalizations.of(context)?.localControl ?? 'Local control',
              subtitle: AppLocalizations.of(context)?.localControlSubtitle ??
                  'Control the board directly over Wi-Fi',
              onTap: () => context.push('/local'),
            ),
            _tile(
              icon: Icons.system_update_alt,
              title: AppLocalizations.of(context)?.firmware ?? 'Firmware',
              subtitle: AppLocalizations.of(context)?.firmwareSubtitle ??
                  'OTA rollouts & board updates',
              onTap: () => context.push('/ota?homeId=$_homeId&admin=true'),
            ),
            const Divider(indent: 16, endIndent: 16),

            // ---- Control (offline queue — not removed) ----
            _sectionHeader(AppLocalizations.of(context)?.control ?? 'Control'),
            _tile(
              icon: Icons.schedule,
              title: 'Queued commands',
              subtitle: queuedCount == 0
                  ? "Waiting to send when you're back online"
                  : '$queuedCount waiting to send',
              onTap: () => context.push('/queued'),
            ),
            const Divider(indent: 16, endIndent: 16),

            // ---- Preferences ----
            _sectionHeader(
                AppLocalizations.of(context)?.preferences ?? 'Preferences'),
            _tile(
              icon: Icons.language,
              title: AppLocalizations.of(context)?.language ?? 'Language',
              subtitle: ref.watch(localeProvider).languageCode == 'am'
                  ? (AppLocalizations.of(context)?.amharic ?? 'አማርኛ (Amharic)')
                  : (AppLocalizations.of(context)?.english ?? 'English'),
              onTap: () => _showLanguageDialog(context, ref),
            ),
            _tile(
              icon: Icons.dark_mode,
              title: AppLocalizations.of(context)?.theme ?? 'Theme',
              subtitle: ref.watch(themeModeProvider) == ThemeMode.light
                  ? (AppLocalizations.of(context)?.lightMode ?? 'Light')
                  : (AppLocalizations.of(context)?.darkMode ?? 'Dark'),
              onTap: () => _showThemeDialog(context, ref),
            ),
            _tile(
              icon: Icons.notifications_none,
              title: AppLocalizations.of(context)?.alerts ?? 'Alerts',
              subtitle: AppLocalizations.of(context)?.alertsSubtitle ??
                  'Offline, firmware & health notices',
              onTap: () => context.push('/notifications'),
            ),
            _tile(
              icon: Icons.insights_outlined,
              title: AppLocalizations.of(context)?.telemetry ?? 'Telemetry',
              subtitle: _nodeId != null
                  ? (AppLocalizations.of(context)?.telemetryBoardsSubtitle ??
                      'Sensor & energy history for your boards')
                  : (AppLocalizations.of(context)?.telemetryPickSubtitle ??
                      'Pick a device to view its history'),
              onTap: () => context.push(_nodeId != null
                  ? '/node/$_nodeId/telemetry'
                  : '/devices?homeId=$_homeId'),
            ),
            // The only thing SettingsScreen had that More did not: the server
            // base URL. Everything else on that page (plan card, profile,
            // subscription, voice language, Robi, version, logout) is already
            // here, so the duplicate screen is gone and this is its one useful
            // row, moved into Preferences where it belongs.
            _tile(
              icon: Icons.dns_outlined,
              title: AppLocalizations.of(context)?.server ?? 'Server',
              subtitle: ref.watch(apiBaseUrlProvider),
              onTap: () => showServerSettingsDialog(context, ref),
            ),
            const Divider(indent: 16, endIndent: 16),

            // ---- Security ----
            _sectionHeader(
                AppLocalizations.of(context)?.security ?? 'Security'),
            _tile(
              icon: Icons.security,
              iconColor: V3Colors.success,
              title: AppLocalizations.of(context)?.twoFactorAuth ??
                  'Two-Factor Authentication',
              subtitle: AppLocalizations.of(context)?.mfaSubtitle ??
                  'Add a 6-digit code when you sign in',
              onTap: () => context.push('/settings/mfa'),
            ),
            const Divider(indent: 16, endIndent: 16),

            // ---- Voice & Robi ----
            _sectionHeader(
                AppLocalizations.of(context)?.voiceAndRobi ?? 'Voice & Robi'),
            // Self-contained wake-word switch (same widget the Settings screen
            // uses) — gives the "Robi" entry a live toggle instead of a dead row.
            const RobiWakeTile(),
            _tile(
              icon: Icons.record_voice_over,
              title: AppLocalizations.of(context)?.voiceLanguage ??
                  'Voice language',
              subtitleWidget: ref.watch(_voiceLocaleProvider).when(
                    loading: () => const Text('…'),
                    error: (_, __) => Text(
                        AppLocalizations.of(context)?.autoFollowLanguage ??
                            'Auto (follow app language)'),
                    data: (v) => Text(v == 'en'
                        ? (AppLocalizations.of(context)?.english ?? 'English')
                        : v == 'am'
                            ? (AppLocalizations.of(context)?.amharic ??
                                'አማርኛ (Amharic)')
                            : (AppLocalizations.of(context)
                                    ?.autoFollowLanguage ??
                                'Auto (follow app language)')),
                  ),
              onTap: () => _showVoiceLanguageDialog(context, ref),
            ),
            // Male assistant voice (PR #118): shows which voice speaks, lets
            // the user hear a sample and pick any voice by ear (PORT-SPEC §3.2).
            _tile(
              icon: Icons.graphic_eq,
              title: 'Assistant voice',
              subtitleWidget: FutureBuilder<VoiceProfile?>(
                future: RobiTts.instance.ensureVoice(),
                builder: (context, snap) {
                  final p = snap.data;
                  if (p == null) {
                    return Text(
                      '…',
                      style: TextStyle(
                        color: V3Colors.textSecondary,
                        fontSize: V3Typography.meta,
                      ),
                    );
                  }
                  final stopgap =
                      p.pitchShifted ? ' · stopgap (install a male voice pack)' : '';
                  return Text(
                    '${p.label}$stopgap',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: V3Colors.textSecondary,
                      fontSize: V3Typography.meta,
                    ),
                  );
                },
              ),
              onTap: () => _showAssistantVoiceDialog(context),
            ),
            _tile(
              icon: Icons.mic_none,
              title: 'Voice control',
              subtitle: 'Hold to speak, release to send',
              onTap: () => context.push('/voice'),
            ),
            _tile(
              icon: Icons.list_alt_outlined,
              title: 'Voice commands',
              subtitle: 'Everything you can say to Robi',
              onTap: () => context.push('/voice-commands'),
            ),
            const Divider(indent: 16, endIndent: 16),

            // ---- About ----
            _sectionHeader('About'),
            _tile(
              icon: Icons.info_outline,
              iconColor: V3Colors.textSecondary,
              title: 'Version',
              subtitle: 'SHE V3 — 3.0.0',
              enabled: false,
              trailing: null,
            ),
            const SizedBox(height: V3Spacing.md),

            // ---- Logout ----
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: V3Spacing.lg),
              child: ElevatedButton(
                onPressed: () async {
                  // Do NOT navigate here. `logout()` clears the access token,
                  // the router's refreshListenable fires, and its redirect
                  // guard sends the user to /login. Calling context.go('/login')
                  // as well issued a SECOND navigation in the same frame while
                  // the shell was being torn down; the rebuild then re-inflated
                  // the shell's GlobalKey'd branch navigators and revived their
                  // already-disposed elements, throwing
                  // "Null check operator used on a null value" from
                  // StatefulElement.activate (the black crash screen on logout).
                  await ref.read(authServiceProvider).logout();
                },
                style: ElevatedButton.styleFrom(
                  backgroundColor: V3Colors.error.withValues(alpha: 0.15),
                  foregroundColor: V3Colors.error,
                ),
                child: Text(AppLocalizations.of(context)?.logout ?? 'Logout'),
              ),
            ),
            const SizedBox(height: V3Spacing.xl),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(String text) => Padding(
        padding: const EdgeInsets.only(
            left: V3Spacing.lg, top: V3Spacing.md, bottom: V3Spacing.xs),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            color: V3Colors.textSecondary,
            fontSize: V3Typography.overlineSize,
            fontWeight: FontWeight.w600,
            letterSpacing: 1.2,
          ),
        ),
      );

  Widget _tile({
    required IconData icon,
    Color? iconColor,
    required String title,
    String? subtitle,
    Widget? subtitleWidget,
    Widget? trailing,
    VoidCallback? onTap,
    bool enabled = true,
  }) =>
      ListTile(
        enabled: enabled,
        leading: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            color: (iconColor ?? V3Colors.primary).withValues(alpha: 0.2),
            borderRadius: BorderRadius.circular(V3Radius.full),
          ),
          child: Icon(icon, color: iconColor ?? V3Colors.primary, size: 20),
        ),
        title: Text(
          title,
          style: TextStyle(
            color: V3Colors.ink,
            fontSize: 14,
            fontWeight: FontWeight.w600,
          ),
        ),
        subtitle: subtitleWidget ??
            (subtitle == null
                ? null
                : Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: V3Colors.textSecondary,
                      fontSize: V3Typography.meta,
                    ),
                  )),
        trailing: trailing ??
            Icon(Icons.chevron_right, color: V3Colors.textSecondary),
        onTap: onTap,
      );

  Future<void> _showAssistantVoiceDialog(BuildContext context) async {
    var profile = await RobiTts.instance.ensureVoice();
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            final voices = RobiTts.instance.availableVoices;
            final p = profile;
            Future<void> pick(String voiceId) async {
              final next = await RobiTts.instance.chooseVoice(voiceId);
              if (!dialogContext.mounted) return;
              setDialogState(() => profile = next);
            }

            return AlertDialog(
              title: const Text('Assistant voice'),
              content: SizedBox(
                width: 320,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      p?.label ?? 'Automatic',
                      style: TextStyle(
                        color: V3Colors.ink,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (p != null && p.pitchShifted) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Stopgap: no male voice on this phone — using a '
                        'lowered voice, not a male one.',
                        style: TextStyle(
                          color: V3Colors.warning,
                          fontSize: V3Typography.captionSize,
                        ),
                      ),
                    ],
                    if (p != null && p.needsVoiceInstall) ...[
                      const SizedBox(height: 6),
                      Text(
                        RobiTts.installHint,
                        style: TextStyle(
                          color: V3Colors.textSecondary,
                          fontSize: V3Typography.captionSize,
                        ),
                      ),
                    ],
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () =>
                          unawaited(RobiTts.instance.speakSample()),
                      icon: const Icon(Icons.play_arrow, size: 18),
                      label: const Text('Play sample'),
                    ),
                    const SizedBox(height: 8),
                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            ListTile(
                              dense: true,
                              title: const Text('Automatic (best male voice)'),
                              leading: (p?.voiceId ?? '').isEmpty
                                  ? Icon(Icons.check, color: V3Colors.primary)
                                  : null,
                              onTap: () => pick(''),
                            ),
                            for (final v in voices)
                              ListTile(
                                dense: true,
                                title: Text(v.name.isEmpty
                                    ? 'Platform default'
                                    : v.name),
                                subtitle: Text(v.locale),
                                leading: p?.voiceId == v.id
                                    ? Icon(Icons.check, color: V3Colors.primary)
                                    : null,
                                onTap: () => pick(v.id),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showVoiceLanguageDialog(BuildContext context, WidgetRef ref) {
    final current = ref.read(_voiceLocaleProvider).valueOrNull;

    showDialog(
      context: context,
      builder: (dialogContext) {
        Widget check(bool on) => on
            ? Icon(Icons.check, color: V3Colors.primary)
            : const SizedBox.shrink();
        Future<void> choose(String? value) async {
          await SecureStorage.saveVoiceLocale(value);
          ref.invalidate(_voiceLocaleProvider);
          if (dialogContext.mounted) Navigator.pop(dialogContext);
        }

        return AlertDialog(
          title: Text(AppLocalizations.of(dialogContext)?.voiceLanguage ??
              'Voice language'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(
                    AppLocalizations.of(dialogContext)?.autoFollowLanguage ??
                        'Auto (follow app language)'),
                leading: check(current == null),
                onTap: () => choose(null),
              ),
              ListTile(
                title: Text(
                    AppLocalizations.of(dialogContext)?.english ?? 'English'),
                leading: check(current == 'en'),
                onTap: () => choose('en'),
              ),
              ListTile(
                title: Text(AppLocalizations.of(dialogContext)?.amharic ??
                    'አማርኛ (Amharic)'),
                leading: check(current == 'am'),
                onTap: () => choose('am'),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showLanguageDialog(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(
            AppLocalizations.of(context)?.selectLanguage ?? 'Select Language'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: const Text('አማርኛ (Amharic)'),
              leading: ref.watch(localeProvider).languageCode == 'am'
                  ? Icon(Icons.check, color: V3Colors.primary)
                  : null,
              onTap: () async {
                ref.read(localeProvider.notifier).state = const Locale('am');
                await SecureStorage.saveLocale('am');
                if (context.mounted) Navigator.pop(context);
              },
            ),
            ListTile(
              title: const Text('English'),
              leading: ref.watch(localeProvider).languageCode == 'en'
                  ? Icon(Icons.check, color: V3Colors.primary)
                  : null,
              onTap: () async {
                ref.read(localeProvider.notifier).state = const Locale('en');
                await SecureStorage.saveLocale('en');
                if (context.mounted) Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }

  /// Dark/light switch (ADR-009 dark-first + optional light mode).
  void _showThemeDialog(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        title:
            Text(AppLocalizations.of(context)?.selectTheme ?? 'Select Theme'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(AppLocalizations.of(context)?.darkMode ?? 'Dark'),
              leading: ref.watch(themeModeProvider) == ThemeMode.dark
                  ? Icon(Icons.check, color: V3Colors.primary)
                  : null,
              onTap: () async {
                ref.read(themeModeProvider.notifier).state = ThemeMode.dark;
                await SettingsStore.setThemeMode('dark');
                if (context.mounted) Navigator.pop(context);
              },
            ),
            ListTile(
              title: Text(AppLocalizations.of(context)?.lightMode ?? 'Light'),
              leading: ref.watch(themeModeProvider) == ThemeMode.light
                  ? Icon(Icons.check, color: V3Colors.primary)
                  : null,
              onTap: () async {
                ref.read(themeModeProvider.notifier).state = ThemeMode.light;
                await SettingsStore.setThemeMode('light');
                if (context.mounted) Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    );
  }
}
