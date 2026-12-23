/// Where the in-app voice recorder is allowed to exist — the gate the
/// customer asked for (capture #18 follow-up): "don't forget applying
/// the above feature when I use voice recorder inside the mobile app,
/// not only in Robi (hands-free mode), and I want also remove the
/// voice recorder from login page and onboarding pages."
///
/// Two rules, one file:
///
/// 1. **The recorder is a main-app feature.** Login, signup, onboarding,
///    welcome/splash, forgot-password: no mic button, no recogniser
///    initialisation, no microphone permission prompt. A customer
///    who has not signed in has no devices, so a voice command there
///    can only fail — and the permission dialog before login reads as
///    surveillance, not convenience.
/// 2. **The recorder shares the conversation engine.** The same
///    `RobiAssistant` instance, the same clarification round, the same
///    answer resolution as hands-free mode — a conversation started by
///    wake word can be finished with the recorder, and vice versa.
///
/// The policy is a pure function of the route so the UI cannot get it
/// wrong in one place and right in another: every recorder button,
/// every `startListening` call site, and every permission request in
/// the app gates on [VoiceEntryPolicy.recorderAllowed] first.
library;

/// Which named routes are barred. Matched by prefix, so nested auth
/// routes (`/login/email`, `/onboarding/step2`) are covered too.
const List<String> _blockedRoutePrefixes = [
  '/login',
  '/signin',
  '/signup',
  '/register',
  '/auth',
  '/onboarding',
  '/welcome',
  '/splash',
  '/forgot',
  '/reset',
  '/verify',
  '/otp',
];

/// The result of asking whether the recorder may appear on a route.
enum VoiceEntryDecision {
  /// Show the mic, wire the recogniser.
  allowed,

  /// No mic, no recogniser, no permission prompt.
  blocked,
}

class VoiceEntryPolicy {
  const VoiceEntryPolicy._();

  /// May the in-app voice recorder be shown and started on [route]?
  static VoiceEntryDecision recorderAllowed(String route) =>
      isAuthOrOnboardingRoute(route)
          ? VoiceEntryDecision.blocked
          : VoiceEntryDecision.allowed;

  /// True when [route] is a pre-auth route (login, signup,
  /// onboarding, splash, verification...). Prefix match on the
  /// canonical route string, case-insensitive — `/login/email`,
  /// `/onboarding/step2` and `/forgot-password` are all covered.
  static bool isAuthOrOnboardingRoute(String route) {
    final r = route.trim().toLowerCase();
    if (r.isEmpty) return true; // no route known: not signed in yet
    for (final prefix in _blockedRoutePrefixes) {
      if (r.startsWith(prefix)) return true;
    }
    return false;
  }

  /// The log row for a blocked attempt — one JSONL line, so a capture
  /// can prove the recorder never ran on a pre-auth screen.
  static Map<String, Object?> blockedBecause(String route) => {
        'event': 'voice_entry',
        'allowed': false,
        'route': route,
        'reason': 'pre-auth route — no recorder on login or onboarding',
      };
}
