import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/wake/wake_word.dart';

void main() {
  final matcher = WakeWordMatcher();

  group('the wake word at the start of an utterance', () {
    test('accepts the exact word', () {
      final m = matcher.match('robi');
      expect(m, isNotNull);
      expect(m!.alias, 'robi');
      expect(m.confidence, 1.0);
    });

    test('accepts the accent variants the recogniser produces', () {
      for (final heard in [
        'Robie!',
        'roby',
        'robby',
        'ruby',
        'rowbee',
        'row bee',
        'rob',
      ]) {
        expect(
          matcher.match(heard),
          isNotNull,
          reason: '"$heard" should be accepted as the wake word',
        );
      }
    });

    test('accepts a filler in front of it', () {
      expect(matcher.match('hey robi'), isNotNull);
      expect(matcher.match('okay Robi'), isNotNull);
    });

    test('accepts the wake word glued to a command', () {
      // One utterance, wake word first: the headless path sees this.
      final m = matcher.match('Robi, turn on the light');
      expect(m, isNotNull);
      expect(m!.alias, 'robi');
    });

    test('is case and punctuation blind', () {
      expect(matcher.match('  ROBI!!  '), isNotNull);
      expect(matcher.match("Robi's here"), isNotNull);
    });
  });

  group('what must never be a wake', () {
    test('a command that merely contains the name', () {
      expect(matcher.match('turn on robi'), isNull);
      expect(matcher.match('is robi on'), isNull);
      expect(matcher.match('turn on the robi light'), isNull);
    });

    test('bare fillers and one-word commands', () {
      for (final heard in ['okay', 'hey', 'please', 'on', 'off', 'turn']) {
        expect(matcher.match(heard), isNull, reason: '"$heard"');
      }
    });

    test('another assistant name', () {
      expect(matcher.match('hey siri'), isNull);
      expect(matcher.match('okay google'), isNull);
    });

    test('device speech the captures actually produced', () {
      for (final heard in [
        'socket two',
        'so get three',
        "it's okay to",
        'turn on socket seven',
        'tell me my home status',
        'ISO 5 device on',
      ]) {
        expect(
          matcher.match(heard),
          isNull,
          reason: '"$heard" must not wake the assistant',
        );
      }
    });

    test('empty and punctuation-only input', () {
      expect(matcher.match(''), isNull);
      expect(matcher.match('!!!'), isNull);
    });
  });

  group('the optional anywhere-probe', () {
    test('finds the word later in a short window when allowed', () {
      expect(matcher.match('is robi there', requireAtStart: false), isNotNull);
    });

    test('still refuses a command that does not contain the word', () {
      expect(matcher.match('turn on socket two', requireAtStart: false), isNull);
    });
  });

  group('confidence ladder', () {
    test('exact beats one edit beats the consonant frame', () {
      expect(matcher.match('robi')!.confidence, 1.0);
      // `robe` is one edit from `robi` and is not in the alias list.
      expect(matcher.match('robe')!.confidence, 0.9);
      // `row` alone is only the same consonant frame as `robi`.
      expect(matcher.match('row')!.confidence, 0.8);
    });

    test('a threshold above the frame rejects the weak match', () {
      final strict = WakeWordMatcher(confidenceThreshold: 0.85);
      expect(strict.match('row'), isNull);
      expect(strict.match('robi'), isNotNull);
    });
  });
}
