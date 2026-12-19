import 'package:she_mobile/features/robi/wake/wake_word.dart';
import 'package:flutter_test/flutter_test.dart';

/// `matchPrefix` — the additive API that lets the Siri layer strip a
/// leading wake word from a one-shot utterance
/// (`Hey Robi, turn on socket two`). Every rule here mirrors the
/// existing `match` behaviour; these tests pin the token accounting.
void main() {
  final m = WakeWordMatcher();

  group('one-shot prefixes', () {
    test('`hey robi turn on socket two` consumes hey+robi', () {
      final p = m.matchPrefix('hey robi turn on socket two');
      expect(p, isNotNull);
      expect(p!.alias, 'robi');
      expect(p.confidence, 1.0);
      expect(p.tokensConsumed, 2);
    });

    test('`robi what is on` consumes just the name', () {
      final p = m.matchPrefix('robi what is on');
      expect(p!.tokensConsumed, 1);
    });

    test('accent alias `hey ruby ...` consumes hey+ruby', () {
      final p = m.matchPrefix('hey ruby turn off the bedroom light');
      expect(p, isNotNull);
      expect(p!.alias, 'ruby');
      expect(p.tokensConsumed, 2);
    });

    test('joined alias `row bee what is on` consumes both words', () {
      final p = m.matchPrefix('row bee what is on');
      expect(p, isNotNull);
      // The joined form (1.0) must beat the single-word consonant-frame
      // match on `row` (0.8) — otherwise `bee` would be stranded.
      expect(p!.confidence, 1.0);
      expect(p.tokensConsumed, 2);
    });

    test('punctuation around the name is tolerated', () {
      final p = m.matchPrefix('Hey Robi, turn on socket two');
      expect(p, isNotNull);
      expect(p!.tokensConsumed, 2);
    });

    test('stacked fillers all count', () {
      final p = m.matchPrefix('hey hey robi on');
      expect(p!.tokensConsumed, 3);
    });
  });

  group('non-wake utterances return null', () {
    test('a plain command has no prefix', () {
      expect(m.matchPrefix('turn on socket two'), isNull);
    });

    test('fillers with no wake word', () {
      expect(m.matchPrefix('hey'), isNull);
      expect(m.matchPrefix('hey hello'), isNull);
    });

    test('a sentence about something else', () {
      expect(m.matchPrefix('the cat sat on the mat'), isNull);
    });

    test('empty', () {
      expect(m.matchPrefix(''), isNull);
      expect(m.matchPrefix('   '), isNull);
    });
  });

  group('match() behaviour is unchanged (regression)', () {
    test('the exact forms still match', () {
      expect(m.match('hey robi')!.confidence, 1.0);
      expect(m.match('rowbee')!.confidence, 1.0);
      expect(m.match('ruby turn on the light'), isNotNull);
    });

    test('a command does not match', () {
      expect(m.match('turn on socket two'), isNull);
    });
  });
}
