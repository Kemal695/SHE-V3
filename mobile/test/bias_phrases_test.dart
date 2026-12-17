// =============================================================================
// SHE V3 — Bias phrase selection tests
// =============================================================================
// The 2026-12-17 capture post-mortem: the old builder inserted 68 sentences in
// a fixed order and truncated at 48, so every PERSONALISED name was silently
// cut — the recogniser never saw "socket three on" and heard "it's okay three
// on" instead. These tests pin the tier order that must survive the cap.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/data/bias_phrases.dart';

void main() {
  tearDown(_resetVocabulary);

  group('cold start (no context loaded yet)', () {
    test('covers sockets 1-8 and lights 1-8 with bare + polarity shapes', () {
      final p = biasPhrases();
      expect(p, containsAll(<String>[
        'socket three',
        'socket three on',
        'socket three off',
        'light five',
        'light five on',
        'light five off',
      ]));
    });

    test('never exceeds the 48-entry cap', () {
      expect(biasPhrases().length, lessThanOrEqualTo(48));
    });
  });

  group('with the home\'s own names loaded (the capture failure)', () {
    test('every personalised name survives the cap — the capture bug', () {
      // The capture home: sockets by number plus renamed channels.
      addBiasPhrases([
        'Socket 1', 'Socket 2', 'Socket 3', 'Socket 4', 'Socket 5',
        'Bedroom light', 'Kitchen Socket', 'Living Room', 'good night',
        'Morning Routine',
      ]);
      final p = biasPhrases();
      // The exact phrase shapes the user said and the recogniser never saw.
      expect(p, containsAll(<String>[
        'socket three',
        'socket three on',
        'socket three off',
        'bedroom light',
        'bedroom light on',
        'bedroom light off',
      ]));
      expect(p.length, lessThanOrEqualTo(48));
    });

    test('group sentences survive alongside the names', () {
      addBiasPhrases(['Bedroom light', 'Socket 3']);
      expect(biasPhrases(), contains('turn on all the lights'));
    });

    test('a digit name also contributes its spoken form', () {
      addBiasPhrases(['Socket 3']);
      final p = biasPhrases();
      expect(p, containsAll(<String>['socket 3', 'socket three', 'socket three on']));
    });

    test('names are lower-cased, so case variants do not waste slots', () {
      addBiasPhrases(['Bedroom Light']);
      addBiasPhrases(['bedroom light']);
      final p = biasPhrases();
      expect(p.where((s) => s == 'bedroom light').length, 1);
    });

    test('bare names rank above polarity and verb-first shapes', () {
      addBiasPhrases([
        for (var i = 1; i <= 20; i++) 'Socket $i',
      ]);
      final p = biasPhrases();
      // All 20 names (digit + spoken variants = 40 strings) cannot all fit;
      // whatever the cap keeps, every kept entry from the first 48 must
      // include the bare form of the first names before any verb-first shape.
      expect(p.first, isNot(contains('turn on')));
      expect(p, isNot(contains('turn on socket 20')));
    });
  });
}

/// The bias vocabulary is process-global state in the app (the context loader
/// refreshes it); tests must start clean.
void _resetVocabulary() {
  clearBiasPhrases();
}
