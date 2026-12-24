/// The Siri-style sound contract — what the assistant SOUNDS like.
///
/// Half of "it works like Siri" is audio: the assistant plays a chime
/// when it wakes, a tone when it starts listening, a two-tone when it
/// stops listening, and a low double-tone when the conversation ends.
/// Without those cues a voice assistant feels dead even when it answers
/// correctly.
///
/// This file is the contract only — pure Dart, no assets. The app maps
/// each [SiriCue] to a sound file (or a platform sound) and plays it
/// when the [SiriSession] emits it. The recommended asset names are in
/// PORT-SPEC §7; every cue also serialises to the JSONL log so a
/// capture can prove the customer heard the right feedback.
library;

/// The sounds of one assistant session. Ordered roughly by session
/// lifecycle.
enum SiriCue {
  /// The assistant heard its name. The classic rising chime.
  wakeChime,

  /// Listening (re)starts: after the wake chime's listen phase, after a
  /// "Yes?" prompt, and at the start of every follow-up window. A short,
  /// soft tone — quieter than the wake chime.
  listenStart,

  /// v11 (capture #20): a clarification question just finished and the
  /// ANSWER round is live — the mic is open, speak now. A soft rising
  /// tone, distinct from [listenStart] so captures can tell the two
  /// re-listens apart.
  ///
  /// Capture #20 (cap20_voice.txt, 13:07:49.692): after "Light 2 — on,
  /// off, or status?" the app opened NO microphone for 7.6 seconds —
  /// the customer's spoken answer died in a dead mic, and the flow only
  /// survived because they woke the assistant again. Ten clarify prompts
  /// in the capture, nine dead mics (the one exception, 13:08:41, was a
  /// recogniser that started with no cue row at all). The v10 contract
  /// muted the [listenStart] cue while a round was open, which removed
  /// the ONE signal the app uses to re-open the mic. This cue replaces
  /// the mute: on [awaitAnswer] the app must
  /// `arbiter.request(CaptureOwner.answer)` and `startListening()`
  /// IMMEDIATELY — the capture-#16 double-start race is the arbiter's
  /// job (a second request is suppressed), not the mute's.
  awaitAnswer,

  /// The assistant stopped listening and is thinking. The classic
  /// falling two-tone.
  listenEnd,

  /// The conversation ended: window expired, "bye", "stop", or the
  /// second silence in a row. A low, soft double-tone. Never alarming.
  sessionEnd,

  /// Barge-in: the customer started talking while Robi was speaking.
  /// The app must cut TTS playback at once. This cue is the cut order.
  speechCancelled,

  /// The utterance was not understood. A short low "boop". Played
  /// before the spoken apology line.
  error,
}

/// One cue with its phase, JSONL-loggable.
class SiriCueEvent {
  const SiriCueEvent({required this.cue, required this.phase});

  final SiriCue cue;

  /// The phase the session was moving into when the cue fired.
  final String phase;

  Map<String, Object?> toJson() => {
        'event': 'siri_cue',
        'cue': cue.name,
        'phase': phase,
      };

  @override
  String toString() => '${cue.name}@$phase';
}

/// The visual contract — what the assistant LOOKS like.
///
/// The app binds its animation to the session phase: the glow orb while
/// listening, the speaking waveform while answering. Pure Dart cannot
/// draw it, but it can name the states precisely so the Flutter side
/// never guesses.
enum SiriPhase {
  /// No session. No orb, no glow, mic runs only for the wake spotter.
  idle,

  /// The wake chime just played; the recogniser is starting. The orb
  /// fades in.
  waking,

  /// Actively listening for a command. The orb glows, the waveform
  /// dances.
  listening,

  /// The answer is being spoken. The mic stays OPEN (barge-in), the
  /// waveform flattens into a speaking animation.
  speaking,

  /// The answer finished; Robi keeps listening for a follow-up without
  /// the wake word, until the window expires. Orb stays, slightly dimmed.
  followUp,
}
