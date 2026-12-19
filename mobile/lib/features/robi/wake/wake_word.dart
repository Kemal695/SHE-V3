/// Accent-tolerant acceptance of the wake word "Robi".
///
/// Why this exists: "Robi" is two syllables and four phonemes
/// (/R OW B IY/). A keyword spotter trained on one speaker misses it
/// often for a second speaker, and the customer reports needing 3-4
/// attempts. When the app confirms a wake from the recogniser transcript
/// (the "did I actually hear Robi?" check after the detector fires, or
/// the headless path's first transcript), an exact string compare turns
/// every accent variant into a miss: `robie`, `robby`, `ruby`,
/// `rowbee` are all the same word to a human and all different to `==`.
///
/// The matcher is deliberately conservative about WHERE the wake word may
/// appear (first content token only) and tolerant about HOW it is spelled.
/// It never matches a command, because a command does not start with the
/// wake word.
library;

import 'dart:math' as math;

/// One accepted surface form, with the confidence it was accepted at.
class WakeWordMatch {
  const WakeWordMatch({required this.alias, required this.confidence});

  /// The alias that matched, in the matcher's canonical spelling.
  final String alias;

  /// 1.0 exact, 0.95 joined form, 0.9 one edit, 0.8 same consonant frame.
  final double confidence;

  @override
  String toString() => 'WakeWordMatch($alias, $confidence)';
}

/// An accepted wake-word PREFIX, with how many leading tokens it covers
/// (fillers included). Used by the Siri layer to strip `Hey Robi` off a
/// one-shot utterance and parse the rest.
class WakeWordPrefix {
  const WakeWordPrefix({
    required this.alias,
    required this.confidence,
    required this.tokensConsumed,
  });

  /// The alias that matched, in the matcher's canonical spelling.
  final String alias;

  /// 1.0 exact, 0.95 joined form, 0.9 one edit, 0.8 consonant frame.
  final double confidence;

  /// Tokens to strip: leading fillers plus the wake word itself.
  final int tokensConsumed;

  @override
  String toString() =>
      'WakeWordPrefix($alias, $confidence, tokens=$tokensConsumed)';
}

class WakeWordMatcher {
  WakeWordMatcher({
    List<String> phrases = const ['robi'],
    Map<String, List<String>> extraAliases = const {},
    this.maxEditDistance = 1,
    this.confidenceThreshold = 0.8,
  }) {
    for (final phrase in phrases) {
      final aliases = <String>{
        ...?defaultAliases[phrase],
        ...?extraAliases[phrase],
        phrase,
      }.toList()
        ..sort((a, b) => b.length.compareTo(a.length));
      _aliases[phrase] = aliases;
    }
  }

  /// Surface forms captured or judged plausible for this speaker. The
  /// list is an alias *family*, not a fix for one capture: the consonant
  /// frame rule below covers forms that are not listed.
  static const Map<String, List<String>> defaultAliases = {
    'robi': [
      'robi',
      'robie',
      'roby',
      'robby',
      'robbe',
      'robee',
      'rowbee',
      'rowbe',
      'ruby',
      'rouby',
      'robu',
    ],
  };

  /// Words that may sit in front of the wake word without being part of it.
  static const Set<String> fillers = {
    'hey',
    'okay',
    'ok',
    'please',
    'hi',
    'hello',
    'say',
  };

  final Map<String, List<String>> _aliases = {};
  final int maxEditDistance;
  final double confidenceThreshold;

  int get _maxAliasTokens => _aliases.values
      .expand((v) => v)
      .map((a) => a.split(' ').length)
      .fold(1, math.max);

  /// Normalises a transcript: lower case, punctuation (including apostrophes)
  /// to spaces, collapsed whitespace.
  static String normalize(String transcript) => transcript
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  /// Returns the best wake-word match, or null when the transcript does not
  /// start with the wake word.
  ///
  /// [requireAtStart] is the safety rail: the wake word must be the first
  /// content token (optionally behind a filler such as "hey"). Pass false
  /// only for a probe that deliberately looks for the word anywhere in a
  /// short window.
  WakeWordMatch? match(String transcript, {bool requireAtStart = true}) {
    final normalised = normalize(transcript);
    if (normalised.isEmpty) return null;

    final tokens = normalised.split(' ');
    final starts = <int>[];
    if (requireAtStart) {
      var start = 0;
      while (start < tokens.length && fillers.contains(tokens[start])) {
        start++;
      }
      if (start < tokens.length) starts.add(start);
    } else {
      for (var start = 0; start < tokens.length && start < 4; start++) {
        starts.add(start);
      }
    }

    WakeWordMatch? best;
    for (final start in starts) {
      // Two tokens is enough to join `row bee`; longer aliases raise it.
      final maxTake = math.min(
        math.max(2, _maxAliasTokens),
        tokens.length - start,
      );
      for (var take = 1; take <= maxTake; take++) {
        final parts = tokens.sublist(start, start + take);
        final candidate = parts.join(' ');
        for (final phrase in _aliases.keys) {
          for (final alias in _aliases[phrase]!) {
            // A single token may differ by an edit or a consonant frame.
            // A joined candidate (`row bee`) must match a joined alias
            // exactly, or `is robi` would match `robi` by its frame.
            final confidence = take == 1
                ? _confidence(candidate, alias)
                : _joinedConfidence(parts, alias);
            if (confidence >= confidenceThreshold &&
                (best == null || confidence > best.confidence)) {
              best = WakeWordMatch(alias: alias, confidence: confidence);
            }
          }
        }
      }
    }
    return best;
  }

  /// The wake-word PREFIX of [transcript], or null when the transcript
  /// does not start with one. The walk mirrors [match]: leading fillers
  /// (`hey`, `okay`, ...) are skipped, then 1-3 tokens are scored against
  /// every alias with the same confidence rules. The returned
  /// [WakeWordPrefix.tokensConsumed] counts the fillers, so the caller
  /// strips exactly that many tokens off the front.
  ///
  /// This is what makes the one-shot utterance work — `Hey Robi, turn
  /// on socket two` becomes `turn on socket two` — without changing any
  /// behaviour of [match].
  WakeWordPrefix? matchPrefix(String transcript) {
    final normalised = normalize(transcript);
    if (normalised.isEmpty) return null;
    final tokens = normalised.split(' ');

    var start = 0;
    while (start < tokens.length && fillers.contains(tokens[start])) {
      start++;
    }
    if (start >= tokens.length) return null;

    final maxTake = math.min(
        math.max(2, _maxAliasTokens), tokens.length - start);
    WakeWordPrefix? best;
    for (var take = 1; take <= maxTake; take++) {
      final parts = tokens.sublist(start, start + take);
      final candidate = parts.join(' ');
      for (final phrase in _aliases.keys) {
        for (final alias in _aliases[phrase]!) {
          final confidence = take == 1
              ? _confidence(candidate, alias)
              : _joinedConfidence(parts, alias);
          if (confidence >= confidenceThreshold &&
              (best == null || confidence > best.confidence)) {
            best = WakeWordPrefix(
              alias: alias,
              confidence: confidence,
              tokensConsumed: start + take,
            );
          }
        }
      }
    }
    return best;
  }

  double _joinedConfidence(List<String> parts, String alias) {
    final joined = parts.join();
    final aliasJoined = alias.replaceAll(' ', '');
    if (joined == aliasJoined) return 1.0;
    if (parts.join(' ') == alias) return 1.0;
    return 0;
  }

  double _confidence(String candidate, String alias) {
    final c = candidate.replaceAll(' ', '');
    final a = alias.replaceAll(' ', '');
    if (c == a) return 1.0;

    // One substitution / insertion / deletion: the recogniser's usual slip.
    if (c.length >= 4 && a.length >= 4) {
      if (_levenshtein(c, a) <= maxEditDistance) return 0.9;
    }

    // Same consonant frame, one edit apart. This is what makes `rowbee`
    // (R-W-B) and `robi` (R-B) the same word: strip the vowels, compare.
    // The length floor keeps two-letter function words (`is`, `to`, `on`)
    // out: their frame is one consonant, which is not a wake word.
    final cs = _consonants(c);
    final as = _consonants(a);
    if (c.length >= 3 && as.length >= 2 && cs.isNotEmpty &&
        _levenshtein(cs, as) <= 1) {
      return 0.8;
    }
    return 0;
  }

  static String _consonants(String s) => s.replaceAll(RegExp(r'[aeiouy]'), '');

  static int _levenshtein(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var previous = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      var current = <int>[i];
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        current.add(math.min(
          math.min(current[j - 1] + 1, previous[j] + 1),
          previous[j - 1] + cost,
        ));
      }
      previous = current;
    }
    return previous[b.length];
  }
}
