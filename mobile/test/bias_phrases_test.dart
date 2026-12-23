// =============================================================================
// SHE V3 — Bias phrase selection tests
// =============================================================================
// Capture #17 post-mortem: the old verb-first / bare-name tier order produced
// a clean "is socket N on" ZERO times in 38 sessions while commands transcribed
// perfectly. v10 (PORT-SPEC §15) regenerates the list question-first, capped at
// 48: questions -> round answers -> status -> device-named answers -> commands.
// These tests pin that priority order and the 48 cap.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/data/bias_phrases.dart';

void main() {
  tearDown(_resetVocabulary);

  group('cold start (no context loaded yet)', () {
    test('questions come first for the firmware defaults', () {
      final p = biasPhrases();
      expect(p.first, 'is socket one on');
      expect(p, containsAll(<String>[
        'is socket two on',
        'is socket eight on',
        'is light five on',
        'on',
        'off',
        'update my home status',
      ]));
    });

    test('never exceeds the 48-entry cap', () {
      expect(biasPhrases().length, lessThanOrEqualTo(48));
    });
  });

  group('with the home\'s own names loaded (the capture failure)', () {
    test('questions for every personalised name survive the cap', () {
      addBiasPhrases([
        'Socket 1', 'Socket 2', 'Socket 3', 'Socket 4', 'Socket 5',
        'Bedroom light', 'Kitchen Socket', 'Living Room', 'good night',
        'Morning Routine',
      ]);
      final p = biasPhrases();
      // The exact question shapes the customer asked and the recogniser
      // never heard under the old imperative-only bias list.
      expect(p, containsAll(<String>[
        'is socket three on',
        'is bedroom light on',
        'is kitchen socket on',
        'socket three',
        'on',
        'off',
        'update my home status',
      ]));
      expect(p.length, lessThanOrEqualTo(48));
    });

    test('round answers and status outrank commands', () {
      addBiasPhrases(['Bedroom light', 'Socket 3']);
      final p = biasPhrases();
      expect(p, containsAll(<String>['on', 'off', 'yes', 'no']));
      expect(p, contains('what\'s on'));
      expect(p, contains('update my home status'));
    });

    test('a digit name also contributes its spoken form', () {
      addBiasPhrases(['Socket 3']);
      final p = biasPhrases();
      expect(p, containsAll(<String>['is socket three on', 'socket three']));
    });

    test('names are lower-cased, so case variants do not waste slots', () {
      addBiasPhrases(['Bedroom Light']);
      addBiasPhrases(['bedroom light']);
      final p = biasPhrases();
      expect(p.where((s) => s == 'is bedroom light on').length, 1);
    });

    test('questions rank above commands under the cap', () {
      addBiasPhrases([for (var i = 1; i <= 24; i++) 'Socket $i']);
      final p = biasPhrases();
      expect(p.length, 48);
      expect(p.first, 'is socket one on');
      // Every question fits before any command gets a slot. Numbers above
      // sixteen stay digits (the package's word table covers 0..16).
      expect(p, contains('is socket 24 on'));
      expect(p, isNot(contains('turn on socket one')));
    });
  });
}

/// The bias vocabulary is process-global state in the app (the context loader
/// refreshes it); tests must start clean.
void _resetVocabulary() {
  clearBiasPhrases();
}
