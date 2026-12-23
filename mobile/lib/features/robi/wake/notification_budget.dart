/// The foreground-notification budget — capture #16's notification
/// storm, coalesced.
///
/// The wake-word foreground service re-posted its `robi_wake_v2`
/// notification on every audio event: 2–5 posts per mic state change,
/// ~1,870 `robi_wake_v2` lines in a ten-minute capture (the system's
/// notification log spent more rows on Robi's notification than on
/// anything else the phone did). Harmless but noisy — and during the
/// post-crash service restart it posted 14 times in 6 seconds.
///
/// The budget coalesces: the FIRST post of a burst goes through at
/// once (Android requires prompt `startForeground`), and posts within
/// [window] of it collapse into one pending update that fires when the
/// window closes. Pure state, injectable clock.
library;

/// One notification decision.
class NotificationPost {
  const NotificationPost({required this.postNow, required this.reason});

  /// True when the platform post should be made immediately.
  final bool postNow;

  final String reason;

  Map<String, Object?> toJson() => {
        'event': 'notification_budget',
        'post_now': postNow,
        'reason': reason,
      };

  @override
  String toString() => 'NotificationPost(${postNow ? 'post' : 'hold'}: '
      '$reason)';
}

/// Coalesces `startForeground` / `notify` calls.
class NotificationBudget {
  NotificationBudget({
    this.window = const Duration(milliseconds: 400),
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  /// How long a burst of posts collapses into one trailing update.
  final Duration window;

  final DateTime Function() _now;

  DateTime? _lastPost;
  int _suppressed = 0;
  int _posted = 0;

  int get posted => _posted;
  int get suppressed => _suppressed;

  /// The app calls this for every `startForeground`/`notify` it is
  /// about to make.
  NotificationPost post() {
    final t = _now();
    if (_lastPost == null || t.difference(_lastPost!) >= window) {
      _lastPost = t;
      _posted++;
      return const NotificationPost(
          postNow: true, reason: 'first of a burst — posted');
    }
    _suppressed++;
    return NotificationPost(
        postNow: false,
        reason: 'held: ${_suppressed} posts coalesced inside the '
            '${window.inMilliseconds}ms window');
  }

  /// True when the pending coalesced update should fire now (the app
  /// calls this from its timer; the final state change of a burst is
  /// the one the notification should show).
  bool flushDue() {
    if (_lastPost == null) return false;
    return _now().difference(_lastPost!) >= window && _suppressed > 0;
  }

  /// The burst's last held state was posted — reset the counters.
  void flushed() {
    _suppressed = 0;
  }

  /// The service is stopping or restarting: the next post must go out
  /// at once (a restart's `startForeground` must never be held).
  void reset() {
    _lastPost = null;
    _suppressed = 0;
  }
}
