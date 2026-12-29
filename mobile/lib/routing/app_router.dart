// =============================================================================
// SHE V3 — App Router (go_router 14+)
// =============================================================================
// Proper back-button handling:
//   - /login → back = exit app
//   - /dashboard → back = exit app (NOT go to login)
//   - /node/:id → back = dashboard
//   - /payments/:plan → back = previous screen
//
// SHELL (SHE-V3 UI/UX redesign, 2026-10-03)
// -----------------------------------------
// The five roots (dashboard / devices / automations / energy / more) live in a
// StatefulShellRoute so they get the prototype's persistent bottom nav, and so
// each tab keeps its own stack. Detail routes stay OUTSIDE the shell: they are
// pushed full-screen without the bottom bar, exactly as the prototype does
// (`noNav` screens) and as the old bottom bar effectively behaved.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../core/session/session_epoch.dart';
import '../core/storage/settings_store.dart';

import '../core/storage/secure_storage.dart';
import '../core/network/dio_client.dart';
import '../features/auth/login_screen.dart';
import '../features/auth/onboarding_screen.dart';
import '../features/auth/register_screen.dart';
import '../features/auth/splash_screen.dart';
import '../features/dashboard/dashboard_screen.dart';
import '../features/device_detail/device_detail_screen.dart';
import '../features/devices/devices_screen.dart';
import '../features/devices/parent_devices_screen.dart';
import '../features/energy/energy_screen.dart';
import '../features/energy/home_energy_screen.dart';
import '../features/groups/group_detail_screen.dart';
import '../features/more/more_screen.dart';
import '../features/notifications/notifications_screen.dart';
import '../features/ota/ota_update_screen.dart';
import '../features/gate/gate_control_screen.dart';
import '../features/queued/queued_commands_screen.dart';
import '../features/payments/payment_screen.dart';
import '../features/payments/plan_picker_screen.dart';
import '../features/automations/automations_screen.dart';
import '../features/provisioning/provisioning_screen.dart';
import '../features/scenes/scene_detail_screen.dart';
import '../features/scenes/scenes_screen.dart';
import '../features/settings/profile_screen.dart';
import '../features/local_admin/local_admin_screen.dart';
import '../features/local/local_mode_screen.dart';
import '../features/local/local_schedules_screen.dart';
import '../features/local/local_scenes_screen.dart';
import '../features/auth/mfa_enroll_screen.dart';
import '../features/voice/voice_screen.dart';
import '../features/robi/presentation/voice_commands_screen.dart';
import '../features/robi/presentation/custom_commands_screen.dart';
import '../features/telemetry/telemetry_screen.dart';
import '../features/home/members_screen.dart';
import 'app_shell.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  // Rebuild the whole router at every session boundary. This is what stops the
  // shell's per-branch `GlobalKey<NavigatorState>`s from being reused against a
  // disposed element tree after sign-out -> sign-in (see session_epoch.dart).
  final epoch = ref.watch(sessionEpochProvider);

  // M4 fix: redirect must react to auth-state changes (login/logout/token
  // expiry). GoRouter only re-evaluates redirect when refreshListenable fires,
  // so bridge the Riverpod token provider into a Listenable.
  final authListenable = ValueNotifier<String?>(ref.read(accessTokenProvider));
  ref.listen(accessTokenProvider, (_, value) => authListenable.value = value);
  ref.onDispose(authListenable.dispose);

  // Cold start keeps the branded /splash entry; a router rebuilt because the
  // session changed has already decided where the user belongs.
  final signedIn = ref.read(accessTokenProvider) != null;

  final router = GoRouter(
    // V3-UI-REDESIGN: cold start now opens the splash, which auto-advances to
    // /onboarding after ~2.1 s. A logged-in user is redirected straight to
    // /dashboard by the guard below, so the splash never blocks them.
    initialLocation:
        epoch == 0 ? '/splash' : (signedIn ? '/dashboard' : '/login'),
    refreshListenable: authListenable,
    redirect: (context, state) {
      final isLoggedIn = ref.read(accessTokenProvider) != null;
      final loc = state.matchedLocation;

      // Routes reachable without a session. `splash` and `onboarding` were added
      // by the UI redesign; leaving them out of this set would trap an
      // unauthenticated launch in a redirect loop back to /login.
      final isAuthRoute = loc == '/login' ||
          loc == '/register' ||
          loc == '/splash' ||
          loc == '/onboarding';

      // `/local` is the LOCAL-FIRST path (2026-10-28): the app must be usable
      // with no backend at all, and local control talks straight to the board
      // over Wi-Fi. Gating it behind a login would make it unreachable exactly
      // when it is the only thing that still works. It is public AND stays
      // reachable for a signed-in user (local-first), so it is deliberately not
      // part of `isAuthRoute` — that set is also what a logged-in user gets
      // redirected away from.
      final isLocalMode = loc == '/local' || loc.startsWith('/local/');
      final isPublic = isAuthRoute || isLocalMode;

      if (!isLoggedIn && !isPublic) return '/login';
      if (isLoggedIn && isAuthRoute) return '/dashboard';
      return null;
    },
    routes: [
      // ---- Pre-auth flow: Splash -> Onboarding -> Login ----
      // Full-screen, no bottom bar. Both are reachable while logged out (see the
      // redirect guard above).
      GoRoute(
        path: '/splash',
        builder: (context, state) => const SplashScreen(),
      ),
      GoRoute(
        path: '/onboarding',
        builder: (context, state) => const OnboardingScreen(),
      ),

      // ---- Local mode (no account, no backend) ----
      // Reached automatically from the splash when the backend is unreachable,
      // from the login screen's "Local control" action, or by deep link. Drives
      // the board directly over Wi-Fi (see features/local/local_mode_screen.dart).
      GoRoute(
        path: '/local',
        builder: (context, state) => const LocalModeScreen(),
      ),
      GoRoute(
        path: '/local/schedules',
        builder: (context, state) => const LocalSchedulesScreen(),
      ),
      GoRoute(
        path: '/local/scenes',
        builder: (context, state) => const LocalScenesScreen(),
      ),

      // ---- Auth (no back to dashboard from these) ----
      GoRoute(
        path: '/login',
        builder: (context, state) => const LoginScreen(),
      ),
      GoRoute(
        path: '/register',
        builder: (context, state) => const RegisterScreen(),
      ),

      // =====================================================================
      // Shell — the five tab roots, each with its own Navigator.
      // =====================================================================
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AppShell(navigationShell: navigationShell),
        branches: [
          // ---- Branch 0: Home ----
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/dashboard',
                builder: (context, state) => const DashboardScreen(),
              ),
            ],
          ),
          // ---- Branch 1: Devices ----
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/devices',
                builder: (context, state) {
                  final homeId = state.uri.queryParameters['homeId'] ?? '';
                  return DevicesScreen(homeId: homeId);
                },
              ),
            ],
          ),
          // ---- Branch 2: Automations (scenes live alongside it) ----
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/automations',
                builder: (context, state) {
                  final homeId = state.uri.queryParameters['homeId'] ?? '';
                  return AutomationsScreen(homeId: homeId);
                },
              ),
            ],
          ),
          // ---- Branch 3: Energy (home-level dashboard) ----
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/energy',
                builder: (context, state) {
                  final homeId = state.uri.queryParameters['homeId'] ?? '';
                  return HomeEnergyScreen(homeId: homeId);
                },
              ),
            ],
          ),
          // ---- Branch 4: More (profile, settings, voice, premium) ----
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/more',
                builder: (context, state) => const MoreScreen(),
              ),
            ],
          ),
        ],
      ),

      // =====================================================================
      // Detail routes — full-screen, pushed OVER the shell (no bottom bar).
      // Paths and params are unchanged from before this redesign.
      // =====================================================================
      GoRoute(
        path: '/provisioning',
        builder: (context, state) => const ProvisioningScreen(),
      ),
      // Desktop-repo port still reachable from More → "Parent devices". The
      // bottom-nav Devices tab (/devices) shows the user's OWN DevicesScreen;
      // this dedicated route keeps the ported board list from the desktop repo
      // available without hijacking that tab.
      GoRoute(
        path: '/parent-devices',
        builder: (context, state) {
          final homeId = state.uri.queryParameters['homeId'] ?? '';
          return ParentDevicesScreen(homeId: homeId);
        },
      ),
      GoRoute(
        path: '/settings/mfa',
        builder: (context, state) => const MfaEnrollScreen(),
      ),
      GoRoute(
        path: '/profile',
        builder: (context, state) => const ProfileScreen(),
      ),
      GoRoute(
        path: '/local-admin',
        builder: (context, state) => const LocalAdminScreen(),
      ),
      GoRoute(
        path: '/voice',
        // ?auto=1 starts capturing immediately — used when the wake word opened
        // this screen, so the user does not have to hold a button after saying
        // "Hey Robi".
        builder: (context, state) => VoiceScreen(
          autoStart: state.uri.queryParameters['auto'] == '1',
          // Wake-word mode: a small glowing card, not a full page.
          compact: state.uri.queryParameters['compact'] == '1',
        ),
      ),
      // Human-facing list of every command Robi understands.
      GoRoute(
        path: '/voice-commands',
        builder: (context, state) => const VoiceCommandsScreen(),
      ),
      // User-defined commands / macros (PIN-gateable, hide/lock per command).
      GoRoute(
        path: '/custom-commands',
        builder: (context, state) => const CustomCommandsScreen(),
      ),
      // Design sheet screen 15. Detail-style route (no bottom bar) so it reads
      // as a drill-down from the dashboard bell.
      GoRoute(
        path: '/notifications',
        builder: (context, state) => NotificationsScreen(
          homeId: state.uri.queryParameters['homeId'],
        ),
      ),
      // Design sheet screen 17. Detail-style route (no bottom bar), reached from
      // More. `admin` gates the ADMIN-only rollout controls — start / abort /
      // approve / decline are ADMIN+ per V3-API-SPECIFICATION §9, so a member
      // gets the read-only view instead of a control that would 403.
      GoRoute(
        path: '/ota',
        builder: (context, state) => OtaUpdateScreen(
          homeId: state.uri.queryParameters['homeId'],
          isAdmin: state.uri.queryParameters['admin'] == 'true',
        ),
      ),
      GoRoute(
        path: '/gate',
        builder: (context, state) => GateControlScreen(
          nodeId: state.uri.queryParameters['nodeId'],
          deviceId: state.uri.queryParameters['deviceId'],
          name: state.uri.queryParameters['name'],
          isOnline: state.uri.queryParameters['isOnline'] == 'true',
        ),
      ),
      GoRoute(
        path: '/queued',
        builder: (context, state) => const QueuedCommandsScreen(),
      ),
      GoRoute(
        path: '/node/:id',
        builder: (context, state) =>
            DeviceDetailScreen(nodeId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/node/:id/energy',
        builder: (context, state) =>
            EnergyScreen(nodeId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/node/:id/telemetry',
        builder: (context, state) =>
            TelemetryScreen(nodeId: state.pathParameters['id']!),
      ),
      GoRoute(
        path: '/home/:homeId/members',
        builder: (context, state) =>
            MembersScreen(homeId: state.pathParameters['homeId']!),
      ),
      GoRoute(
        path: '/plans',
        builder: (context, state) => const PlanPickerScreen(),
      ),
      GoRoute(
        path: '/payments/:plan',
        builder: (context, state) => PaymentScreen(
          plan: state.pathParameters['plan']!,
          cycle: state.uri.queryParameters['cycle'] ?? 'MONTHLY',
        ),
      ),
      GoRoute(
        path: '/scenes',
        builder: (context, state) {
          // homeId is passed as a query param because the dashboard resolves it
          // at runtime from GET /api/v3/homes.
          final homeId = state.uri.queryParameters['homeId'] ?? '';
          return ScenesScreen(homeId: homeId);
        },
      ),
      // Design sheet screen 16. Declared AFTER /scenes — go_router matches on
      // the full path pattern, so the static route still wins for exactly
      // `/scenes` while `/scenes/<id>` lands here.
      GoRoute(
        path: '/scenes/:id',
        builder: (context, state) =>
            SceneDetailScreen(sceneId: state.pathParameters['id']!),
      ),

      // ---- Group detail ----
      // Opened from a group card on the home screen, mirroring how a Scenes card
      // opens its own page. homeId/nodeId/name ride as query params because the
      // group id alone is not enough to resolve the board it belongs to.
      GoRoute(
        path: '/groups/:id',
        builder: (context, state) {
          final q = state.uri.queryParameters;
          return GroupDetailScreen(
            groupId: state.pathParameters['id']!,
            homeId: q['homeId'] ?? '',
            nodeId: q['nodeId'] ?? '',
            groupName: q['name'] ?? 'Group',
          );
        },
      ),
    ],
  );
  // The router is rebuilt at every session epoch; disposing it releases its
  // route/scroll/navigator observers instead of leaking one per login.
  ref.onDispose(router.dispose);
  return router;
});

// ---- Locale provider (V3-I18N — Amharic first) ----
// NOTE: the explicit `StateProvider<Locale>` type annotation is REQUIRED. The
// initialiser calls ref.read(localeProvider.notifier) on itself, so without the
// annotation Dart cannot infer the type and fails with
// `top_level_cycle: the type of 'localeProvider' depends on itself`.
final StateProvider<Locale> localeProvider = StateProvider<Locale>((ref) {
  // Load from secure storage on init
  SecureStorage.getLocale().then((saved) {
    if (saved != null) {
      ref.read(localeProvider.notifier).state = Locale(saved);
    }
  });
  return const Locale('am'); // Default: Amharic
});

// ---- Theme mode provider (ADR-009 dark-first + optional light mode) ----
// Persisted in the Hive `settings` box. Dark stays the default, so an existing
// install is unaffected until the user opts into light mode.
final StateProvider<ThemeMode> themeModeProvider =
    StateProvider<ThemeMode>((ref) {
  return SettingsStore.themeMode == 'light' ? ThemeMode.light : ThemeMode.dark;
});
