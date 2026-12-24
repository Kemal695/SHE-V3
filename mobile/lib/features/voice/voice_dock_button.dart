// =============================================================================
// SHE V3 — Voice dock: a movable mic on every page
// =============================================================================
// The mic used to be a FloatingActionButton on three screens only, pinned to
// the bottom-right where it covered list content on small phones — the user
// could neither move it nor reach it from most of the app.
//
// The dock is mounted ABOVE the navigator (in MaterialApp.router's builder),
// so it exists on every route without per-screen wiring, and it is DRAGGABLE:
// press and move to relocate it (it snaps to the nearest screen edge), or
// press and HOLD to talk — the same push-to-talk pipeline the embedded hold
// button uses. A small movement threshold separates the two gestures, so a
// tremble while speaking never walks the button away.
//
// Hidden on the routes where it would be redundant or wrong: the full voice
// screen, auth, onboarding and provisioning.
// =============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/entitlements/entitlement_service.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/voice/robi_wake.dart';
import '../../l10n/app_localizations.dart';
import '../../routing/app_router.dart';
import '../device_detail/node_service.dart';
import '../robi/asr/capture_arbiter.dart';
import '../robi/data/robi_tts.dart';
import '../robi/recorder/voice_entry_policy.dart';
import '../robi/data/voice_diagnostics.dart';
import '../robi/domain/assistant_intelligence.dart';
import '../robi/wake/mic_session.dart';
import '../robi/siri/siri_runtime.dart';
import 'voice_service.dart';

/// Routes where the dock must not float: the voice screen already owns the
/// mic, and auth/onboarding/provisioning have their own primary action.
const Set<String> _hiddenRoutes = {
  '/voice',
  '/voice-commands',
  '/custom-commands',
  '/login',
  '/register',
  '/onboarding',
  '/splash',
  '/provisioning',
};

/// Wraps the app's navigator with the draggable mic overlay.
class VoiceDockHost extends ConsumerStatefulWidget {
  final Widget child;

  const VoiceDockHost({super.key, required this.child});

  @override
  ConsumerState<VoiceDockHost> createState() => _VoiceDockHostState();
}

class _VoiceDockHostState extends ConsumerState<VoiceDockHost> {
  GoRouter? _router;
  String _path = '/';

  static String _pathOf(GoRouter router) {
    final p = router.routerDelegate.currentConfiguration.uri.path;
    return p.isEmpty ? '/' : p;
  }

  void _syncRouter(GoRouter router) {
    if (identical(router, _router)) return;
    _router?.routerDelegate.removeListener(_onRouteChange);
    _router = router;
    router.routerDelegate.addListener(_onRouteChange);
    _path = _pathOf(router);
  }

  void _onRouteChange() {
    final router = _router;
    if (router == null || !mounted) return;
    final p = _pathOf(router);
    if (p != _path) setState(() => _path = p);
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_onRouteChange);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // v11.2 (customer report): `GoRouter.maybeOf(context)` is ALWAYS null
    // here — VoiceDockHost sits in MaterialApp.router's `builder`, ABOVE the
    // Router's InheritedGoRouter — so `_path` stayed '/' forever and the dock
    // was never hidden: the mic icon showed on the login and onboarding pages
    // too. Read the app's own router provider instead.
    _syncRouter(ref.watch(appRouterProvider));
    final preAuth = VoiceEntryPolicy.recorderAllowed(_path) ==
        VoiceEntryDecision.blocked;
    final hidden = preAuth ||
        _hiddenRoutes.any((r) => _path == r || _path.startsWith('$r/'));
    return Stack(
      children: [
        Positioned.fill(child: widget.child),
        if (!hidden) const Positioned.fill(child: IgnorePointer(ignoring: false, child: _DockLayer())),
      ],
    );
  }
}

/// The full-screen gesture layer that carries the button.
///
/// [IgnorePointer] above keeps taps outside the button flowing to the page
/// beneath; only the button itself is hit-testable.
class _DockLayer extends ConsumerStatefulWidget {
  const _DockLayer();

  @override
  ConsumerState<_DockLayer> createState() => _DockLayerState();
}

class _DockLayerState extends ConsumerState<_DockLayer> {
  /// Button offset from the screen's top-left. Starts bottom-right, above the
  /// usual FAB slot. Survives navigation because this layer never unmounts.
  Offset? _position;

  static const double _size = 56;
  static const double _margin = 16;
  static const double _dragThreshold = 14;
  static const Duration _holdDelay = Duration(milliseconds: 160);

  // ── gesture state machine ─────────────────────────────────────────────────
  bool _dragging = false;
  bool _held = false;
  bool _listening = false;
  Offset? _downAt;
  Offset? _lastDrag;
  Timer? _holdTimer;

  String? _homeId;

  /// Spoken recovery line when a push-to-talk capture ends with nothing heard.
  static const String _asrFallbackLine =
      "I didn't hear you — hold the mic and try again.";

  /// True once the current capture delivered a final transcript.
  bool _gotFinal = false;

  /// True from startListening until the session's onDone fires. Kept separate
  /// from `_listening`, which the release handler clears immediately.
  bool _sessionActive = false;

  /// True when the capture was cancelled by dragging instead of released.
  bool _cancelRequested = false;

  /// Last recogniser error for the current capture, for the `asr_error` log.
  String? _lastAsrError;

  @override
  void dispose() {
    _holdTimer?.cancel();
    ref.read(siriRuntimeProvider).end();
    // Owner-scoped (PORT-SPEC §10): a junior end is refused and the live
    // capture survives.
    ref.read(voiceServiceProvider).cancel(owner: CaptureOwner.screen);
    super.dispose();
  }

  Offset _initialPosition(Size size) =>
      Offset(size.width - _size - _margin, size.height - _size - 96);

  void _onPointerDown(PointerDownEvent e, Size size) {
    _downAt = e.position - (context.findRenderObject() as RenderBox).localToGlobal(Offset.zero);
    _downAt = e.localPosition;
    _lastDrag = _position ?? _initialPosition(size);
    _holdTimer = Timer(_holdDelay, () {
      if (_downAt != null && !_dragging) {
        _held = true;
        _beginRecording();
      }
    });
  }

  void _onPointerMove(PointerMoveEvent e, Size size) {
    if (_downAt == null) return;
    final delta = e.localPosition - _downAt!;
    if (!_dragging && !_held) {
      if (delta.distance <= _dragThreshold) return;
      _holdTimer?.cancel();
      _dragging = true;
      // Holding the button still while dragging would pin the mic open.
      if (_listening) {
        _cancelRequested = true;
        _endRecording();
      }
    }
    if (_dragging) {
      setState(() {
        _position = Offset(
          (_lastDrag! + delta)
              .dx
              .clamp(0.0, size.width - _size),
          (_lastDrag! + delta)
              .dy
              .clamp(0.0, size.height - _size),
        );
      });
    }
  }

  void _onPointerUp(Size size) {
    _holdTimer?.cancel();
    if (_held) {
      _endRecording();
    } else if (_dragging) {
      _snapToEdge(size);
    }
    _downAt = null;
    _dragging = false;
    _held = false;
  }

  /// Park the button against the nearest left/right edge so it can never sit
  /// awkwardly mid-screen.
  void _snapToEdge(Size size) {
    final p = _position ?? _initialPosition(size);
    final snapLeft = p.dx + _size / 2 < size.width / 2;
    setState(() {
      _position = Offset(
        snapLeft ? _margin : size.width - _size - _margin,
        p.dy.clamp(0.0, size.height - _size),
      );
    });
  }

  // ── the push-to-talk pipeline (same steps as the embedded hold button) ────

  Future<void> _beginRecording() async {
    _gotFinal = false;
    _cancelRequested = false;
    _lastAsrError = null;
    _sessionActive = false;
    setState(() => _listening = true);

    final availability = await ref.read(voiceAvailabilityProvider.future);
    if (!mounted) return;
    if (!_held) {
      setState(() => _listening = false);
      return;
    }
    if (!availability.available) {
      setState(() => _listening = false);
      _say(availability.reason ?? 'Voice control is unavailable on this phone.',
          error: true);
      return;
    }

    // Plan gate — the dock must enforce it exactly like the screens do.
    final ents = await readEntitlementsOrNull(ref);
    if (!mounted) return;
    if (!_held) {
      setState(() => _listening = false);
      return;
    }
    if (ents != null && !ents.allows('voice.manual_control')) {
      setState(() => _listening = false);
      await showEntitlementLock(
        context,
        ents['voice.manual_control'],
        featureLabel:
            AppLocalizations.of(context)?.featureVoiceControl ?? 'voice control',
      );
      return;
    }

    // Capture #7 had zero push-to-talk sessions and no log of where the path
    // stopped. Run the real chain through MicSessionProbe and write one
    // `mic_probe` JSONL row naming the step that failed (PORT-SPEC §5).
    final service = ref.read(voiceServiceProvider);
    // Wake event (PORT-SPEC §7): a hold-to-talk capture opens the session.
    // No follow-up listener is installed here — the dock has no persistent
    // orb, so the window is logged but the mic is not silently re-opened.
    ref.read(siriRuntimeProvider).wake();
    final firstResult = Completer<Object?>();
    _sessionActive = true;
    final probe = MicSessionProbe(
      entitled: () async => ents == null || ents.allows('voice.manual_control'),
      permissionGranted: () async => availability.available,
      recognizerReady: () async => !service.isListening,
      pauseWake: () => robiWake.pause(),
      startRecognizer: () => service.startListening(
        pushToTalk: true,
        owner: CaptureOwner.screen,
        onResult: (text, isFinal, _) {
          if (!firstResult.isCompleted) firstResult.complete(text);
          if (isFinal) {
            _gotFinal = true;
            _sessionActive = false;
            _run(text);
          }
        },
        onError: (message, code) {
          if (!firstResult.isCompleted) {
            firstResult.completeError(StateError('$message (${code ?? '?'})'));
          }
          _lastAsrError = '$message (${code ?? '?'})';
          VoiceLog.log('asr_error: $_lastAsrError');
          VoiceDiagnostics.traceError('asr_error', _lastAsrError!);
        },
        onDone: () {
          if (!mounted) return;
          final wasActive = _sessionActive;
          _sessionActive = false;
          if (_listening) setState(() => _listening = false);
          unawaited(robiWake.resume());
          if (wasActive && !_gotFinal && !_cancelRequested) {
            if (_lastAsrError != null) {
              VoiceLog.log('asr_error: capture ended with nothing heard '
                  '($_lastAsrError)');
            }
            ref.read(siriRuntimeProvider).silence();
            _say(_asrFallbackLine, error: true);
            unawaited(RobiTts.instance.speak(_asrFallbackLine));
          }
        },
      ),
      awaitFirstResult: (timeout) => firstResult.future.timeout(
        timeout,
        onTimeout: () => null,
      ),
    );
    final report = await probe.run();
    VoiceLog.log(jsonEncode(report.toJson()));
    if (!mounted) return;
    if (!_held) {
      setState(() => _listening = false);
      unawaited(robiWake.resume());
      return;
    }
  }

  Future<void> _endRecording() async {
    if (mounted && _listening) setState(() => _listening = false);
    await ref.read(voiceServiceProvider).stopListening(owner: CaptureOwner.screen);
  }

  Future<void> _run(String transcript) async {
    if (!mounted) return;
    setState(() => _listening = false);

    final homeId = await _resolveHomeId();
    final service = ref.read(voiceServiceProvider);
    try {
      final result = await service.handleSiri(
        transcript,
        homeId: homeId,
        latinDeviceTokens: !service.transcriptIsAmharic,
      );
      // Capture #22: a clarification question arrives with an UNKNOWN intent
      // (`action: VoiceAction.unknown`) and `awaitingAnswer: true`. The dock
      // read `intent.isUnknown` as a parse failure: it showed the fallback
      // line and spoke NOTHING, so the question ("Socket 4 — on, off, or
      // status?") was never heard and the answer round never opened (zero
      // `awaitAnswer` cues in the whole capture). A question is a message
      // like any other: speak it and announce the answer round.
      final awaiting = result.awaitingAnswer;
      final speakable = awaiting || !result.intent.isUnknown;
      final line =
          speakable ? result.message : assistantFallback(transcript: transcript);
      _say(line);
      if (speakable && line.isNotEmpty) {
        unawaited(ref.read(siriRuntimeProvider).speak(line, awaiting: awaiting));
      }
    } catch (e) {
      _say('Command failed: $e', error: true);
    } finally {
      unawaited(robiWake.resume());
    }
  }

  Future<String> _resolveHomeId() async {
    final cached = _homeId;
    if (cached != null) return cached;
    var resolved = '00000000-0000-0000-0000-000000000001';
    try {
      final homes = await ref.read(nodeServiceProvider).listHomes();
      if (homes.isNotEmpty) {
        final id = homes.first.id;
        if (id != null && id.isNotEmpty) resolved = id;
      }
    } catch (_) {/* offline — the default home */}
    _homeId = resolved;
    return resolved;
  }

  void _say(String text, {bool error = false}) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(
        content: Text(text),
        duration: Duration(seconds: error ? 4 : 2),
        backgroundColor: error ? V3Colors.error : null,
      ));
  }

  // ── render ────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, constraints) {
      final size = constraints.biggest;
      final pos = _position ?? _initialPosition(size);
      return Listener(
        behavior: HitTestBehavior.deferToChild,
        onPointerDown: (e) => _onPointerDown(e, size),
        onPointerMove: (e) => _onPointerMove(e, size),
        onPointerUp: (_) => _onPointerUp(size),
        onPointerCancel: (_) => _onPointerUp(size),
        child: Stack(
          children: [
            Positioned(
              left: pos.dx,
              top: pos.dy,
              child: _MicButton(listening: _listening, dragging: _dragging),
            ),
          ],
        ),
      );
    });
  }
}

/// The visible button.
class _MicButton extends StatelessWidget {
  final bool listening;
  final bool dragging;

  const _MicButton({required this.listening, required this.dragging});

  @override
  Widget build(BuildContext context) {
    final p = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOut,
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: listening ? p.primary : p.surface,
        border: Border.all(
          color: listening ? p.primary : p.primary.withValues(alpha: 0.45),
          width: 1.4,
        ),
        boxShadow: listening
            ? [
                BoxShadow(
                  color: p.primary.withValues(alpha: 0.55),
                  blurRadius: 22,
                  spreadRadius: 2,
                ),
              ]
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.28),
                  blurRadius: 8,
                  offset: const Offset(0, 2),
                ),
              ],
      ),
      child: Icon(
        dragging ? Icons.open_with : (listening ? Icons.mic : Icons.mic_none),
        size: 24,
        color: listening ? Colors.white : p.primary,
      ),
    );
  }
}
