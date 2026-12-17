// =============================================================================
// SHE V3 — Recognition bias phrases (the recogniser's vocabulary)
// =============================================================================
// Android 13+ speech adaptation (`EXTRA_BIASING_STRINGS`) expects FULL
// SENTENCES a user would actually say — not vocabulary fragments; a fragment
// list starved the engine into returning no text at all (see RobiSpeech.kt).
// The list stays capped at 48: a longer list crowds out the very names it is
// meant to protect.
//
// THE CAP IS A PRIORITY QUEUE, NOT A TRUNCATION (capture 2026-12-17)
// ------------------------------------------------------------------
// The previous builder inserted 68 sentences in a fixed order and called
// `.take(48)`. Insertion order was verb-first only ("turn on socket one",
// "turn off socket one", …), so the cap silently kept the first 48 of those
// and cut EVERYTHING else: all "turn off light N", all group sentences and —
// worst — every personalised name added by [addBiasPhrases]. Renamed devices
// ("bedroom light") never reached the recogniser at all. On the phone that
// produced, word for word:
//
//   said:  "socket three on"  ->  heard: "it's okay three on"  (rejected)
//   said:  "socket five on"   ->  heard: "it's okay at 5:00"   (rejected)
//   said:  "turn on socket"   ->  heard: "turn on socket"      (executed)
//
// The biased verb-first shape survived; the device-first shape people
// actually say never existed in the list. Selection is now by tier, so under
// the 48 cap the most valuable sentences survive first:
//
//   1. every home name, bare                     ("socket three")
//   2. every home name with trailing polarity    ("socket three on/off")
//   3. the group sentences                      ("turn on all the lights")
//   4. verb-first shapes, while budget lasts     ("turn on socket three")
//
// Cold start (no context loaded yet) falls back to the firmware's own channel
// names: sockets 1-8 and lights 1-8, bare + polarity. The first
// `loadContext()` replaces those with the home's real names.
// =============================================================================

import 'package:flutter/foundation.dart';

/// Number words 1..16 — bias strings should match how a sentence is
/// TRANSCRIBED, and a spoken "three" comes back as the word, not "3".
const List<String> _numberWords = [
  'one', 'two', 'three', 'four', 'five', 'six', 'seven', 'eight',
  'nine', 'ten', 'eleven', 'twelve', 'thirteen', 'fourteen', 'fifteen',
  'sixteen',
];

/// The recogniser's bias list for the current home. See the file header for the
/// tier order and why the cap must never again be a silent truncation.
List<String> biasPhrases() {
  final phrases = <String>{
    // Tier 1: the bare names. A device the recogniser can at least HEAR
    // is a device the grammar can ask about ("socket three — on or off?").
    for (final n in _extra) n,
    // Tier 2: device-first with a trailing polarity — the shape the captures
    // show people actually say ("socket three on", "bedroom light on").
    for (final n in _extra) '$n on',
    for (final n in _extra) '$n off',
  };
  if (_extra.isEmpty) {
    // Cold start: the firmware's default channel names (device_profiles.c:
    // channels 0-7 Light 1-8, 8-15 Socket 1-8). Needs no runtime data, fits the
    // cap exactly, and the first context load replaces it with real names.
    for (final n in _numberWords.take(8)) {
      phrases
        ..add('socket $n')
        ..add('socket $n on')
        ..add('socket $n off')
        ..add('light $n')
        ..add('light $n on')
        ..add('light $n off');
    }
    return phrases.take(48).toList(growable: false);
  }
  // Tier 3: whole-class commands.
  phrases
    ..add('turn on all the lights')
    ..add('turn off all the lights')
    ..add('turn on all the sockets')
    ..add('turn off all the sockets');
  // Tier 4: verb-first phrasing, while the budget lasts.
  for (final n in _extra) {
    phrases
      ..add('turn on $n')
      ..add('turn off $n');
  }
  return phrases.take(48).toList(growable: false);
}

final Set<String> _extra = <String>{};

/// Add user-defined names (renamed devices, groups, scenes, automations,
/// custom command phrases) to the bias list.
///
/// Called from the command context loader, which is the only place that knows
/// what the user called their devices ("bedroom light", "Tv soket"). Names are
/// lower-cased (bias strings are speech, not display text) and a digit name
/// ("socket 3") also contributes its spoken form ("socket three"), because a
/// spoken "three" is transcribed as the word.
void addBiasPhrases(Iterable<String> names) {
  for (final raw in names) {
    final t = raw.trim().toLowerCase();
    if (t.length >= 3 && t.length <= 40) {
      _extra.add(t);
      final spoken = _toSpokenNumbers(t);
      if (spoken != t) _extra.add(spoken);
    }
  }
}

/// Replace standalone digit tokens 0..16 with their words ("socket 3" ->
/// "socket three"). Other tokens are untouched.
String _toSpokenNumbers(String s) {
  var changed = false;
  final toks = s.split(RegExp(r'\s+'));
  for (var i = 0; i < toks.length; i++) {
    final d = int.tryParse(toks[i]);
    if (d != null && d >= 0 && d < _numberWords.length + 1) {
      toks[i] = d == 0 ? 'zero' : _numberWords[d - 1];
      changed = true;
    }
  }
  return changed ? toks.join(' ') : s;
}

/// Test hook: the vocabulary is process-global in the app (the context loader
/// refreshes it); unit tests must start from a clean slate.
@visibleForTesting
void clearBiasPhrases() => _extra.clear();
