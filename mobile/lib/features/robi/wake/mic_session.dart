/// The push-to-talk readiness probe — capture #7, item 4.
///
/// The customer reported that the in-app microphone does not work; only the
/// hands-free wake path does. The capture proves the absence: **all 20
/// sessions** are `capture: start (pushToTalk=false fromWake=true)`, there is
/// no `pushToTalk=true` row, and there is no crash, permission or entitlement
/// error. The path never reached the recogniser, and nothing logged where it
/// stopped.
///
/// This file is that missing log. The app runs one [MicSessionProbe] per
/// press-and-hold and writes the resulting [MicProbeReport] as one JSONL row.
/// The row names the step that failed, so the next capture answers "where
/// does the in-app mic die?" instead of "does it work?".
library;

/// The steps a press-and-hold must pass through, in order.
enum MicStep {
  /// The voice feature is available for this plan.
  entitlement,

  /// The microphone permission is granted.
  permission,

  /// The recogniser is available and not already listening.
  recognizerReady,

  /// The wake spotter is paused so it does not eat the first word.
  wakePaused,

  /// The recogniser session started.
  started,

  /// A first result or a recogniser error arrived inside the deadline.
  firstResult,
}

class MicProbeReport {
  const MicProbeReport({
    required this.reached,
    required this.ok,
    required this.failedAt,
    required this.reason,
    required this.elapsed,
  });

  /// The last step that completed.
  final MicStep reached;

  /// True when the whole chain completed and a result arrived.
  final bool ok;

  /// The step that failed, when [ok] is false.
  final MicStep? failedAt;

  /// Human-readable reason, for the log and the support ticket.
  final String reason;

  final Duration elapsed;

  Map<String, Object?> toJson() => {
        'event': 'mic_probe',
        'ok': ok,
        'reached': reached.name,
        'failed_at': failedAt?.name,
        'reason': reason,
        'elapsed_ms': elapsed.inMilliseconds,
      };

  @override
  String toString() => 'MicProbeReport(ok=$ok, reached=${reached.name}, '
      'failedAt=${failedAt?.name}, reason=$reason)';
}

/// Runs the chain. Every step is a function the app supplies, so the probe
/// tests the real app path and stays testable here with stubs.
class MicSessionProbe {
  MicSessionProbe({
    required this.entitled,
    required this.permissionGranted,
    required this.recognizerReady,
    required this.pauseWake,
    required this.startRecognizer,
    required this.awaitFirstResult,
    this.firstResultTimeout = const Duration(seconds: 8),
  });

  final Future<bool> Function() entitled;
  final Future<bool> Function() permissionGranted;
  final Future<bool> Function() recognizerReady;
  final Future<void> Function() pauseWake;
  final Future<void> Function() startRecognizer;
  final Future<Object?> Function(Duration timeout) awaitFirstResult;

  /// How long the recogniser gets to produce a first result or an error
  /// before the probe calls it dead.
  final Duration firstResultTimeout;

  Future<MicProbeReport> run() async {
    final watch = Stopwatch()..start();

    if (!await entitled()) {
      return _fail(MicStep.entitlement, watch,
          'the voice feature is not enabled for this plan');
    }
    if (!await permissionGranted()) {
      return _fail(MicStep.permission, watch,
          'microphone permission is not granted');
    }
    if (!await recognizerReady()) {
      return _fail(MicStep.recognizerReady, watch,
          'the recogniser is unavailable or already listening');
    }
    try {
      await pauseWake();
    } catch (e) {
      return _fail(MicStep.wakePaused, watch, 'pausing the wake spotter threw: $e');
    }
    try {
      await startRecognizer();
    } catch (e) {
      return _fail(MicStep.started, watch, 'starting the recogniser threw: $e');
    }
    try {
      final result = await awaitFirstResult(firstResultTimeout);
      if (result == null) {
        return _fail(MicStep.firstResult, watch,
            'no result and no recogniser error within '
            '${firstResultTimeout.inSeconds}s');
      }
      return MicProbeReport(
        reached: MicStep.firstResult,
        ok: true,
        failedAt: null,
        reason: 'a recogniser result arrived',
        elapsed: watch.elapsed,
      );
    } catch (e) {
      return _fail(MicStep.firstResult, watch, 'the recogniser threw: $e');
    }
  }

  MicProbeReport _fail(MicStep at, Stopwatch watch, String reason) =>
      MicProbeReport(
        reached: at,
        ok: false,
        failedAt: at,
        reason: reason,
        elapsed: watch.elapsed,
      );
}
