// =============================================================================
// SHE V3 — main.dart
// =============================================================================
// V3-MOBILE-APP §3. Entry point.
// =============================================================================

import 'dart:async';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'app.dart';
import 'core/constants/api_constants.dart';
import 'core/logging/app_logger.dart';
import 'core/network/dio_client.dart';
import 'core/offline/offline_automations.dart';
import 'core/storage/secure_storage.dart';
import 'features/robi/data/custom_voice_store.dart';
import 'core/storage/settings_store.dart';
import 'core/local/local_store_sync.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // ---- MOB-09: global error handlers, wired BEFORE anything can throw ----
  //
  // Three layers:
  //   1. FlutterError.onError — framework errors (build/layout), previously
  //      printed to console and dropped in release.
  //   2. PlatformDispatcher.instance.onError — everything uncaught in async
  //      zones; returning true marks it handled so the app does not die.
  //   3. ErrorWidget.builder — a crashed widget renders a release-safe message
  //      instead of the red error screen WITH STACK TRACE (which leaked code
  //      structure into screenshots).
  // All three log through the app logger; a crash-reporter (Crashlytics or a
  // self-hosted endpoint, per V3-PRIVACY-COMPLIANCE) attaches HERE when one is
  // chosen — that is a product decision, recorded in the review as open.
  FlutterError.onError = (details) {
    appLogger.e('FlutterError: ${details.exception}',
        error: details.exception, stackTrace: details.stack);
    FlutterError.presentError(details); // keep the debug-console behaviour
  };
  PlatformDispatcher.instance.onError = (error, stack) {
    appLogger.e('Uncaught platform error: $error',
        error: error, stackTrace: stack);
    return true; // handled — the app keeps running
  };
  ErrorWidget.builder = (details) {
    // Deliberately NOT localized (MOB-13 exception): in this SDK
    // `FlutterErrorDetails.context` is a DiagnosticsNode, not a BuildContext,
    // so AppLocalizations.of() cannot be reached from here — and the crash
    // screen must never itself throw. Developer-facing stack traces are
    // English-only per V3-I18N §2.3 anyway.
    const message = 'Something went wrong. Restart the app if this persists.';
    return const Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: Color(0xFF18181B),
        child: Center(
          child: Padding(
            padding: EdgeInsets.all(24),
            child: Text(message, textAlign: TextAlign.center),
          ),
        ),
      ),
    );
  };

  // Initialize Hive.
  // NOTE (MOB-06 correction): the she_cache / pending_commands boxes are NOT
  // encrypted — Hive stores them as plaintext files (the README used to claim
  // an "encrypted cache", which was false). The custom-commands box below IS
  // encrypted (AES key in SecureStorage). Device credentials (PoP) never go
  // in any Hive box; they live in SecureStorage.

  // MOB-08: a non-dev build whose URLs are not https/wss is a packaging
  // mistake — fail loudly at startup instead of silently talking cleartext.
  if (!ApiConstants.envSchemesValid) {
    throw StateError(
      'Non-dev build (APP_ENV=${ApiConstants.appEnv}) must use https/wss URLs '
      '(API_BASE_URL/WS_BASE_URL). Rebuild with --dart-define=APP_ENV=prod '
      'and TLS URLs, or APP_ENV=dev for local development.',
    );
  }
  await Hive.initFlutter();
  // Secure storage must be ready BEFORE the encrypted custom-commands box, whose
  // AES key lives there.
  await SecureStorage.init();
  // MOB-06: prime the in-memory PoP mirror from SecureStorage before any
  // widget can read SettingsStore.localPop.
  await SettingsStore.loadLocalPop();
  await Hive.openBox('she_cache');
  await Hive.openBox('pending_commands');
  // Automations created while offline, awaiting cloud sync (OfflineAutomationService).
  await Hive.openBox(pendingAutomationsBox);
  // User-defined voice commands (custom phrases / macros). ENCRYPTED: these can
  // contain private phrases, so they must not sit in plaintext on disk.
  final hiveKey = await SecureStorage.getOrCreateHiveKey();
  await Hive.openBox(
    customCommandsBox,
    encryptionCipher: HiveAesCipher(hiveKey),
  );
  // User preferences (base URL overrides, etc.) — must be open before any
  // provider reads SettingsStore.
  await Hive.openBox(SettingsStore.boxName);

  // ---- Session restore (bugfix 2026-10-03, hardened 2026-10-04) ----
  // The access token is in-memory only by design (V3-SECURITY-MODEL §1.1) but
  // the refresh token IS persisted. Nothing used to read it at startup, so
  // `accessTokenProvider` began every launch as null and the router guard sent
  // the user straight to /login — every relaunch looked like a forced logout
  // even though the session was still valid on the server.
  //
  // Restoring here (before runApp, so the first router evaluation already sees
  // the token) makes a warm relaunch land on /dashboard instead.
  final container = ProviderContainer();
  // LOCAL-FIRST (2026-10-28): restoring against an unreachable backend used to
  // block launch for the whole connect timeout (8 s) — a black screen on a phone
  // that is simply not on the same Wi-Fi. Cap the wait at 3 s. The refresh keeps
  // running in the background; if it later succeeds, `accessTokenProvider` (the
  // router's refreshListenable) fires and the guard moves the user on its own.
  await restoreSession(container)
      .timeout(const Duration(seconds: 3), onTimeout: () => false);

  // LOCAL-FIRST (kit M5): instantiate the reconnect reconciler so the R5 sync
  // exists from launch. The provider's own ref.listen does the work; this line
  // only creates it — reading it has no side effects of its own.
  container.read(localStoreSyncProvider);

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const SheApp(),
    ),
  );
}
