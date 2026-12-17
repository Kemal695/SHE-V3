/// Unit tests for the phonetic building blocks.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/phonetics.dart';

void main() {
  group('phoneticKey — consonant skeletons', () {
    test('device words', () {
      expect(phoneticKey('socket'), 'skt');
      expect(phoneticKey('sockets'), 'skts');
      expect(phoneticKey('soket'), 'skt'); // the customer's typo
      expect(phoneticKey('tv'), 'tf'); // v merges into f
      expect(phoneticKey('bedroom'), 'ptrm'); // b->p, d->t merges
      expect(phoneticKey('light'), 'lt');
    });

    test('the captured mishearings all carry the skt skeleton', () {
      // "it's okay" -> ts + k
      expect(phoneticKey("it's") + phoneticKey('okay'), 'tsk');
      expect(phoneticKey('so') + phoneticKey('get'), 'skt');
      expect(phoneticKey('also') + phoneticKey('get'), 'lskt');
      expect(phoneticKey('also') + phoneticKey('cat'), 'lskt');
      expect(phoneticKey('he\'s') + phoneticKey('okay'), 'sk');
    });
  });

  group('subsequenceCoverage', () {
    test('full coverage', () {
      expect(subsequenceCoverage('skt', 'lskt'), 1.0);
      expect(subsequenceCoverage('skt', 'sktst'), 1.0);
      expect(subsequenceCoverage('skt', 'sk'), 2 / 3);
      // in-order only: a skeleton missing its S never partially matches
      expect(subsequenceCoverage('skt', 'kt'), 0.0);
      expect(subsequenceCoverage('skt', 'xyz'), 0.0);
    });

    test('order matters', () {
      // k before s never rescues a reversed skeleton
      expect(subsequenceCoverage('skt', 'tks'), 1 / 3);
    });
  });

  group('number confusions are evidence-based only', () {
    test('captured confusions', () {
      expect(numberFor('to'), 2);
      expect(numberFor('too'), 2);
      expect(numberFor('sweet'), 3, reason: 'capture 3-7');
      expect(numberFor('siri'), 3, reason: 'capture 4-1/4-2 — this '
          'speaker\'s "three": Amharic has no /th/');
      expect(numberFor('for'), 4, reason: 'capture 4-6, "socket four" '
          'heard as "he\'s okay for"');
    });

    test('standard words', () {
      expect(numberFor('three'), 3);
      expect(numberFor('5'), 5);
      expect(numberFor('5:00'), 5);
    });

    test('speculative confusions are NOT in the map', () {
      expect(numberFor('free'), isNull);
      expect(numberFor('tree'), isNull,
          reason: 'never captured — that is the semantic fallback\'s '
              'job, not a deterministic alias');
    });
  });
}
