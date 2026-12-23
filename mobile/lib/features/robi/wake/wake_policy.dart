/// Wake-word reliability policy for Robi.
///
/// The customer's report: "Robi can't wake at once — he wakes after 3 or 4
/// attempts sometimes." Four capture sessions show three different faults
/// behind that one sentence, and the policy below addresses each without
/// guessing which one the phone has:
///
/// 1. **A detector set too strict for this speaker.** A keyword spotter's
///    sensitivity is a probability threshold, not an on/off switch. At the
///    shipped setting a second speaker's "Robi" scores just under it. The
///    policy raises sensitivity after every miss and resets it after a
///    success, so the detector adapts instead of demanding the same failed
///    attempt three times.
/// 2. **A dead audio session at wake time.** Capture #5 row 1: the wake word
///    opened the voice screen and the recogniser never reported back —
///    `native speech: error client (5)`, 12 s of silence. The user hears
///    that as "it did not wake". Two consecutive misses therefore restart
///    the audio session before the next attempt (mic re-acquired, recogniser
///    re-created), which is what fixes a cold start.
/// 3. **A silent failure.** Nothing told the user the assistant was alive
///    but had missed the word. After three consecutive misses the policy
///    speaks a short line in the assistant's (male) voice, so a miss becomes
///    an audible state instead of a guessing game.
///
/// The policy is pure state: no platform channels, no timers. The app calls
/// [WakePolicy.onAttempt] when a wake attempt resolves and applies the
/// returned [WakeDecision]. That keeps it testable here and portable.
library;

/// How one wake attempt ended.
enum WakeOutcome {
  /// The detector fired and the word was accepted.
  detected,

  /// The listening window closed without a detection.
  miss,

  /// The word was detected but the recogniser errored (`error client (5)`,
  /// `error no-match (7)`, timeout). This is a session fault, not a hearing
  /// fault — it must restart the audio path immediately.
  asrError,

  /// The detector fired on something that was not the wake word.
  falseWake,

  /// Capture #16: the app itself ended the capture — the wake word WAS
  /// heard (kws matched 13/13 in the background session), but a second
  /// `startListening` from another component killed the capture ~30 ms
  /// or ~1 s in, and the ladder logged a `miss` and raised sensitivity
  /// at a microphone that had done its job. A killed capture is an
  /// ownership fault, not a hearing fault: the sensitivity must NOT
  /// move and the stats must not count it as a miss.
  killed,
}

/// One logged attempt. [episodeAttempt] is 1 for the first try of a
/// user-visible wake episode, 2 for the immediate retry, and so on; the
/// trial metric in [WakeStats.firstAttemptWakeRate] depends on it.
class WakeAttempt {
  const WakeAttempt({
    required this.at,
    required this.outcome,
    required this.sensitivity,
    this.episodeAttempt = 1,
  });

  final DateTime at;
  final WakeOutcome outcome;
  final double sensitivity;
  final int episodeAttempt;

  @override
  String toString() =>
      'WakeAttempt(${outcome.name}, sensitivity=$sensitivity, '
      'episodeAttempt=$episodeAttempt)';
}

/// What the controller must do before the next listening window.
class WakeDecision {
  const WakeDecision({
    required this.sensitivity,
    required this.restartAudioSession,
    required this.spokenPrompt,
    required this.reason,
  });

  /// Sensitivity to hand the detector before the next start.
  final double sensitivity;

  /// Re-acquire the microphone / re-create the recogniser before listening.
  final bool restartAudioSession;

  /// A line to speak in the assistant voice, or null for silence.
  final String? spokenPrompt;

  /// Why, for the JSONL wake event.
  final String reason;

  @override
  String toString() =>
      'WakeDecision(sensitivity=$sensitivity, restart=$restartAudioSession, '
      'prompt=${spokenPrompt ?? '-'}, reason=$reason)';
}

/// Aggregate reliability over a session, for the capture report.
class WakeStats {
  const WakeStats({
    required this.attempts,
    required this.detected,
    required this.misses,
    required this.asrErrors,
    required this.falseWakes,
    this.killed = 0,
    required this.episodes,
    required this.firstAttemptWakes,
  });

  factory WakeStats.of(List<WakeAttempt> attempts) {
    var detected = 0;
    var misses = 0;
    var asrErrors = 0;
    var falseWakes = 0;
    var killed = 0;
    var episodes = 0;
    var firstAttemptWakes = 0;
    for (final a in attempts) {
      switch (a.outcome) {
        case WakeOutcome.detected:
          detected++;
          break;
        case WakeOutcome.miss:
          misses++;
          break;
        case WakeOutcome.asrError:
          asrErrors++;
          break;
        case WakeOutcome.falseWake:
          falseWakes++;
          break;
        case WakeOutcome.killed:
          killed++;
          break;
      }
      if (a.episodeAttempt == 1) {
        episodes++;
        if (a.outcome == WakeOutcome.detected) firstAttemptWakes++;
      }
    }
    return WakeStats(
      attempts: attempts.length,
      detected: detected,
      misses: misses,
      asrErrors: asrErrors,
      falseWakes: falseWakes,
      killed: killed,
      episodes: episodes,
      firstAttemptWakes: firstAttemptWakes,
    );
  }

  final int attempts;
  final int detected;
  final int misses;
  final int asrErrors;
  final int falseWakes;

  /// Capture #16: captures the APP ended (ownership races). Reported
  /// separately from [misses] so a capture full of `killed` rows points
  /// at the wiring, not the microphone.
  final int killed;
  final int episodes;
  final int firstAttemptWakes;

  /// The number the customer feels: of all wake episodes, how many woke on
  /// the first try. Target for the next capture: >= 0.90.
  double get firstAttemptWakeRate =>
      episodes == 0 ? 0 : firstAttemptWakes / episodes;

  /// Attempts per successful wake. 1.0 is perfect; 1.3 is the "3 or 4
  /// attempts sometimes" the customer described.
  double get attemptsPerWake =>
      detected == 0 ? double.infinity : attempts / detected;

  @override
  String toString() =>
      'WakeStats(attempts=$attempts, detected=$detected, '
      'firstAttemptWakeRate=${firstAttemptWakeRate.toStringAsFixed(2)}, '
      'attemptsPerWake=${attemptsPerWake.toStringAsFixed(2)})';
}

class WakePolicy {
  WakePolicy({
    this.baseSensitivity = 0.55,
    this.maxSensitivity = 0.85,
    this.step = 0.10,
    this.successCooldown = const Duration(minutes: 2),
    this.missRestartAfter = 2,
    this.missPromptAfter = 3,
    this.asrErrorPromptAfter = 2,
    this.historyLimit = 500,
    WakeStatsLog? statsLog,
    DateTime Function()? now,
  })  : assert(baseSensitivity > 0 && baseSensitivity <= 1),
        assert(maxSensitivity >= baseSensitivity && maxSensitivity <= 1),
        assert(step > 0),
        _statsLog = statsLog,
        _now = now ?? DateTime.now,
        sensitivity = baseSensitivity;

  /// Session-scoped log that outlives the voice screen. Capture #7 lost the
  /// aggregate because `VoiceScreen.dispose()` cleared the policy history —
  /// the final `wake_stats` row covered only the last 12 attempts.
  final WakeStatsLog? _statsLog;

  /// Starting sensitivity. 0.55 is a normal "cautious" default; the ladder
  /// does the work from here.
  final double baseSensitivity;

  /// Ceiling. Above ~0.85 false wakes (TV, conversation) start to cost more
  /// than the misses they fix.
  final double maxSensitivity;

  /// How much one miss raises the threshold.
  final double step;

  /// A success after this much quiet resets the sensitivity to base, so the
  /// detector does not stay wide open all day.
  final Duration successCooldown;

  /// Consecutive misses before the audio session is restarted.
  final int missRestartAfter;

  /// Consecutive misses before the assistant says it is still there.
  final int missPromptAfter;

  /// Consecutive recogniser errors before the assistant says the audio
  /// dropped (a different line: the word WAS heard).
  final int asrErrorPromptAfter;

  /// Bounded in-memory history for the capture report and the sanity tool.
  final int historyLimit;

  final DateTime Function() _now;

  double sensitivity;
  int consecutiveMisses = 0;
  int consecutiveAsrErrors = 0;
  int _episodeAttempt = 1;
  DateTime? _lastDetected;
  final List<WakeAttempt> _history = [];

  /// Spoken when the word was missed repeatedly — in the assistant voice.
  static const String missPrompt = "I'm here. Say Robi again.";

  /// Spoken when the word was heard but the recogniser died.
  static const String asrErrorPrompt =
      'I heard you, but the audio dropped. Please say it again.';

  List<WakeAttempt> get history => List.unmodifiable(_history);

  /// Feeds one attempt outcome and returns what to do next.
  WakeDecision onAttempt(WakeOutcome outcome, {DateTime? at}) {
    final now = at ?? _now();
    switch (outcome) {
      case WakeOutcome.detected:
        _record(WakeAttempt(
          at: now,
          outcome: outcome,
          sensitivity: sensitivity,
          episodeAttempt: _episodeAttempt,
        ));
        _episodeAttempt = 1;
        consecutiveMisses = 0;
        consecutiveAsrErrors = 0;
        final cooled = _lastDetected == null ||
            now.difference(_lastDetected!) > successCooldown;
        if (cooled) sensitivity = baseSensitivity;
        _lastDetected = now;
        return WakeDecision(
          sensitivity: sensitivity,
          restartAudioSession: false,
          spokenPrompt: null,
          reason: cooled ? 'cooldown elapsed, sensitivity reset' : 'warm',
        );

      case WakeOutcome.miss:
        consecutiveMisses++;
        consecutiveAsrErrors = 0;
        _episodeAttempt++;
        final raised = sensitivity < maxSensitivity;
        sensitivity = _clamp(sensitivity + step);
        _record(WakeAttempt(
          at: now,
          outcome: outcome,
          sensitivity: sensitivity,
          episodeAttempt: _episodeAttempt - 1,
        ));
        return WakeDecision(
          sensitivity: sensitivity,
          restartAudioSession: consecutiveMisses >= missRestartAfter,
          spokenPrompt: consecutiveMisses >= missPromptAfter ? missPrompt : null,
          reason: raised
              ? 'miss #$consecutiveMisses, sensitivity raised'
              : 'miss #$consecutiveMisses, at ceiling',
        );

      case WakeOutcome.asrError:
        consecutiveAsrErrors++;
        _episodeAttempt++;
        _record(WakeAttempt(
          at: now,
          outcome: outcome,
          sensitivity: sensitivity,
          episodeAttempt: _episodeAttempt - 1,
        ));
        return WakeDecision(
          sensitivity: sensitivity,
          restartAudioSession: true,
          spokenPrompt:
              consecutiveAsrErrors >= asrErrorPromptAfter ? asrErrorPrompt : null,
          reason: 'recogniser error #$consecutiveAsrErrors, session restarted',
        );

      case WakeOutcome.falseWake:
        _record(WakeAttempt(
          at: now,
          outcome: outcome,
          sensitivity: sensitivity,
          episodeAttempt: _episodeAttempt,
        ));
        consecutiveMisses = 0;
        consecutiveAsrErrors = 0;
        final lowered = sensitivity > baseSensitivity;
        sensitivity = _clamp(sensitivity - step);
        return WakeDecision(
          sensitivity: sensitivity,
          restartAudioSession: false,
          spokenPrompt: null,
          reason: lowered
              ? 'false wake, sensitivity lowered'
              : 'false wake, at floor',
        );
      case WakeOutcome.killed:
        // Capture #16 (12:21:01.607 -> .609): the capture was alive, a
        // second start was refused, and the loser's teardown ended it
        // — the ladder called it a miss and raised sensitivity while
        // the detector had matched every wake word. A killed capture:
        // no sensitivity move, no miss counters, restart the audio
        // session (the state IS broken), and keep the episode open.
        _record(WakeAttempt(
          at: now,
          outcome: outcome,
          sensitivity: sensitivity,
          episodeAttempt: _episodeAttempt,
        ));
        return WakeDecision(
          sensitivity: sensitivity,
          restartAudioSession: true,
          spokenPrompt: null,
          reason: 'capture killed by the app (ownership race) — audio '
              'session restarted, sensitivity unchanged',
        );
    }
  }

  /// The stats for the current session (see [WakeStats]).
  WakeStats get stats => WakeStats.of(_history);

  /// Drops the history but keeps the learned sensitivity — call this when the
  /// user leaves the voice screen, not on every attempt.
  void clearHistory() => _history.clear();

  double _clamp(double value) {
    if (value < baseSensitivity) return baseSensitivity;
    if (value > maxSensitivity) return maxSensitivity;
    return value;
  }

  void _record(WakeAttempt attempt) {
    _history.add(attempt);
    if (_history.length > historyLimit) _history.removeAt(0);
    _statsLog?.add(attempt);
  }
}

/// Session-scoped attempt log that outlives the voice screen.
///
/// Capture #7: `VoiceScreen.dispose()` called `endSession()`, which cleared
/// the policy history, so the final `wake_stats` row described only the last
/// 12 attempts (0.714) while the raw rows said 5/8 (0.625). The app owns one
/// of these for the life of the process and passes it to [WakePolicy]; the
/// screen may come and go, the numbers do not.
class WakeStatsLog {
  WakeStatsLog({this.limit = 5000});

  final int limit;
  final List<WakeAttempt> _attempts = [];

  void add(WakeAttempt attempt) {
    _attempts.add(attempt);
    if (_attempts.length > limit) _attempts.removeAt(0);
  }

  int get length => _attempts.length;

  List<WakeAttempt> get attempts => List.unmodifiable(_attempts);

  WakeStats get stats => WakeStats.of(_attempts);

  /// The aggregate row the capture report reads. Kept as a map so the app can
  /// write it straight into its JSONL.
  Map<String, Object?> toJson() => {
        'attempts': stats.attempts,
        'detected': stats.detected,
        'misses': stats.misses,
        'asr_errors': stats.asrErrors,
        'false_wakes': stats.falseWakes,
        'killed': stats.killed,
        'episodes': stats.episodes,
        'first_attempt_wakes': stats.firstAttemptWakes,
        'first_attempt_wake_rate': double.parse(
            stats.firstAttemptWakeRate.toStringAsFixed(3)),
        'attempts_per_wake': stats.detected == 0
            ? null
            : double.parse(stats.attemptsPerWake.toStringAsFixed(3)),
      };

  void reset() => _attempts.clear();
}

/// The wake-outcome rule, written once so the app cannot get it wrong.
///
/// Capture #7: 3 of 19 `wake` rows were logged as `falseWake`, and all three
/// were **correct status reports** (`tell me my device status` -> `You have
/// 24 devices...`). The app's rule was "the assistant said something that is
/// not the honest fallback line", which turned every real answer into a false
/// wake and pushed the measured false-wake rate to 18/hour. The correct rule
/// is narrower: a false wake is a detector firing followed by the fallback
/// line — the sentence that means "I heard a wake word but I did not
/// understand a command".
class WakeClassifier {
  const WakeClassifier({required this.fallbackLine});

  /// The exact line the assistant speaks when a wake produced no command.
  final String fallbackLine;

  WakeOutcome classify({
    required bool detectorFired,
    String? spokenAnswer,
    bool recognizerError = false,
  }) {
    if (recognizerError) return WakeOutcome.asrError;
    if (!detectorFired) return WakeOutcome.miss;
    if (spokenAnswer == null) return WakeOutcome.detected;
    return _sameLine(spokenAnswer, fallbackLine)
        ? WakeOutcome.falseWake
        : WakeOutcome.detected;
  }

  /// Punctuation, case and spacing do not make a different sentence.
  static bool _sameLine(String a, String b) =>
      _squash(a) == _squash(b);

  static String _squash(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]'), '')
      .trim();
}
