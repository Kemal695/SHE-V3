// =============================================================================
// SHE V3 — App logger (MOB-09)
// =============================================================================
// One logging seam for the whole app. The global error handlers in main()
// route through it, and a crash reporter (Crashlytics or a self-hosted
// endpoint, per V3-PRIVACY-COMPLIANCE — still a product decision) attaches
// here when chosen, without touching call sites.
//
// Behaviour:
//   debug/profile — human-readable prints (visible in `flutter run`).
//   release       — WARN/ERROR only, via dart:developer so logcat / os_log
//                   still record them.
// =============================================================================

import 'dart:developer' as dev;

import 'package:flutter/foundation.dart';

enum AppLogLevel { debug, info, warn, error }

class AppLogger {
  void d(String message) => _log(AppLogLevel.debug, message);
  void i(String message) => _log(AppLogLevel.info, message);
  void w(String message) => _log(AppLogLevel.warn, message);

  void e(String message, {Object? error, StackTrace? stackTrace}) {
    _log(AppLogLevel.error, message, error: error, stackTrace: stackTrace);
  }

  void _log(AppLogLevel level, String message,
      {Object? error, StackTrace? stackTrace}) {
    final label = switch (level) {
      AppLogLevel.debug => 'DEBUG',
      AppLogLevel.info => 'INFO',
      AppLogLevel.warn => 'WARN',
      AppLogLevel.error => 'ERROR',
    };
    final line = '[$label] $message${error != null ? ' ($error)' : ''}';

    if (kDebugMode || kProfileMode) {
      debugPrint(line);
      if (stackTrace != null) debugPrint('$stackTrace');
    } else {
      // Release: warnings and errors only.
      //
      // `dev.log` alone is NOT enough: it goes through the VM-service
      // developer stream, which an AOT release build has no listener for, so
      // the line is silently dropped and the shipped app becomes a black box
      // — a widget that throws in release shows "Something went wrong" with
      // no way to learn what actually failed. `debugPrint` writes to stdout,
      // which Android forwards to logcat under the `flutter` tag, so the
      // message (and stack) survive into a release build.
      if (level != AppLogLevel.debug) {
        dev.log(line, name: 'she');
        debugPrint(line);
        if (stackTrace != null) debugPrint('$stackTrace');
      }
    }
  }
}

final appLogger = AppLogger();
