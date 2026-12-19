// =============================================================================
// SHE V3 — Robi wake word bridge (Phase 4, Stage 2)
// =============================================================================
// Talks to RobiWakeService.kt. See docs/robi-phase4-wake-word.md.
//
// The detector is grammar-restricted to "hey robi", runs entirely on the phone,
// and reports only that the phrase was heard. Command interpretation stays in
// the Dart engine — this file never decides what a command means.
//
// Events: downloading (percent) | ready | hey_robi | error | stopped
// =============================================================================

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';

import '../logging/app_logger.dart';

/// What the wake-word service is doing, as far as the UI can honestly tell.
enum RobiWakePhase {
  /// Not enabled.
  off,

  /// Service starting; no event yet.
  starting,

  /// Fetching the ~39 MB speech model for the first time.
  downloading,

  /// Notification is up and tapping it opens the mic. **The microphone is NOT
  /// held**, so normal in-app voice commands keep working.
  armed,

  /// Continuous detection: microphone open, waiting for the phrase. This BLOCKS
  /// the normal in-app voice commands, because the mic is exclusive.
  listening,

  /// Something failed — [RobiWakeState.detail] says what.
  error,
}

class RobiWakeState {
  final RobiWakePhase phase;

  /// 0-100 while downloading; an error message while in [RobiWakePhase.error].
  final String? detail;

  const RobiWakeState(this.phase, {this.detail});

  static const off = RobiWakeState(RobiWakePhase.off);
}

class RobiWake {
  const RobiWake();

  static const _method = MethodChannel('she/robi');
  static const _events = EventChannel('she/robi/events');

  /// Detector sensitivity (0..1) from the app's WakePolicy. 0.55 is the
  /// shipped baseline; the policy's ladder moves it after misses and false
  /// wakes (PR #118). Kept here so every `start`/`resume` re-applies the
  /// current value before the detector opens the microphone.
  static double _sensitivity = 0.55;

  /// Push the policy's current sensitivity to the native detector.
  Future<void> setSensitivity(double value) async {
    _sensitivity = value.clamp(0.0, 1.0).toDouble();
    await _pushSensitivity();
  }

  Future<void> _pushSensitivity() async {
    try {
      await _method.invokeMethod<void>(
        'setSensitivity',
        {'sensitivity': _sensitivity},
      );
    } catch (_) {
      // Expected on platforms without the native service; the detector keeps
      // its shipped default.
    }
  }

  /// Start Robi.
  ///
  /// [continuous] = false (default) shows the notification and takes NO
  /// microphone, so the normal in-app voice commands keep working.
  /// [continuous] = true opens the microphone and runs the detector — it makes
  /// the mic exclusive, which stops normal voice commands from working.
  Future<bool> start({bool continuous = false}) async {
    // The microphone is only needed for continuous detection. Arming the
    // notification does not require it, so do not ask for it then.
    if (continuous) {
      final mic = await Permission.microphone.request();
      if (!mic.isGranted) return false;
    }

    // `Permission.notification` is a no-op below API 33. Required either way:
    // Android will not let the service run without showing a notification.
    final notifications = await Permission.notification.request();
    if (notifications.isPermanentlyDenied) return false;

    await _pushSensitivity();
    try {
      await _method.invokeMethod<String>('start', {'continuous': continuous});
      return true;
    } on PlatformException {
      return false;
    }
  }

  Future<void> stop() async {
    try {
      await _method.invokeMethod<String>('stop');
    } on PlatformException {
      // The UI re-reads the real state anyway.
    }
  }

  /// Hand the microphone to the voice session.
  ///
  /// Called when a session opens. The detector releases the mic and stays off
  /// until [resume] — a timer-based re-arm is what used to steal the mic back
  /// mid-command and leave the screen stuck on "Listening…".
  Future<void> pause() async {
    try {
      await _method.invokeMethod<void>('pause');
    } catch (_) {
      // Expected: the service may not be running, or the channel may be absent
      // on a platform without MainActivity. Either way there is nothing to
      // pause — and this MUST NOT throw, or the caller's `await pause()` would
      // skip opening the recognizer and leave the screen stuck on "Listening…".
    }
  }

  /// Show [text] in Robi's notification.
  ///
  /// This is the only feedback possible when no window can be shown — on the
  /// lock screen, or with another app in front.
  Future<void> notify(String text) async {
    try {
      await _method.invokeMethod<void>('notify', {'text': text});
    } catch (_) {
      // Expected: no service to notify; nothing to do.
    }
  }

  /// Give the microphone back to the detector after the session closes.
  Future<void> resume() async {
    // Apply the wake policy's current sensitivity before the detector starts
    // (PORT-SPEC §1.2) — the native side rebuilds its spotter when it moved.
    await _pushSensitivity();
    try {
      await _method.invokeMethod<void>('resume');
    } catch (_) {
      // Expected: the service may not be running; nothing to resume.
    }
  }

  Future<bool> isRunning() async {
    try {
      return await _method.invokeMethod<bool>('isRunning') ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// True once the speech model is unpacked on the device.
  Future<bool> modelInstalled() async {
    try {
      return await _method.invokeMethod<bool>('modelInstalled') ?? false;
    } on PlatformException {
      return false;
    }
  }

  /// True when the detector currently holds the microphone (continuous
  /// "Hey Robi"). The Settings tile reads this so its switch reflects the
  /// SERVICE — a widget-local flag reset to false on every reopen, which made
  /// the tile show "armed" while the detector was actually listening.
  Future<bool> isContinuous() async {
    try {
      return await _method.invokeMethod<bool>('isContinuous') ?? false;
    } catch (e) {
      // Expected when the service is not running / the channel is absent.
      appLogger.d('robi wake isContinuous failed: $e');
      return false;
    }
  }

  /// Raw (event, detail) pairs from the service.
  ///
  /// The mapped stream is CACHED on purpose. `receiveBroadcastStream()` creates a
  /// new channel subscription per call, and the native side pairs onListen /
  /// onCancel with those subscriptions — so two callers meant two subscriptions,
  /// and cancelling either one (the Settings tile being disposed) tore down the
  /// other (the app-level listener). The symptom was exact: the wake word fired
  /// in the native log, but nothing in the UI ever happened after visiting
  /// Settings once. One cached broadcast stream = one subscription.
  static Stream<({String event, String? detail})>? _cached;

  Stream<({String event, String? detail})> events() => _cached ??=
      _events.receiveBroadcastStream().map((e) {
        final map = (e as Map).cast<Object?, Object?>();
        return (
          event: map['event']?.toString() ?? '',
          detail: map['detail']?.toString(),
        );
      });
}

const robiWake = RobiWake();
