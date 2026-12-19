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
