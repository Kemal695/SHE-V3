/// Phonetic device matching — the layer that generalises ASR mishearing.
///
/// The three live captures show the recogniser distorting the *same*
/// source words in many surface forms: the user's "socket three on"
/// came back as `it's okay three on`, `so get three`, `also get
/// three`, `also cat`, `is okay sweet`. PR #112 fixed those one exact
/// string at a time (a closed alias table). That is a treadmill: every
/// new capture finds a new surface form of the same *sound*.
///
/// This module replaces the treadmill with a deterministic sound
/// matcher. No network, no API key, and it fires on variants nobody has
/// ever captured — because it compares consonant skeletons, not
/// strings:
///
/// 1. [phoneticKey] collapses a word to its consonant skeleton
///    (voiced/unvoiced merged: g→k, d→t, z→s, v→f; vowels and the
///    glides h/w/y dropped). `socket` -> `skt`.
/// 2. [matchDevices] slides a 1-4 token window over the utterance and
///    measures what fraction of a device class's skeleton occurs, in
///    order, inside the window. Full coverage = strong; 2/3 = near
///    miss -> the caller asks a question instead of rejecting.
/// 3. A number word inside or right after the window resolves the
///    instance (`three`, `to`, `sweet` from capture #3, `siri` and
///    `for` from capture #4).
///
/// Safety: utterances longer than 9 tokens are refused outright —
/// sound-matching inside a rambling sentence is how false positives
/// are born — and every execution this layer produces is tagged
/// `viaPhoneticRescue` so the trial can measure its accuracy apart
/// from exact-grammar accuracy.
library;

import 'model.dart';

/// Consonant skeleton of one word.
/// `socket` -> `skt`, `also`+`get` -> `ls`+`kt`, `it's`+`okay` -> `ts`+`k`.
/// `gh` is silent in light/high/night — dropped before keying.
///
/// Capture #17 (the customer's own words): "most of the time the voice
/// assistant translates 'socket three' into 'circuit three'". `circuit`
/// is pronounced SUR-kit — a SOFT c — but this function keyed it by
/// spelling (`c` before `r` read as `k`), producing `krkt`. `krkt`
/// contains no `s`, so `socket`'s `skt` could never cover it and every
/// `circuit N` died at the phonetic layer (capture #16 12:17:19
/// `circuit 7` -> reject, while the customer said `socket seven`).
/// The soft-c rule (c before e/i/y sounds as `s`) keys `circuit` ->
/// `srkt`, which covers `skt` fully — and generalises to every
/// soft-c surface the recogniser has not produced yet.
String phoneticKey(String word) {
  var w = word
      .toLowerCase()
      .replaceAll('gh', '')
      .replaceAll(RegExp(r"[^a-z0-9]"), '');
  // Soft c: `circuit` -> `sircuit`, `certain` -> `sertain`. Applied
  // before keying so the switch below sees an `s` sound, not a `k`.
  w = w.replaceAll('ci', 'si').replaceAll('ce', 'se').replaceAll('cy', 'sy');
  var prev = '';
  final out = StringBuffer();
  for (final ch in w.split('')) {
    final String c;
    switch (ch) {
      case 'g':
      case 'q':
      case 'c':
      case 'k':
      case 'x':
        c = 'k';
      case 'z':
      case 's':
        c = 's';
      case 'v':
      case 'f':
        c = 'f';
      case 'd':
      case 't':
        c = 't';
      case 'b':
      case 'p':
        c = 'p';
      case 'm':
        c = 'm';
      case 'n':
        c = 'n';
      case 'l':
        c = 'l';
      case 'r':
        c = 'r';
      case 'a':
      case 'e':
      case 'i':
      case 'o':
      case 'u':
      case 'h':
      case 'w':
      case 'j':
      case 'y':
        continue; // dropped: vowels, glides, and glide-equivalents
      default:
        continue;
    }
    if (c != prev) {
      out.write(c);
      prev = c;
    }
  }
  return out.toString();
}

/// What fraction of [needle]'s characters occur in order inside
/// [haystack]? `skt` in `lskt` -> 1.0; `skt` in `kt` -> 0.66.
double subsequenceCoverage(String needle, String haystack) {
  if (needle.isEmpty) return 0;
  var i = 0;
  for (final ch in haystack.split('')) {
    if (i < needle.length && ch == needle[i]) i++;
  }
  return i / needle.length;
}

/// Number words the recogniser emits, plus the accent confusions the
/// captures actually produced: `to`/`too` (captures 2-1, 3-9, 3-23),
/// `sweet` (capture 3-7, "socket three" heard as "is okay sweet"),
/// `siri` (capture 4-1/4-2 — this speaker's "three": Amharic has no
/// /th/, so "is socket three" came back as "is okay Siri"), and
/// `for` (capture 4-6, "socket four" heard as "he's okay for").
/// Standard words, evidence-based confusions, nothing speculative.
const numberConfsions = <String, int>{
  'one': 1,
  'two': 2, 'to': 2, 'too': 2,
  'three': 3, 'sweet': 3, 'siri': 3,
  'four': 4, 'for': 4,
  'five': 5,
  'six': 6,
  'seven': 7,
  'eight': 8,
  'nine': 9,
};

int? numberFor(String token) {
  if (numberConfsions.containsKey(token)) return numberConfsions[token];
  // `5:00` -> the FIRST digit run only (5), never `500`.
  final m = RegExp(r'\d+').firstMatch(token);
  return m == null ? null : int.tryParse(m.group(0)!);
}

/// One device class found in the utterance by sound.
class DeviceMatch {
  /// Class key, e.g. `socket` — a *class*, not an instance.
  final String classDisplay; // 'socket' | 'tv soket' | 'bedroom light'

  /// Home devices that are members of this class.
  final List<String> candidates;

  /// Fraction of the class skeleton heard in order. 1.0 = strong.
  final double coverage;

  /// Instance number if spoken (`three` -> 3), else null.
  final int? instance;

  /// The concrete device, when [instance] resolves to one in the home.
  final Device? device;

  /// Window bounds in the token list, including the number token when
  /// it sat right after the class sound.
  final int tokenStart, tokenEnd;

  const DeviceMatch({
    required this.classDisplay,
    required this.candidates,
    required this.coverage,
    this.instance,
    this.device,
    required this.tokenStart,
    required this.tokenEnd,
  });
}

/// Best device-class match in the utterance, or null.
DeviceMatch? matchDevices(List<Device> home, List<String> tokens) {
  if (tokens.isEmpty || tokens.length > 9) return null;

  // class display -> member device names
  final classes = <String, List<String>>{};
  for (final d in home) {
    // `Socket 1` -> class `socket`; `Tv soket` -> class `tv soket`
    // (whole-name classes keep their full name as the display).
    final cls = d.nameTokens.length == 2 &&
            int.tryParse(d.nameTokens[1]) != null
        ? d.nameTokens[0]
        : d.nameTokens.join(' ');
    classes.putIfAbsent(cls, () => []).add(d.name);
  }

  final keys = tokens.map(phoneticKey).toList();
  DeviceMatch? best;

  for (final entry in classes.entries) {
    final classDisplay = entry.key;
    // Key each class word SEPARATELY, then join: `tv soket` -> t + skt.
    // (Keying the joined string would insert phantom consonants.)
    final classKey = classDisplay
        .split(' ')
        .map(phoneticKey)
        .join();
    if (classKey.isEmpty) continue;

    for (var start = 0; start < tokens.length; start++) {
      for (var len = 1;
          len <= 4 && start + len <= tokens.length;
          len++) {
        final windowKey = keys.sublist(start, start + len).join();
        if (windowKey.isEmpty) continue;

        // If the window's last token is a number and the class sound
        // stands without it, treat that token as the instance instead.
        var wLen = len;
        var instance = numberFor(tokens[start + wLen - 1]);
        var windowKeyAdj = windowKey;
        if (instance != null && wLen > 1) {
          final withoutLast =
              keys.sublist(start, start + wLen - 1).join();
          if (subsequenceCoverage(classKey, withoutLast) >= 0.66) {
            windowKeyAdj = withoutLast;
            wLen--;
          } else {
            instance = null;
          }
        }

        // Precision guard: a window whose consonant skeleton is much
        // longer than the class skeleton is a rambling span, not a
        // device name (`switch off every socket` must not sound like
        // `tv soket` just because the letters occur somewhere).
        if (windowKeyAdj.length > classKey.length + 2) continue;

        final cov = subsequenceCoverage(classKey, windowKeyAdj);
        // Short class keys (`tv` -> `t`) must match exactly —
        // otherwise one consonant words would match everything.
        final minCov = classKey.length <= 2 ? 1.0 : 0.66;
        if (cov < minCov) continue;

        // Instance right after the (adjusted) window?
        var end = start + wLen;
        if (instance == null && end < tokens.length) {
          final n = numberFor(tokens[end]);
          if (n != null) {
            instance = n;
            end++;
          }
        }

        // Resolve the concrete device when the class is numbered and
        // the instance exists; whole-name classes resolve directly.
        Device? device;
        if (entry.value.length == 1 && classDisplay.contains(' ')) {
          device = home.firstWhere(
              (d) => d.nameTokens.join(' ') == classDisplay);
        } else if (instance != null) {
          for (final d in home) {
            final w = d.nameTokens;
            if (w.length == 2 && w[0] == classDisplay) {
              if (int.tryParse(w[1]) == instance) device = d;
            }
          }
        }

        final m = DeviceMatch(
          classDisplay: classDisplay,
          candidates: entry.value,
          coverage: cov,
          instance: instance,
          device: device,
          tokenStart: start,
          tokenEnd: end,
        );
        final bestCov = best?.coverage ?? -1.0;
        final better = best == null ||
            m.coverage > bestCov ||
            (m.coverage == bestCov && m.device != null);
        if (better) best = m;
      }
    }
  }
  return best;
}

/// True when a power word (`on`/`off`) survived somewhere.
bool hasPowerAction(List<String> tokens) =>
    tokens.any((t) => t == 'on' || t == 'off');
