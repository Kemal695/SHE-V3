// =============================================================================
// SHE V3 — Bias phrase selection tests
// =============================================================================
// Capture #18 post-mortem: the v10 48-phrase question-first list STILL
// produced a clean "is socket N on" ZERO times in 30 sessions, and bare
// round answers (`on`/`off`) came back as `84` or nothing. c18 (PORT-SPEC
// §15) generates the CONVERSATION list via `biasPhrasesFor`: short answers,
// class rounds, group answers, status requests, plus every command/question/
// bare-name form of every device. These tests pin that contract.
// =============================================================================

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/data/bias_phrases.dart';

void main() {
  tearDown(_resetVocabulary);

  group('cold start (no context loaded yet)', () {
    test('covers the firmware defaults with questions and short answers', () {
      final p = biasPhrases();
      expect(p, containsAll(<String>[
        'on', 'off', 'status',
        'is socket two on',
        'is light five on',
        'turn on socket two',
        'update my home status',
      ]));
    });

    test('is comfortably larger than the deployed 48', () {
      expect(biasPhrases().length, greaterThan(150));
    });
  });

  group('with the home\'s own names loaded', () {
    test('the short round answers survive — the capture failure', () {
      setBiasDeviceNames([
        'Socket 1', 'Socket 2', 'Socket 3', 'Socket 4', 'Socket 5',
        'Bedroom light', 'Kitchen Socket', 'Living Room',
      ]);
      addBiasPhrases([
        'Socket 1', 'Socket 2', 'Socket 3', 'Socket 4', 'Socket 5',
        'Bedroom light', 'Kitchen Socket', 'Living Room', 'good night',
        'Morning Routine',
      ]);
      final p = biasPhrases();
      expect(p, containsAll(<String>[
        'on', 'off', 'status', 'turn on', 'turn off',
        'is socket three on',
        'is bedroom light on',
        'turn on socket three',
        'socket three',
        'update my home status',
      ]));
      expect(p.length, greaterThan(150));
    });

    test('names are lower-cased, so case variants do not duplicate', () {
      setBiasDeviceNames(['Bedroom Light']);
      addBiasPhrases(['Bedroom Light', 'bedroom light']);
      final p = biasPhrases();
      expect(p.where((s) => s == 'is bedroom light on').length, 1);
    });

    test('group/scene vocabulary is appended', () {
      setBiasDeviceNames(['Socket 3']);
      addBiasPhrases(['Morning Routine', 'Living Room']);
      final p = biasPhrases();
      expect(p, containsAll(<String>['morning routine', 'living room']));
    });
  });
}

/// The bias vocabulary is process-global state in the app (the context loader
/// refreshes it); tests must start clean.
void _resetVocabulary() {
  clearBiasPhrases();
}
