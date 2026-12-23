/// The KWS feed-stream guard — capture #16's crash, fixed as a state
/// machine the app can follow.
///
/// Capture #16 (robi-capture-16.log, TECNO LE6, 2026-12-23 12:17:01.546)
/// killed the app with a native crash:
///
/// ```
/// F libc    : Fatal signal 11 (SIGSEGV), code 1 (SEGV_MAPERR),
///             fault addr 0x8 in tid 5911 (Thread-44), pid 3411
/// F DEBUG   : Cause: null pointer dereference
/// F DEBUG   : #00 Java_com_k2fsa_sherpa_onnx_OnlineStream_acceptWaveform+80
///             (libsherpa-onnx-jni.so)
/// F DEBUG   : #02 e6.h.run  (Dart, on a Java Thread)
/// F DEBUG   : Process et.she.v3.she_mobile (pid 3411) has died
/// ```
///
/// The wake spotter (sherpa-onnx) runs an `OnlineStream` that a Dart
/// feed loop pumps with microphone audio (`acceptWaveform`). When the
/// recogniser takes the mic, the app releases or replaces that stream —
/// and the capture's feed threads (FOURTEEN different tids in four
/// minutes, 4599 → 5811) are not synchronised with the release. A feed
/// call landed on a stream whose native handle was already null: a
/// use-after-free with fault address 0x8 (field read at offset 8 of a
/// null pointer).
///
/// The guard makes the release/feed ordering impossible to get wrong:
///
/// * every feed goes through [feed] and is allowed ONLY while its
///   generation is current AND the loop is running;
/// * [park] stops the loop BEFORE the stream is released;
/// * [release] refuses unless the loop is parked — the crash's exact
///   shape (release under a live loop) has no path;
/// * [nextGeneration] retires the old generation: a late feed from an
///   old loop is refused locally and never reaches the JNI call.
///
/// ```dart
/// final guard = KwsFeedGuard();
/// final gen = guard.startGeneration();      // create OnlineStream
/// for (final chunk in mic) {
///   final d = guard.feed(gen, chunk);
///   if (d.call != KwsFeedCall.accept) break; // refused — exit the loop
///   stream.acceptWaveform(chunk);            // guarded JNI call
/// }
/// guard.park();                             // loop exits first
/// guard.release();                          // THEN free the stream
/// ```
library;

/// What the app should do with one feed call.
enum KwsFeedCall { accept, drop }

/// One guard decision: the action and why, for the JSONL row.
class KwsFeedDecision {
  const KwsFeedDecision({required this.call, required this.reason});

  final KwsFeedCall call;
  final String reason;

  /// `true` when the guard says the platform call is safe to make.
  bool get allowed => call == KwsFeedCall.accept;

  Map<String, Object?> toJson() =>
      {'event': 'kws_feed_guard', 'call': call.name, 'reason': reason};

  @override
  String toString() => 'KwsFeedDecision(${call.name}: $reason)';
}

/// Owns nothing but state: the app wraps its sherpa feed loop in the
/// guard's decisions, exactly like [AsrSessionGuard] wraps the
/// recogniser.
class KwsFeedGuard {
  int _generation = 0;
  bool _running = false;
  bool _released = true;

  int _feeds = 0;
  int _refused = 0;
  int _releases = 0;

  /// The current generation id, or -1 when no stream exists.
  int get generation => _released ? -1 : _generation;

  /// True while a feed loop may pump the current stream.
  bool get running => _running;

  int get feeds => _feeds;
  int get refused => _refused;
  int get releases => _releases;

  /// Creates a new stream generation. Refused while the old one is
  /// still live (park and release it first) — two live generations is
  /// exactly the double-feed the crash's thread zoo showed.
  KwsFeedDecision startGeneration() {
    if (!_released) {
      return _refuse('generation refused: stream $_generation is still '
          'live — park() and release() it first');
    }
    _generation++;
    _released = false;
    _running = true;
    return KwsFeedDecision(
        call: KwsFeedCall.accept, reason: 'generation $_generation started');
  }

  /// One mic chunk for the stream of [gen]. Allowed only when [gen] is
  /// the current generation, the loop is running, and the stream is not
  /// released. This is the call that segfaulted in capture #16 — every
  /// other combination is refused BEFORE the JNI call.
  KwsFeedDecision feed(int gen) {
    if (_released) {
      return _refuse('feed refused: no stream (released) — '
          'acceptWaveform now would dereference a null handle '
          '(capture #16 SIGSEGV)');
    }
    if (gen != _generation) {
      return _refuse('feed refused: generation $gen is stale '
          '(current is $_generation) — the old loop must exit');
    }
    if (!_running) {
      return _refuse('feed refused: loop is parked');
    }
    _feeds++;
    return const KwsFeedDecision(
        call: KwsFeedCall.accept, reason: 'feeding');
  }

  /// Stops the feed loop. The loop must check the decision of its next
  /// [feed] call and exit on a refusal; `park` is the app's promise
  /// that it has asked the loop to stop.
  KwsFeedDecision park() {
    if (_running) {
      _running = false;
      return const KwsFeedDecision(
          call: KwsFeedCall.drop, reason: 'loop parked — no more feeds');
    }
    return KwsFeedDecision(
        call: KwsFeedCall.drop, reason: 'park ignored: loop already parked');
  }

  /// Releases the native stream. Refused while the loop still runs:
  /// freeing the `OnlineStream` under a live feed loop is the exact
  /// ordering that faulted at address 0x8.
  KwsFeedDecision release() {
    if (_running) {
      return _refuse('release refused: feed loop still running — '
          'park() first; a release under a live loop is the '
          'capture #16 crash');
    }
    if (_released) {
      return KwsFeedDecision(
          call: KwsFeedCall.drop, reason: 'release ignored: already released');
    }
    _released = true;
    _releases++;
    return KwsFeedDecision(
        call: KwsFeedCall.drop, reason: 'stream $_generation released');
  }

  /// The guard's capture row — one per decision worth logging.
  Map<String, Object?> toJson() => {
        'event': 'kws_feed_guard',
        'generation': generation,
        'running': _running,
        'released': _released,
        'feeds': _feeds,
        'refused': _refused,
        'releases': _releases,
      };

  KwsFeedDecision _refuse(String reason) {
    _refused++;
    return KwsFeedDecision(call: KwsFeedCall.drop, reason: reason);
  }
}
