/// The capture arbiter — capture #16's self-inflicted capture kills,
/// fixed as an ownership rule.
///
/// Capture #16 lost every one of its headless answer rounds and a
/// first in-app mic tap to ONE shape, three times over:
///
/// ```
/// 12:21:23.191 headless: listening for the answer   <- owner A starts
/// 12:21:23.193 headless: listening
/// 12:21:23.224 asr_guard: start refused: already listening  <- owner B
/// 12:21:23.226 headless: capture ended (handled=false)  <- A's capture DIES
/// ```
///
/// (The same shape killed the 12:13:25 tap — `start refused` then
/// `error client` — and every `wake: miss` in the ladder: the prompt
/// timer's second start at 12:21:02.607 ended the live capture two
/// milliseconds later, and the ladder blamed the MICROPHONE for a
/// start the app itself refused.)
///
/// Two components both believe they own the recogniser; the loser's
/// error path tears down the winner's capture. The arbiter makes
/// ownership explicit and the teardown impossible:
///
/// * `request(owner)` returns `granted` (call platform start),
///   `attached` (someone in your scope already holds it — do nothing,
///   listen to the SAME capture), or `suppressed` (a junior partner
///   asked while an answer round is open — do nothing, the capture
///   stays);
/// * `end(owner)` is honoured ONLY from the current owner. A junior
///   partner's end request is `refused` and the capture survives;
/// * [promptSpeaksOnly] documents the wake-ladder prompt rule: the
///   "I'm listening." line is spoken into the OPEN capture and never
///   starts one.
library;

/// Who wants the recogniser.
enum CaptureOwner {
  /// A wake episode (tap, KWS match, headless round).
  wake,

  /// A clarification answer round, opened after the question's TTS.
  answer,

  /// The Siri follow-up window's re-listen.
  followUp,

  /// A foreground voice screen / push-to-talk session.
  screen,

  /// The one-second "still listening?" prompt timer. It SPEAKS; it
  /// never owns a capture (see [CaptureArbiter.promptSpeaksOnly]).
  prompt,
}

/// What the app should do with the request.
enum CaptureGrant {
  /// No capture is open — call the platform start now.
  granted,

  /// A capture is already open in your scope — attach to it, make no
  /// platform call, and treat its result as yours.
  attached,

  /// A junior partner's request while an answer round owns the
  /// capture — stay silent, make no platform call, do NOT end
  /// anything. The capture stays open for the answer.
  suppressed,
}

/// One arbiter decision, with the reason for the JSONL row.
class CaptureDecision {
  const CaptureDecision({
    required this.grant,
    required this.reason,
    required this.owner,
  });

  final CaptureGrant grant;
  final String reason;
  final CaptureOwner owner;

  bool get startPlatform => grant == CaptureGrant.granted;

  Map<String, Object?> toJson() => {
        'event': 'capture_arbiter',
        'owner': owner.name,
        'grant': grant.name,
        'reason': reason,
      };

  @override
  String toString() => 'CaptureDecision(${owner.name} -> ${grant.name}: '
      '$reason)';
}

/// Pure state; injectable clock not needed (no timers here — the app
/// owns the timers, the arbiter owns the rule).
class CaptureArbiter {
  CaptureOwner? _owner;

  int grants = 0;
  int attachments = 0;
  int suppressions = 0;
  int refusedEnds = 0;

  /// The current owner, or null when no capture is open.
  CaptureOwner? get owner => _owner;

  bool get isOpen => _owner != null;

  /// True while an [CaptureOwner.answer] round owns the capture. While
  /// this is true, [CaptureOwner.followUp] requests are suppressed —
  /// that is exactly the 12:21:23 race.
  bool get answerRoundOpen => _owner == CaptureOwner.answer;

  /// Asks to own the recogniser.
  CaptureDecision request(CaptureOwner who) {
    if (who == CaptureOwner.prompt) {
      // The prompt never starts a capture — it is spoken into the open
      // one. Returning `attached` when one is open, `suppressed` when
      // none is (the app should not open one for a prompt either, but
      // the safe answer is "do nothing").
      return _owner == null
          ? _sup(who, 'prompt speaks only — never opens a capture')
          : _att(who, 'prompt speaks into the open capture');
    }
    if (_owner == null) {
      _owner = who;
      grants++;
      return CaptureDecision(
          grant: CaptureGrant.granted,
          owner: who,
          reason: '$who granted — capture opened');
    }
    if (_owner == who) {
      return _att(who, 'already owned by $who — attach, no platform call');
    }
    if (_owner == CaptureOwner.answer) {
      // The answer round outranks everyone: the customer is mid-answer.
      return _sup(who,
          'suppressed: the answer round owns the capture — $who must '
          'not start or end anything');
    }
    // A wake re-request while a screen/followUp capture is live within
    // the same episode: attach rather than churn (the 12:13:25 tap
    // shape — the second start must not disturb the live capture).
    if (who == CaptureOwner.wake || who == CaptureOwner.screen) {
      return _att(who, 'attached to $_owner\'s capture — one owner, one '
          'capture; a refused start never ends it');
    }
    return _att(who, 'attached to $_owner\'s capture');
  }

  /// Ends the capture. Only the current owner may; anyone else's end
  /// request is refused and the capture SURVIVES — the capture #16
  /// killer was the loser's teardown path.
  CaptureDecision end(CaptureOwner who) {
    if (_owner == null) {
      return CaptureDecision(
          grant: CaptureGrant.suppressed,
          owner: who,
          reason: 'end ignored: no capture is open');
    }
    if (_owner != who) {
      refusedEnds++;
      return CaptureDecision(
          grant: CaptureGrant.suppressed,
          owner: who,
          reason: 'end REFUSED: $_owner owns the capture — a junior '
              'partner must not tear down the winner (capture #16)');
    }
    final wasOwner = _owner;
    _owner = null;
    return CaptureDecision(
        grant: CaptureGrant.granted,
        owner: who,
        reason: '$wasOwner ended its capture');
  }

  /// The wake-ladder prompt contract, as a decision the app logs:
  /// speak the line, never start a capture, never end one.
  CaptureDecision promptSpeaksOnly() {
    suppressions++;
    return CaptureDecision(
        grant: CaptureGrant.suppressed,
        owner: CaptureOwner.prompt,
        reason: 'the prompt is spoken into the open capture — it never '
            'starts or ends one (capture #16 miss cascade)');
  }

  /// The arbiter's capture row.
  Map<String, Object?> toJson() => {
        'event': 'capture_arbiter',
        'owner': _owner?.name,
        'grants': grants,
        'attachments': attachments,
        'suppressions': suppressions,
        'refused_ends': refusedEnds,
      };

  CaptureDecision _att(CaptureOwner who, String reason) {
    attachments++;
    return CaptureDecision(
        grant: CaptureGrant.attached, owner: who, reason: reason);
  }

  CaptureDecision _sup(CaptureOwner who, String reason) {
    suppressions++;
    return CaptureDecision(
        grant: CaptureGrant.suppressed, owner: who, reason: reason);
  }
}
