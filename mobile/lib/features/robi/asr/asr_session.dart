/// The recogniser lifecycle guard — capture #13's main error, fixed as
/// a state machine the app can follow instead of a rule it must
/// remember.
///
/// Capture #13 (robi-capture-13.log, TECNO LE6, 10 minutes) recorded
/// six recogniser errors in 25 sessions, and three of them were the
/// APP's own calls, not the recogniser's:
///
/// 1. `16:04:15.471 RobiSpeech: recognizer destroyed`
///    `16:04:15.471 RobiVoice:  asr error: client (5) — listening again (1/1)`
///    `16:04:15.476 E/SpeechRecognizer: not connected to the recognition service`
///
///    The error-restart path destroyed the recogniser and then called
///    it in the same breath. Calling a destroyed recogniser is exactly
///    what "not connected to the recognition service" means.
///
/// 2. `16:03:53.260 W/RecognitionService:
///        stopListening called with no preceding startListening - ignoring`
///    `16:03:53.260 E/RobiSpeech: error client`
///
///    A `stopListening()` fired after the service had already ended
///    the session (the no-match before it). The service answers the
///    stray stop with an error the customer hears as a failure.
///
/// 3. The restart came ~230 ms after the error — fast enough to race
///    the recognition service's own teardown, which shows up as
///    `error client (5)` on the NEXT session (`code-13` appeared once
///    too: the service was switching language packs mid-restart).
///
/// The guard owns none of the platform. The app wraps every
/// `SpeechRecognizer` call in the guard's decisions, feeds the
/// recogniser's events back, and the impossible states simply have no
/// path: a stop after an error is ignored and logged, a call after a
/// destroy is ignored and logged, a restart before the settle window
/// has passed is deferred with the reason. Pure state, injectable
/// clock, one JSONL row per decision — the capture can prove it.
///
/// ```dart
/// final guard = AsrSessionGuard();
///
/// // Starting a session (wake, push-to-talk, follow-up):
/// var d = guard.start();
/// if (d.call == AsrCall.start) recognizer.startListening(intent);
/// logger.json(d.toJson());
///
/// // The recogniser events:
/// guard.onListening();              // onReadyForSpeech
/// guard.onResult();                 // onResults / onPartialResults
/// guard.onError(error);             // onError(errorCode)
///
/// // Ending a session (user done, screen closed):
/// d = guard.stop();
/// if (d.call == AsrCall.stop) recognizer.stopListening();
/// ```
///
/// With `WakePolicy` (the capture #7 ladder): when a recogniser error
/// has `restartRecommended`, feed the policy
/// `policy.onAttempt(WakeOutcome.asrError)`; when its decision says
/// `restartAudioSession`, that restart is `guard.destroy()`, wait for
/// `guard.canRestart`, then `guard.start()` — never an immediate
/// destroy-and-start in one frame.
library;

/// The guard's view of the recogniser session.
enum AsrState {
  /// No recogniser exists (never created, or destroyed).
  detached,

  /// `startListening` was issued; the first event has not arrived.
  starting,

  /// The recogniser reported ready or a first result.
  listening,

  /// The session ended — a final result, a stop, or an error. Calls
  /// other than `start` (after the settle window) or `destroy` are
  /// ignored here: this is where the capture's stray `stopListening`
  /// came from.
  ended,
}

/// What the app should actually do to the platform recogniser.
enum AsrCall { none, start, stop, cancel, destroy }

/// One guard decision: the call to make (if any) and why, so the log
/// row explains the no-ops instead of hiding them.
class AsrDecision {
  const AsrDecision({required this.call, required this.reason});

  /// The platform call to make. `none` means "do nothing" — the state
  /// machine refused, and [reason] says why.
  final AsrCall call;
  final String reason;

  Map<String, Object?> toJson() =>
      {'event': 'asr_guard', 'call': call.name, 'reason': reason};

  @override
  String toString() => 'AsrDecision(${call.name}: $reason)';
}

/// An Android `SpeechRecognizer` error code, classified by what the app
/// should do next. The capture's three codes: `client (5)` — restart;
/// `no-match (7)` — nothing was said, not a failure; `code-13`
/// (`languageSwitching`) — the service is swapping language packs,
/// restart after the settle window.
class AsrError {
  const AsrError({
    required this.code,
    required this.name,
    required this.restartRecommended,
    required this.guidance,
  });

  final int code;
  final String name;

  /// True when the honest recovery is to recreate the recogniser
  /// session (after the settle window). False when a retry would fail
  /// the same way (permissions, unsupported language) or when the
  /// error is not a fault at all (no-match).
  final bool restartRecommended;

  /// One line for the JSONL row and the capture report.
  final String guidance;

  static final Map<int, AsrError> _byCode = {
    1: AsrError(
        code: 1, name: 'networkTimeout', restartRecommended: false,
        guidance: 'retry after a backoff'),
    2: AsrError(
        code: 2, name: 'network', restartRecommended: false,
        guidance: 'offline or flaky — retry later'),
    3: AsrError(
        code: 3, name: 'audio', restartRecommended: true,
        guidance: 'the mic path died — restart the audio session'),
    4: AsrError(
        code: 4, name: 'server', restartRecommended: false,
        guidance: 'recogniser server error — retry later'),
    5: AsrError(
        code: 5, name: 'client', restartRecommended: true,
        guidance: 'client-side session fault — recreate the recogniser'),
    6: AsrError(
        code: 6, name: 'speechTimeout', restartRecommended: false,
        guidance: 'no speech detected — prompt, do not restart'),
    7: AsrError(
        code: 7, name: 'noMatch', restartRecommended: false,
        guidance: 'nothing recognised — a normal empty capture'),
    8: AsrError(
        code: 8, name: 'recognizerBusy', restartRecommended: true,
        guidance: 'restart after the settle window'),
    9: AsrError(
        code: 9, name: 'insufficientPermissions', restartRecommended: false,
        guidance: 'record-audio permission missing — fix settings'),
    10: AsrError(
        code: 10, name: 'tooManyRequests', restartRecommended: false,
        guidance: 'throttled — retry later'),
    11: AsrError(
        code: 11, name: 'serverDisconnected', restartRecommended: true,
        guidance: 'service dropped the connection — recreate'),
    12: AsrError(
        code: 12, name: 'languageNotSupported', restartRecommended: false,
        guidance: 'pick a supported locale'),
    13: AsrError(
        code: 13, name: 'languageSwitching', restartRecommended: true,
        guidance: 'service is switching languages — restart after settle'),
    14: AsrError(
        code: 14, name: 'cannotListenToDownloadEvents',
        restartRecommended: false,
        guidance: 'download-events listener error'),
  };

  /// Unknown codes are treated as unrestartable — a restart loop on an
  /// unclassified error is worse than one missed session.
  factory AsrError.fromCode(int code) =>
      _byCode[code] ??
      AsrError(
        code: code, name: 'unknown', restartRecommended: false,
        guidance: 'unclassified error — log the capture row',
      );

  @override
  String toString() => '$name ($code)';
}

/// True when [code] only means "nothing usable was said" — `no-match` (7)
/// or `speechTimeout` (6): a normal empty capture, not an audio fault.
///
/// Capture #22 (19:01:55 `client (5)` then 19:02:00 `no-match (7)`): the
/// wake ladder counted the empty window as a SECOND recogniser error and
/// spoke "I heard you, but the audio dropped. Please say it again." to a
/// customer who simply had not spoken yet. A silent window is a hearing
/// MISS — it raises sensitivity, never restarts the audio session, and
/// never says the audio dropped.
bool isSilentAsrError(int? code) {
  if (code == null) return false;
  final name = AsrError.fromCode(code).name;
  return name == 'noMatch' || name == 'speechTimeout';
}

/// The guard itself. One instance per recogniser; `destroy()` ends its
/// life, and a later `start()` may begin a new one after the settle
/// window.
class AsrSessionGuard {
  AsrSessionGuard({
    this.settleDelay = const Duration(milliseconds: 400),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// How long after an error or a destroy the recogniser needs before a
  /// new session may start. 400 ms is deliberately conservative: the
  /// capture's 230 ms restart raced the service's own teardown. Tune
  /// from a capture if your service is faster.
  final Duration settleDelay;

  final DateTime Function() _now;

  AsrState _state = AsrState.detached;
  DateTime? _blockedUntil;
  AsrError? _lastError;

  int starts = 0;
  int ignoredCalls = 0;
  int errors = 0;

  AsrState get state => _state;
  AsrError? get lastError => _lastError;
  bool get hadError => _lastError != null;

  /// True when a new session may start now — the settle window has
  /// passed (or never armed).
  bool get canRestart =>
      _blockedUntil == null || !_now().isBefore(_blockedUntil!);

  /// How much of the settle window is left, for the retry timer.
  Duration get settleRemaining => canRestart
      ? Duration.zero
      : _blockedUntil!.difference(_now());

  /// Begins a recogniser session. Refused while one is live, and
  /// deferred inside the settle window after an error or a destroy —
  /// the immediate restart is exactly what capture #13's `client (5)`
  /// restart loop recorded.
  AsrDecision start() {
    switch (_state) {
      case AsrState.starting:
        return _ignore('start refused: a session is already starting');
      case AsrState.listening:
        return _ignore('start refused: already listening');
      case AsrState.detached:
      case AsrState.ended:
        if (!canRestart) {
          final ms = settleRemaining.inMilliseconds;
          return _ignore(
              'start deferred: settling for ${ms}ms after '
              '${_lastError == null ? "destroy" : _lastError!.name} — '
              'an immediate restart races the service teardown');
        }
        _state = AsrState.starting;
        starts++;
        return AsrDecision(
            call: AsrCall.start, reason: 'session start #$starts');
    }
  }

  /// Ends the session with the platform stop. The capture's stray stop:
  /// after an error or a natural end the service has no session to
  /// stop, and answering a stray stop with an error is how `error
  /// client` appeared without a fault of the recogniser's.
  AsrDecision stop() {
    switch (_state) {
      case AsrState.starting:
      case AsrState.listening:
        _state = AsrState.ended;
        _blockedUntil = _now().add(settleDelay);
        return const AsrDecision(
            call: AsrCall.stop, reason: 'user ended the session');
      case AsrState.ended:
        return _ignore(
            'stop ignored: session already ended '
            '(${_lastError?.name ?? "final result"}) — '
            'stopListening now would error with no session to stop');
      case AsrState.detached:
        return _ignore(
            'stop ignored: no recogniser attached — '
            'a call on a destroyed recogniser is "not connected"');
    }
  }

  /// Cancels without a final result (barge-in, screen change).
  AsrDecision cancel() {
    switch (_state) {
      case AsrState.starting:
      case AsrState.listening:
        _state = AsrState.ended;
        _blockedUntil = _now().add(settleDelay);
        return const AsrDecision(
            call: AsrCall.cancel, reason: 'cancelled without a result');
      case AsrState.ended:
        return _ignore('cancel ignored: session already ended');
      case AsrState.detached:
        return _ignore(
            'cancel ignored: no recogniser attached — '
            'the recogniser was destroyed');
    }
  }

  /// Destroys the recogniser object. After this the guard is detached
  /// and every call except a settled `start()` is refused — calling a
  /// destroyed recogniser is what the platform logs as `not connected
  /// to the recognition service`.
  AsrDecision destroy() {
    switch (_state) {
      case AsrState.starting:
      case AsrState.listening:
      case AsrState.ended:
        _state = AsrState.detached;
        _blockedUntil = _now().add(settleDelay);
        return const AsrDecision(
            call: AsrCall.destroy, reason: 'recogniser destroyed');
      case AsrState.detached:
        return _ignore('destroy ignored: already destroyed');
    }
  }

  // --- recogniser events ------------------------------------------------

  /// `onReadyForSpeech`: the service accepted the session.
  void onListening() {
    if (_state == AsrState.starting) _state = AsrState.listening;
  }

  /// `onResults` / `onPartialResults`: evidence the session is alive.
  /// A late result after an end is dropped — it belongs to a session
  /// that no longer exists.
  void onResult() {
    if (_state == AsrState.starting) _state = AsrState.listening;
  }

  /// `onError(code)`: the session is over, whatever the code says. The
  /// settle window arms here; [AsrError.restartRecommended] tells the
  /// wake policy whether this error wants a recreate or a prompt.
  AsrError onError(int code) {
    final error = AsrError.fromCode(code);
    _lastError = error;
    errors++;
    if (_state == AsrState.starting || _state == AsrState.listening) {
      _state = AsrState.ended;
    }
    _blockedUntil = _now().add(settleDelay);
    return error;
  }

  /// The guard's own capture row — one per decision worth logging.
  Map<String, Object?> toJson() => {
        'event': 'asr_guard',
        'state': _state.name,
        'starts': starts,
        'errors': errors,
        'ignored_calls': ignoredCalls,
        'last_error': _lastError == null
            ? null
            : {
                'code': _lastError!.code,
                'name': _lastError!.name,
                'restart_recommended': _lastError!.restartRecommended,
                'guidance': _lastError!.guidance,
              },
        'settle_ms_remaining': settleRemaining.inMilliseconds,
      };

  AsrDecision _ignore(String reason) {
    ignoredCalls++;
    return AsrDecision(call: AsrCall.none, reason: reason);
  }
}
