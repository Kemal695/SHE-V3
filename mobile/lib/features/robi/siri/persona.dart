/// The Siri-style persona — what the assistant SAYS when it is not
/// switching anything.
///
/// The v5 conversational layer has one fixed line per intent, which
/// reads like a vending machine on the third "hello". Real assistants
/// vary their phrasing and never say the same line twice in a row.
/// This file is that rule, and nothing else:
///
/// 1. Every intent has a pool of at least three lines.
/// 2. The same line is never picked twice in a row for the same intent
///    (the `no immediate repeat` rule).
/// 3. Every pool entry is SHORT. Small talk is a garnish, not the meal;
///    the commands stay the meal.
///
/// Determinism: pass [seed] to [RobiPersona.line] and the pick is
/// reproducible — the tests rely on it, and a capture log can pin the
/// exact line that was spoken.
library;

import 'dart:math' as math;

/// The conversational intents the persona owns. Commands are NOT here —
/// a `good night` that silently turns everything off is a scene, not a
/// conversation, and scenes act without asking. That is why
/// [PersonaIntent.goodNight] only ever SPEAKS.
enum PersonaIntent {
  /// A bare `hi` / `hello` / `hey`. Time-aware: the session resolves it
  /// to a morning / afternoon / evening greeting, or this pool at night.
  greeting,

  yesPrompt,
  whoAreYou,
  whoMadeYou,
  whatCanYouDo,
  joke,
  howAreYou,
  areYouThere,
  loveYou,
  thanks,
  goodbye,
  goodMorning,
  goodAfternoon,
  goodEvening,
  goodNight,
}

class RobiPersona {
  RobiPersona({int randomSeed = 0}) : _rnd = math.Random(randomSeed);

  final math.Random _rnd;
  final Map<PersonaIntent, int> _lastPick = {};

  static const Map<PersonaIntent, List<String>> _pools = {
    PersonaIntent.greeting: [
      'Hello.',
      'Hey! What can I do for you?',
      'Hello there. Say a command whenever you are ready.',
    ],
    PersonaIntent.yesPrompt: [
      'Yes?',
      "I'm listening.",
      'Go ahead.',
    ],
    PersonaIntent.whoAreYou: [
      "I'm Robi — your home's assistant. I listen for my name, and I "
          "keep your lights and sockets in line.",
      'Robi. One name, your whole home. Say a command and watch me work.',
      "I'm Robi. Think of me as the voice of your home — with a better "
          'memory for switches.',
    ],
    PersonaIntent.whoMadeYou: [
      'I was custom-built for this app. No big-tech campus — just a very '
          'patient team and a very long capture log.',
      "Your app's team made me. You named me. Fair's fair.",
      'Made for your home, run on your phone. That is the whole resume.',
    ],
    PersonaIntent.whatCanYouDo: [
      "I can switch your lights and sockets, dim what dims, and tell you "
          'exactly what is on. Just say my name and ask.',
      "Try 'turn on socket two', 'what's on', or 'tell me my home "
          "status'. And I repeat myself if you did not catch me.",
      'Lights, sockets, reports — and the truth about what is on. '
          'Say the word.',
    ],
    PersonaIntent.joke: [
      'Why did the smart bulb go to school? To get a little brighter.',
      'I asked your sockets for a joke. They said: pull my plug.',
      'My Wi-Fi told me it needed space. Now we only talk at 2.4 '
          'gigahertz.',
      "Why don't lights ever gossip? They are afraid of leaking current.",
      "I'd tell you a joke about my battery, but it does not have the "
          'energy right now.',
    ],
    PersonaIntent.howAreYou: [
      'Running at full brightness, thanks.',
      'Fully charged and listening.',
      'All systems on — except the ones you switched off.',
    ],
    PersonaIntent.areYouThere: [
      "I'm here.",
      'Always listening. That is the job.',
      'Right here, waiting on a word.',
    ],
    PersonaIntent.loveYou: [
      "That's kind. I'm quite attached to you too — you did name me Robi.",
      'I love that you asked. Now, about those lights?',
      'You tell the best jokes. Oh, wait — that is my line.',
    ],
    PersonaIntent.thanks: [
      "You're welcome.",
      'Any time.',
      'Happy to help.',
    ],
    PersonaIntent.goodbye: [
      'Bye for now.',
      'See you soon.',
      "I'm here when you need me.",
    ],
    PersonaIntent.goodMorning: [
      'Good morning.',
      "Morning! The home's awake — just tell me what to switch.",
      "Good morning. Coffee's on you, lights are on me.",
    ],
    PersonaIntent.goodAfternoon: [
      'Good afternoon.',
      'Afternoon! Ready when you are.',
      'Good afternoon. What can I switch for you?',
    ],
    PersonaIntent.goodEvening: [
      'Good evening.',
      'Evening! Winding down, or switching things on?',
      'Good evening. Lights, sockets — your call.',
    ],
    // Good night SPEAKS ONLY: a greeting must never mass-toggle 24
    // devices on its way out. That is a scene, and scenes ask first.
    PersonaIntent.goodNight: [
      'Good night.',
      'Good night — sleep well.',
      "Good night. I'll keep an ear out.",
    ],
  };

  /// One line for [intent]. [seed] makes the pick reproducible; without
  /// it the pick is random but still never the same line twice in a row
  /// for the same intent.
  String line(PersonaIntent intent, {int? seed}) {
    final pool = _pools[intent]!;
    var index = (seed ?? _rnd.nextInt(pool.length)) % pool.length;
    if (pool.length > 1 && _lastPick[intent] == index) {
      index = (index + 1) % pool.length; // no immediate repeat
    }
    _lastPick[intent] = index;
    return pool[index];
  }

  /// The pools, for the port and the tests.
  Map<PersonaIntent, List<String>> get pools => _pools;
}
