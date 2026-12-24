/// The Siri layer — the interaction state machine that makes Robi
/// behave like a real assistant instead of a parser with ears.
///
/// v5 answers one utterance at a time, perfectly. But a customer who
/// has used Siri feels the gaps immediately: saying `Hey Robi` alone
/// gets "I didn't understand it", a follow-up question right after an
/// answer needs the wake word again, there is no sound when Robi wakes,
/// and no way to say "stop" while it talks. This file is those gaps,
/// closed — as a state machine that COMPOSES the v5 assistant, so
/// nothing that already works changes:
///
///   idle ──wake──▶ listening ──utterance──▶ speaking ──tts done──▶ followUp
///     ▲                │  ▲                                        │
///     └── silence ×2 ──┘  └──── barge-in (speech cancelled) ◀──────┤
///     └────────── window expired / "bye" / "stop" ─────────────────┘
///
/// What each part means:
///
/// * **Wake ladder.** Wake chime, then listening. Silence → one
///   `Yes?` prompt, then a silent, graceful end — an assistant that
///   keeps nagging into the void feels broken.
/// * **One-shot.** `Hey Robi, turn on socket two` — the wake word is
///   stripped and the rest is the command. Accent aliases (`ruby`,
///   `row bee`) work exactly as in the wake matcher.
/// * **Follow-up window.** After every answer Robi keeps listening
///   WITHOUT the wake word, for [followUpWindow] (8 s). `turn it off`,
///   `and the lights?`, `what about socket two?` — all answered in the
///   window. The window re-arms after every answer.
/// * **Enders.** `stop`, `never mind`, `that's all` end silently;
///   `thank you` gets `You're welcome.` and ends; `bye` / `good night`
///   get a goodbye line and end. Saying "good night" does NOT switch
///   anything off — a greeting that mass-toggles 24 devices is a footgun.
/// * **Barge-in.** The mic stays open while Robi speaks. A transcript
///   during speaking first CANCELS the speech (the app cuts TTS on the
///   [SiriCue.speechCancelled] cue), then is handled normally.
/// * **Give-up ladder.** The first not-understood utterance gets the
///   v5 hint; the SECOND in a row ends the session after the apology —
///   an assistant that loops the same failure is worse than one that
///   stops.
/// * **Persona.** Greetings, `who are you`, jokes — varied lines, never
///   the same line twice in a row, time-aware `good morning`.
///
/// The clock is injectable ([now]) and there is not a single timer in
/// this file: the app owns the recogniser and the follow-up timer, and
/// calls [onFollowUpTimeout] when its timer fires. That is what makes
/// the whole machine deterministically testable.
library;

import '../assistant/robi_assistant.dart';
import '../nlu_v4/grammar.dart' show singularizeWord;
import '../nlu_v4/model.dart';
import '../nlu_v4/phonetics.dart' show numberFor;
import '../wake/wake_word.dart';
import 'persona.dart';
import 'sound_cues.dart';

/// Who owns the microphone. The wake spotter and the speech recogniser
/// cannot both hold it: capture #13 logged the KWS running straight
/// through live recogniser sessions, and the MTK audio HAL answered with
/// `createCaptureHandler(), ptr is NULL!!` (37x) and the recognition
/// service with `AudioRecord-JNI: Error -38` (3x). One owner at a time.
enum MicOwner {
  /// The session is over — the wake spotter may listen again.
  wake,

  /// A recogniser session is live — the wake spotter must be paused.
  recognizer,
}

/// What the app should do after one event: which phase to show, which
/// sounds to play, what to speak, and whether a command executes.
class SiriReaction {
  const SiriReaction({
    required this.phase,
    this.cues = const [],
    this.spoken,
    this.command,
    this.execute = false,
    this.heard,
    this.layer = 'siri',
    this.endAfterSpeech = false,
  });

  /// The phase to move to. The app binds its orb / waveform animation
  /// to this.
  final SiriPhase phase;

  /// Sounds to play, in order.
  final List<SiriCue> cues;

  /// The line to speak (null = stay silent).
  final String? spoken;

  /// The command from the v5 assistant, when one was produced.
  final ParsedCommand? command;

  /// True when the app should execute [command] (speak [spoken] first).
  final bool execute;

  /// The utterance as the session understood it (wake word stripped),
  /// for the JSONL row.
  final String? heard;

  /// Which layer produced the answer: `wake`, `persona`, `followup`,
  /// `ender`, or the v5 assistant's own layer.
  final String layer;

  /// True when the session will end once this speech finishes — the app
  /// can use it to schedule UI teardown while the line plays.
  final bool endAfterSpeech;

  /// Whether the recogniser should be live in this phase. True in every
  /// phase except idle — including speaking, because barge-in requires
  /// an open mic.
  bool get listen => phase != SiriPhase.idle;

  /// Who owns the microphone while this reaction is applied. Capture #13
  /// logged the wake spotter's `kws level` rows running straight through
  /// live recogniser sessions — two clients fighting over one mic, which
  /// the MTK audio HAL answered with `createCaptureHandler(), ptr is
  /// NULL!!` (37x) and the recognition service with `AudioRecord-JNI:
  /// Error -38` (3x). The app binds its wake spotter to this field:
  /// pause it on [MicOwner.recognizer], resume it on [MicOwner.wake].
  MicOwner get micOwner =>
      phase == SiriPhase.idle ? MicOwner.wake : MicOwner.recognizer;

  Map<String, Object?> toJson() => {
        'event': 'siri',
        'phase': phase.name,
        'cues': [for (final c in cues) c.name],
        'spoken': spoken,
        'execute': execute,
        'heard': heard,
        'layer': layer,
        'endAfterSpeech': endAfterSpeech,
        'mic': micOwner.name,
      };

  @override
  String toString() =>
      'SiriReaction(${phase.name}, cues=${cues.map((c) => c.name).toList()}, '
      'speak=${spoken ?? '-'}, layer=$layer)';
}

/// One stripped wake prefix: the rest of the utterance plus what was
/// consumed.
class _WakeStrip {
  const _WakeStrip({required this.rest, required this.alias});
  final String rest;
  final String alias;
}

/// The Siri session. One instance for the life of the voice feature.
class SiriSession {
  SiriSession({
    required this.assistant,
    RobiPersona? persona,
    WakeWordMatcher? wakeMatcher,
    this.followUpWindow = const Duration(seconds: 8),
    DateTime Function()? now,
  })  : persona = persona ?? RobiPersona(),
        wakeMatcher = wakeMatcher ?? WakeWordMatcher(),
        _now = now ?? DateTime.now;

  /// The v5 assistant — commands, clarification rounds, pronouns,
  /// idempotency, reports. Unchanged; this session composes it.
  final RobiAssistant assistant;

  /// Varied lines for small talk.
  final RobiPersona persona;

  /// Accent-tolerant wake-word acceptance, used to strip one-shot
  /// utterances (`Hey Robi, turn on socket two`).
  final WakeWordMatcher wakeMatcher;

  /// How long Robi keeps listening after an answer without needing the
  /// wake word again. 8 s: long enough for a breath, short enough that
  /// the orb going dim does not surprise anyone.
  final Duration followUpWindow;

  final DateTime Function() _now;

  SiriPhase _phase = SiriPhase.idle;
  int _silencePrompts = 0;
  int _wakeOnlyRetries = 0;
  int _consecutiveRejects = 0;

  /// Capture #16: how many times the follow-up window has been
  /// extended to keep an open clarification question alive (max 1).
  int _answerExtensions = 0;
  bool _endAfterSpeech = false;
  /// True once a status report has been spoken this session — it stays
  /// true, because `and the lights?` is a sensible follow-up after a
  /// report AND after a command; only a session end resets it.
  bool _reportContext = false;
  DateTime? _windowExpiresAt;

  /// The current behavioural phase. The app binds its animation to
  /// [SiriReaction.phase] instead when it wants the transition view.
  SiriPhase get phase => _phase;

  /// True while the follow-up window is open (phase only — expiry is
  /// the app's timer, which calls [onFollowUpTimeout]).
  bool get followUpActive => _phase == SiriPhase.followUp;

  /// When the current follow-up window dies, for the app's timer.
  DateTime? get windowExpiresAt => _windowExpiresAt;

  // ---------------------------------------------------------------------
  // Events
  // ---------------------------------------------------------------------

  /// The wake spotter fired (no transcript yet). Plays the chime and
  /// starts listening.
  SiriReaction onWake() {
    _consecutiveRejects = 0;
    switch (_phase) {
      case SiriPhase.idle:
        _phase = SiriPhase.listening;
        _silencePrompts = 0;
        _wakeOnlyRetries = 0;
        _answerExtensions = 0;
        return SiriReaction(
          phase: SiriPhase.listening,
          cues: const [SiriCue.wakeChime],
          layer: 'wake',
        );
      case SiriPhase.speaking:
        // Barge-in with the wake word: cut the speech, listen.
        _phase = SiriPhase.listening;
        _silencePrompts = 0;
        _wakeOnlyRetries = 0;
        return SiriReaction(
          phase: SiriPhase.listening,
          cues: const [SiriCue.speechCancelled, SiriCue.wakeChime],
          layer: 'wake',
        );
      case SiriPhase.listening:
      case SiriPhase.followUp:
        // Already awake — Siri does not re-chime either. Keep listening.
        return SiriReaction(phase: _phase, layer: 'wake');
      case SiriPhase.waking:
        return SiriReaction(phase: SiriPhase.listening, layer: 'wake');
    }
  }

  /// A recogniser transcript arrived. Handles wake-word stripping,
  /// barge-in, clarification priority, enders, persona, follow-up
  /// queries, and — last — the v5 assistant itself.
  SiriReaction onUtterance(String transcript) {
    final raw = transcript.trim();
    if (raw.isEmpty) return onSilence();

    // Barge-in: the mic is open while speaking; the first cue is the
    // cut-TTS order.
    final pre = <SiriCue>[];
    if (_phase == SiriPhase.speaking) pre.add(SiriCue.speechCancelled);

    // One-shot: strip a leading wake word (`Hey Robi, turn on ...`).
    final strip = _stripWake(raw);
    var content = raw;
    var woke = false;
    if (strip != null) {
      content = strip.rest;
      if (_phase == SiriPhase.idle) {
        woke = true;
        _phase = SiriPhase.listening;
        _silencePrompts = 0;
        _wakeOnlyRetries = 0;
        pre.add(SiriCue.wakeChime);
      }
    }

    // Wake-only utterance (`hey robi`, `robi`): the ladder.
    if (content.trim().isEmpty) return _wakeOnly(pre, woke);

    return _handleContent(content.trim(), pre);
  }

  /// The recogniser window ended with nothing heard.
  SiriReaction onSilence() {
    switch (_phase) {
      case SiriPhase.listening:
        // One prompt, then a silent end. Silence means nobody is
        // there; a prompt into the void is noise.
        //
        // Capture #16 (12:21:01.607): this prompt carried
        // `listenStart`, the app answered it with a SECOND
        // `startListening` on an already-live capture, the refused
        // start's error path killed the capture — and the wake ladder
        // logged a `miss` for a microphone that heard everything. The
        // prompt is SPOKEN into the open capture; it never starts one
        // (see CaptureArbiter.promptSpeaksOnly).
        if (_silencePrompts == 0) {
          _silencePrompts = 1;
          return SiriReaction(
            phase: SiriPhase.listening,
            cues: const [],
            spoken: persona.line(PersonaIntent.yesPrompt),
            layer: 'siri',
          );
        }
        return _end();
      case SiriPhase.followUp:
        return _end();
      case SiriPhase.idle:
      case SiriPhase.waking:
      case SiriPhase.speaking:
        return SiriReaction(phase: _phase, layer: 'siri');
    }
  }

  /// TTS finished the line it was speaking.
  SiriReaction onSpeechFinished() {
    if (_endAfterSpeech) {
      return _end();
    }
    if (_phase == SiriPhase.speaking) {
      _phase = SiriPhase.followUp;
      _windowExpiresAt = _now().add(followUpWindow);
      // v11 (capture #20, 13:07:49.692 — "Light 2 — on, off, or
      // status?" followed by 7.6 s of dead mic): the v10 contract
      // muted the listenStart cue while an answer was awaited and
      // trusted the app to open the answer round on its own. The
      // deployed app keys its re-listen on the cue, so the round
      // never opened — ten clarify prompts, nine answers lost. The
      // cue now ANNOUNCES the answer round (see [SiriCue.awaitAnswer]):
      // the app opens CaptureOwner.answer at once, and the capture-#16
      // double-start race is settled by the arbiter (a junior request
      // is suppressed), not by muting the signal.
      final awaiting = assistant.awaitingAnswer;
      return SiriReaction(
        phase: SiriPhase.followUp,
        cues: awaiting
            ? const [SiriCue.awaitAnswer]
            : const [SiriCue.listenStart],
        layer: 'siri',
      );
    }
    return SiriReaction(phase: _phase, layer: 'siri');
  }

  /// The app's follow-up timer fired.
  SiriReaction onFollowUpTimeout() {
    if (_phase == SiriPhase.followUp) {
      // Capture #16 (12:16:46 → 12:17:01): `terminal socket` asked
      // "Which socket?"; eight seconds later the window expired and
      // ended the session; the pending question was cleared; the
      // customer's answer — `socket seven`, heard as `flight 7` —
      // landed as a FRESH parse and resolved to Light 7. An open
      // question outranks the window: extend once, and only then
      // give up. (The clarification session itself already gives up
      // after its own missed answers.)
      if (assistant.awaitingAnswer && _answerExtensions < 1) {
        _answerExtensions++;
        _windowExpiresAt = _now().add(followUpWindow);
        return SiriReaction(
            phase: SiriPhase.followUp, layer: 'siri');
      }
      return _end();
    }
    return SiriReaction(phase: _phase, layer: 'siri');
  }

  /// The app is backgrounding / the screen closed. Ends at once.
  SiriReaction onEnd() => _end();

  // ---------------------------------------------------------------------
  // Content handling
  // ---------------------------------------------------------------------

  SiriReaction _handleContent(String content, List<SiriCue> pre) {
    _silencePrompts = 0;
    _wakeOnlyRetries = 0;
    final tokens = _cleanTokens(content);

    // 1. An open clarification owns the turn — except a cancellation,
    //    which a premium assistant honours immediately.
    if (assistant.awaitingAnswer) {
      if (_isCancelEnder(tokens)) {
        assistant.clarifications.clear();
        return _spoken(ParsedCommand(
          action: VoiceAction.unknown,
          devices: const [],
          decision: Decision.respond,
          confidence: 1.0,
          spoken: 'Never mind.',
          layer: 'assistant',
        ), 'ender', content, pre);
      }
      return _fromTurn(assistant.handle(content), content, pre);
    }

    // 2. Enders: stop / thanks / bye / good night.
    final ender = _enderFor(tokens);
    if (ender != null) return ender(pre, content);

    // 3. Persona: greetings, identity, jokes — small talk.
    final intent = _personaIntentFor(tokens);
    if (intent != null) {
      return _speakPersona(intent, content, pre);
    }

    // 4. Follow-up brightness ask (`brighter` / `dimmer`), honest about
    //    hardware: proposes a level or says there is no dimmer, never
    //    invents an execution.
    final brightness = _brightnessAsk(tokens);
    if (brightness != null) {
      return _spoken(brightness, 'followup', content, pre);
    }

    // 5. Follow-up queries after a report (`and the lights?`).
    if (_reportContext && _phase == SiriPhase.followUp) {
      final followUp = _followUpQuery(tokens);
      if (followUp != null) {
        return _spoken(followUp, 'followup', content, pre);
      }
    }

    // 6. The v5 assistant: commands, clarification questions, reports.
    return _fromTurn(assistant.handle(content), content, pre);
  }

  /// Wrap a v5 [AssistantTurn] as a reaction: cue it, decide whether
  /// the session continues, and track the reject ladder.
  SiriReaction _fromTurn(AssistantTurn turn, String heard, List<SiriCue> pre) {
    final cues = List<SiriCue>.from(pre);
    _phase = SiriPhase.speaking;
    if (turn.command.decision == Decision.reject) {
      _consecutiveRejects++;
      cues.add(SiriCue.error);
      if (_consecutiveRejects >= 2) {
        _endAfterSpeech = true;
        return SiriReaction(
          phase: SiriPhase.speaking,
          cues: cues,
          spoken: turn.spoken,
          execute: false,
          heard: heard,
          layer: turn.layer,
          endAfterSpeech: true,
        );
      }
      _reportContext = false;
      return SiriReaction(
        phase: SiriPhase.speaking,
        cues: cues,
        spoken: turn.spoken,
        execute: false,
        heard: heard,
        layer: turn.layer,
      );
    }
    _consecutiveRejects = 0;
    cues.add(SiriCue.listenEnd);
    if (turn.command.action == VoiceAction.queryState ||
        turn.command.action == VoiceAction.refreshHome) {
      _reportContext = true;
    }
    // v11: every NEW question the assistant asks arms a fresh window
    // extension. v10 budgeted one extension per SESSION, so the second
    // clarify in a long conversation hit the 8 s expiry with the round
    // still open — capture #20's re-wake storms made this the common
    // case, not the edge.
    if (turn.command.decision == Decision.clarify) {
      _answerExtensions = 0;
    }
    return SiriReaction(
      phase: SiriPhase.speaking,
      cues: cues,
      spoken: turn.spoken,
      command: turn.command,
      execute: turn.execute,
      heard: heard,
      layer: turn.layer,
    );
  }

  /// A speak-only command built by this layer.
  SiriReaction _spoken(ParsedCommand command, String layer, String heard,
      List<SiriCue> pre) {
    _phase = SiriPhase.speaking;
    return SiriReaction(
      phase: SiriPhase.speaking,
      cues: [...pre, SiriCue.listenEnd],
      spoken: command.spoken,
      command: command,
      execute: false,
      heard: heard,
      layer: layer,
    );
  }

  SiriReaction _speakPersona(
      PersonaIntent intent, String heard, List<SiriCue> pre) {
    final timeAware = intent == PersonaIntent.greeting
        ? _greetingIntentFor(_now())
        : intent;
    return _spoken(
      ParsedCommand(
        action: VoiceAction.help,
        devices: const [],
        decision: Decision.respond,
        confidence: 1.0,
        spoken: persona.line(timeAware),
        layer: 'persona',
      ),
      'persona',
      heard,
      pre,
    );
  }

  SiriReaction _wakeOnly(List<SiriCue> pre, bool woke) {
    if (woke) {
      // `Hey Robi` said from idle IS the wake.
      return SiriReaction(
        phase: SiriPhase.listening,
        cues: pre,
        layer: 'wake',
      );
    }
    // Awake already, and the customer just said the name again: prompt
    // once more, then end.
    if (_wakeOnlyRetries < 1) {
      _wakeOnlyRetries++;
      return SiriReaction(
        phase: _phase,
        cues: pre,
        spoken: persona.line(PersonaIntent.yesPrompt),
        layer: 'wake',
      );
    }
    return _end();
  }

  SiriReaction _end() {
    final wasIdle = _phase == SiriPhase.idle;
    _phase = SiriPhase.idle;
    _windowExpiresAt = null;
    _silencePrompts = 0;
    _wakeOnlyRetries = 0;
    _consecutiveRejects = 0;
    _reportContext = false;
    _endAfterSpeech = false;
    assistant.endSession();
    return SiriReaction(
      phase: SiriPhase.idle,
      cues: wasIdle ? const [] : const [SiriCue.sessionEnd],
      layer: 'siri',
    );
  }

  // ---------------------------------------------------------------------
  // Wake stripping
  // ---------------------------------------------------------------------

  /// Strips a leading wake word (`Hey Robi, ...`) at the WORD level,
  /// reusing the matcher's alias families and confidence rules. A
  /// wake word that is not at the start is left alone — the grammar
  /// already treats `robi` as a filler.
  ///
  /// Both the one-word form (`row`, matched by consonant frame at
  /// 0.80) and the joined form (`row bee`, matched exactly at 1.0) are
  /// scored, and the HIGHER confidence wins — taking the first match
  /// would strand the second word of a joined alias.
  _WakeStrip? _stripWake(String text) {
    final words = text
        .split(RegExp(r'[\s]+'))
        .where((w) => w.isNotEmpty)
        .toList();
    if (words.isEmpty) return null;

    var i = 0;
    while (i < words.length && _isFillerWord(words[i])) {
      i++;
    }
    if (i >= words.length) return null;

    _WakeStrip? best;
    var bestConfidence = 0.0;
    for (final take in [1, 2]) {
      if (i + take > words.length) continue;
      final candidate =
          [for (var k = 0; k < take; k++) _clean(words[i + k])].join(' ');
      final m = wakeMatcher.match(candidate);
      // One-shot stripping is STRICTER than wake confirmation: only
      // exact/known aliases (1.0) and one-edit forms (0.9) may be
      // stripped. The loose consonant-frame tier (0.8) stays available
      // to the wake path, but here it would eat real words — `bye`
      // frames to `b`, one insertion from `robi`'s `rb` — and strand
      // the rest of the sentence.
      if (m != null && m.confidence >= 0.9 && m.confidence > bestConfidence) {
        bestConfidence = m.confidence;
        best = _WakeStrip(
          rest: words.sublist(i + take).join(' '),
          alias: m.alias,
        );
      }
    }
    return best;
  }

  bool _isFillerWord(String word) {
    final c = _clean(word);
    return c.isNotEmpty && WakeWordMatcher.fillers.contains(c);
  }

  // ---------------------------------------------------------------------
  // Enders
  // ---------------------------------------------------------------------

  /// Tokens that END the conversation. Short utterances only, and never
  /// when a device word or an on/off word is present — `stop` must not
  /// eat `stop ... something`.
  bool _isCancelEnder(List<String> tokens) =>
      tokens.isNotEmpty &&
      tokens.length <= 4 &&
      !_hasCommandWords(tokens) &&
      const ['never mind', 'nevermind', 'forget it', 'cancel', 'stop']
          .contains(tokens.join(' '));

  SiriReaction Function(List<SiriCue> pre, String heard)? _enderFor(
      List<String> tokens) {
    if (tokens.isEmpty) return null;
    final t = tokens.join(' ');

    // Silent enders: "stop", "that's all" — the point is silence. These
    // are EXACT phrases, so they are checked before the command-word
    // guard: `that's all` contains the guard word `all`, but the whole
    // phrase is unambiguous.
    if (const [
      'stop',
      'quiet',
      'shut up',
      'silence',
      'never mind',
      'nevermind',
      'forget it',
      'cancel',
      'enough',
      'thats all',
      'that is all',
      'nothing else',
    ].contains(t)) {
      return (pre, heard) {
        _phase = SiriPhase.idle;
        _windowExpiresAt = null;
        _reportContext = false;
        _consecutiveRejects = 0;
        assistant.endSession();
        return SiriReaction(
          phase: SiriPhase.idle,
          cues: [...pre, SiriCue.sessionEnd],
          heard: heard,
          layer: 'ender',
        );
      };
    }
    if (tokens.length > 4) return null;
    if (_hasCommandWords(tokens)) return null;

    // Thank you: answer, then end.
    if (t == 'thanks' || t == 'thank you' || t == 'thank you robi') {
      return (pre, heard) {
        _phase = SiriPhase.speaking;
        _endAfterSpeech = true;
        return SiriReaction(
          phase: SiriPhase.speaking,
          cues: [...pre, SiriCue.listenEnd],
          spoken: persona.line(PersonaIntent.thanks),
          heard: heard,
          layer: 'ender',
          endAfterSpeech: true,
        );
      };
    }

    // Bye / good night: answer, then end. A greeting never toggles.
    if (t == 'bye' || t == 'goodbye' || t == 'good bye') {
      return (pre, heard) {
        _phase = SiriPhase.speaking;
        _endAfterSpeech = true;
        return SiriReaction(
          phase: SiriPhase.speaking,
          cues: [...pre, SiriCue.listenEnd],
          spoken: persona.line(PersonaIntent.goodbye),
          heard: heard,
          layer: 'ender',
          endAfterSpeech: true,
        );
      };
    }
    if (t == 'good night' || t == 'goodnight') {
      return (pre, heard) {
        _phase = SiriPhase.speaking;
        _endAfterSpeech = true;
        return SiriReaction(
          phase: SiriPhase.speaking,
          cues: [...pre, SiriCue.listenEnd],
          spoken: persona.line(PersonaIntent.goodNight),
          heard: heard,
          layer: 'ender',
          endAfterSpeech: true,
        );
      };
    }
    return null;
  }

  // ---------------------------------------------------------------------
  // Persona detection
  // ---------------------------------------------------------------------

  /// Maps a short, command-free utterance to a persona intent, or null
  /// when it is not small talk. The guard runs FIRST: anything with an
  /// on/off word, a power verb, a device-class word or a number is a
  /// command and belongs to the v5 assistant.
  PersonaIntent? _personaIntentFor(List<String> tokens) {
    if (tokens.isEmpty || tokens.length > 5) return null;
    final t = tokens.join(' ');

    // Joke patterns that contain a command-shaped verb (`make me
    // laugh`) are checked BEFORE the guard — the whole phrase is
    // unambiguous, and the guard would eat `make`.
    if (t == 'make me laugh') return PersonaIntent.joke;

    if (_hasCommandWords(tokens)) return null;

    // Greetings (bare — time-aware).
    if (const ['hi', 'hello', 'hey', 'yo', 'hi there', 'hello there']
        .contains(t)) {
      return PersonaIntent.greeting;
    }

    // Explicit time-of-day greetings.
    if (t == 'good morning') return PersonaIntent.goodMorning;
    if (t == 'good afternoon') return PersonaIntent.goodAfternoon;
    if (t == 'good evening') return PersonaIntent.goodEvening;

    // Identity.
    if (t == 'who are you' || t == 'whats your name' ||
        t == 'what is your name') {
      return PersonaIntent.whoAreYou;
    }
    if (t == 'who made you' || t == 'who created you') {
      return PersonaIntent.whoMadeYou;
    }

    // Capabilities.
    if (t == 'what can you do' || t == 'anything else' || t == 'help' ||
        t == 'what else can you do') {
      return PersonaIntent.whatCanYouDo;
    }

    // Small talk.
    if (t == 'how are you' || t == 'hows it going' ||
        t == 'how you doing') {
      return PersonaIntent.howAreYou;
    }
    if (t == 'are you there' || t == 'you there' || t == 'are you awake') {
      return PersonaIntent.areYouThere;
    }
    if (t == 'i love you') return PersonaIntent.loveYou;

    // Jokes.
    if (t == 'joke' || t == 'tell me a joke' || t == 'say something funny' ||
        t == 'tell me another one') {
      return PersonaIntent.joke;
    }
    return null;
  }

  PersonaIntent _greetingIntentFor(DateTime now) {
    final h = now.hour;
    if (h >= 5 && h < 12) return PersonaIntent.goodMorning;
    if (h >= 12 && h < 17) return PersonaIntent.goodAfternoon;
    if (h >= 17 && h < 22) return PersonaIntent.goodEvening;
    return PersonaIntent.greeting;
  }

  // ---------------------------------------------------------------------
  // Follow-up queries
  // ---------------------------------------------------------------------

  /// `brighter` / `dimmer` about the last device. Honest about
  /// hardware: proposes a level to say, or says there is no dimmer.
  ParsedCommand? _brightnessAsk(List<String> tokens) {
    if (tokens.isEmpty || tokens.length > 5) return null;
    final t = tokens.join(' ');
    final bool wantsBrighter;
    if (RegExp(r'\b(brighter|brighten|brighten up|more light)\b')
        .hasMatch(t)) {
      wantsBrighter = true;
    } else if (RegExp(r'\b(dimmer|darker|softer|less light)\b').hasMatch(t)) {
      wantsBrighter = false;
    } else {
      return null;
    }
    // Guard: anything with a power verb or on/off is a command.
    if (_hasCommandWords(tokens)) return null;

    final last = assistant.lastDevices;
    if (last.length != 1) return null;
    final match = assistant.home.where((d) => d.name == last.first);
    if (match.isEmpty) return null;
    final device = match.first;
    if (device.brightness == null) {
      return ParsedCommand(
        action: VoiceAction.help,
        devices: [device.name],
        decision: Decision.respond,
        confidence: 0.9,
        spoken: '${device.name} does not have a dimmer — '
            'I can switch it on or off.',
        layer: 'followup',
      );
    }
    final direction = wantsBrighter ? 'brighter' : 'dimmer';
    final proposal = wantsBrighter
        ? (device.brightness! + 20).clamp(0, 100)
        : (device.brightness! - 20).clamp(0, 100);
    return ParsedCommand(
      action: VoiceAction.help,
      devices: [device.name],
      decision: Decision.respond,
      confidence: 0.9,
      spoken: '${device.name} is at ${device.brightness} percent. '
          "To go $direction, say 'set it to $proposal'.",
      layer: 'followup',
    );
  }

  /// `and the lights?` / `what about the sockets?` / `and socket two?` —
  /// a follow-up to the last status report, answered with the class or
  /// the single device state. On/off words and `all`/`every` bail out —
  /// `and the lights on` is a COMMAND (`turn the lights on too`), not
  /// a question, and must reach the assistant.
  ParsedCommand? _followUpQuery(List<String> tokens) {
    if (tokens.isEmpty || tokens.length > 6) return null;
    if (tokens.any((w) =>
        w == 'on' || w == 'off' || w == 'all' || w == 'every')) {
      return null;
    }
    var rest = tokens;
    if (rest.first == 'and') {
      rest = rest.sublist(1);
    } else if (tokens.length >= 2 &&
        (tokens[0] == 'what' || tokens[0] == 'how') &&
        tokens[1] == 'about') {
      rest = tokens.sublist(2);
    } else {
      return null;
    }
    if (rest.isEmpty) return null;
    if (rest.first == 'the') rest = rest.sublist(1);
    if (rest.isEmpty) return null;

    // A full device: `and socket two?`.
    final device = _resolveDevice(rest);
    if (device != null) {
      return ParsedCommand(
        action: VoiceAction.queryState,
        devices: [device.name],
        decision: Decision.respond,
        confidence: 0.85,
        spoken: '${device.name} is ${device.isOn ? 'on' : 'off'}.',
        layer: 'followup',
      );
    }

    // A class: `and the lights?`.
    final cls = singularizeWord(rest.first);
    final members = assistant.home
        .where((d) => d.nameTokens.first == cls)
        .toList();
    if (members.isEmpty) return null;

    if (members.length == 1) {
      final d = members.first;
      return ParsedCommand(
        action: VoiceAction.queryState,
        devices: [d.name],
        decision: Decision.respond,
        confidence: 0.85,
        spoken: '${d.name} is ${d.isOn ? 'on' : 'off'}.',
        layer: 'followup',
      );
    }

    final on =
        sortedNatural(members.where((d) => d.isOn).map((d) => d.name));
    final plural = cls.endsWith('s') ? cls : '${cls}s';
    final unit = on.length == 1 ? cls : plural;
    String spoken;
    if (on.isEmpty) {
      spoken = 'No $plural are on.';
    } else {
      final verb = on.length == 1 ? 'is' : 'are';
      final head = on.length == members.length
          ? 'All ${members.length} $plural are on: ${_joinNames(on)}.'
          : '${on.length} $unit $verb on: ${_joinNames(on)}. '
              '${members.length - on.length} '
              '${members.length - on.length == 1 ? 'is' : 'are'} off.';
      spoken = head;
    }
    return ParsedCommand(
      action: VoiceAction.queryState,
      devices: [for (final d in members) d.name],
      decision: Decision.respond,
      confidence: 0.85,
      spoken: spoken,
      layer: 'followup',
    );
  }

  /// Finds a device whose full name matches [tokens] (words or number
  /// words: `socket two` == `Socket 2`).
  Device? _resolveDevice(List<String> tokens) {
    for (final d in assistant.home) {
      final name = d.nameTokens;
      if (name.length != tokens.length) continue;
      var ok = true;
      for (var i = 0; i < name.length; i++) {
        if (!_wordMatches(tokens[i], name[i])) {
          ok = false;
          break;
        }
      }
      if (ok) return d;
    }
    return null;
  }

  bool _wordMatches(String spoken, String nameToken) {
    if (spoken == nameToken) return true;
    final n = int.tryParse(nameToken);
    if (n != null && numberFor(spoken) == n) return true;
    return false;
  }

  String _joinNames(List<String> names) => names.length == 1
      ? names.first
      : '${names.sublist(0, names.length - 1).join(', ')} '
          'and ${names.last}';

  // ---------------------------------------------------------------------
  // Token helpers
  // ---------------------------------------------------------------------

  /// True when the utterance contains anything that belongs to a
  /// command: on/off, a power verb, a device-class word, a number.
  /// Persona and enders never fire on such an utterance.
  bool _hasCommandWords(List<String> tokens) {
    const verbs = {
      'turn', 'switch', 'put', 'set', 'dim', 'make', 'on', 'off',
      'all', 'every', 'percent', 'brightness', 'status', 'report',
      'stats', 'state',
    };
    final classes = assistant.home
        .map((d) => d.nameTokens)
        .expand((t) => t)
        .where((w) => int.tryParse(w) == null)
        .toSet();
    for (final t in tokens) {
      if (verbs.contains(t)) return true;
      if (classes.contains(t)) return true;
      if (classes.contains(singularizeWord(t))) return true;
      if (int.tryParse(t) != null || numberFor(t) != null) return true;
    }
    return false;
  }

  /// Lowercase, punctuation to spaces, apostrophes deleted, collapsed.
  List<String> _cleanTokens(String text) => _clean(text)
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();

  String _clean(String word) => word
      .toLowerCase()
      .replaceAll("'", '')
      .replaceAll(RegExp(r'[^a-z0-9 ]'), ' ')
      .trim();
}
