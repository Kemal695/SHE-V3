/// Conversational fallback — capture #3 row 17.
///
/// `is there anything else` got "I heard ... but didn't understand it."
/// The user was asking what else Robi can do — a help request, spoken
/// conversationally, rejected because the grammar only knows commands.
///
/// Rules are SHORT by design: only utterances of at most 5 tokens can
/// be conversational. That guard matters — `high so if it's okay it is`
/// (row 21) contains the sound "hi"/"high" and must stay a *device*
/// candidate for the phonetic layer, never a greeting.
library;

import 'model.dart';

/// Returns a spoken-only [ParsedCommand] for a conversational
/// utterance, else null.
ParsedCommand? parseConversational(String utterance) {
  final t = utterance
      .toLowerCase()
      .replaceAll(RegExp(r"[^a-z\s']"), ' ')
      .replaceAll("'", '')
      .trim()
      .replaceAll(RegExp(r'\s+'), ' ');
  if (t.isEmpty) return null;
  final words = t.split(' ');
  if (words.length > 5) return null; // guard: long = command-shaped

  // Help / capabilities.
  if (RegExp(r'\b(anything|what) else\b').hasMatch(t) ||
      RegExp(r'^help\b').hasMatch(t) ||
      RegExp(r'\bwhat can you do\b').hasMatch(t) ||
      RegExp(r'\bwho are you\b').hasMatch(t)) {
    return const ParsedCommand(
      action: VoiceAction.help,
      devices: [],
      decision: Decision.respond,
      confidence: 1.0,
      layer: 'conversational',
      spoken: "I can control your devices and tell you their status. "
          "Try: socket three on, turn off the bedroom light, "
          "or tell me all my device status.",
    );
  }

  // Thanks.
  if (RegExp(r'\bthank(s| you)\b').hasMatch(t)) {
    return const ParsedCommand(
      action: VoiceAction.help,
      devices: [],
      decision: Decision.respond,
      confidence: 1.0,
      layer: 'conversational',
      spoken: "You're welcome.",
    );
  }

  // Greeting (only very short ones, 2 words max).
  if (words.length <= 2 &&
      RegExp(r'^(hi|hello|hey)\b').hasMatch(t)) {
    return const ParsedCommand(
      action: VoiceAction.help,
      devices: [],
      decision: Decision.respond,
      confidence: 1.0,
      layer: 'conversational',
      spoken: "Hello. Ask me to control a device, or for your "
          "device status.",
    );
  }

  return null;
}
