import 'package:she_mobile/features/robi/siri/persona.dart';
import 'package:flutter_test/flutter_test.dart';

/// The persona: varied lines, never the same line twice in a row,
/// reproducible with a seed.
void main() {
  final pools = RobiPersona().pools;

  test('every intent has a pool of at least three lines', () {
    for (final entry in pools.entries) {
      expect(entry.value.length, greaterThanOrEqualTo(3),
          reason: '${entry.key} pool too small');
    }
  });

  test('every pool line is non-empty and unique in its pool', () {
    for (final pool in pools.values) {
      expect(pool.toSet().length, pool.length,
          reason: 'a pool repeats a line');
      for (final line in pool) {
        expect(line.trim(), isNotEmpty);
      }
    }
  });

  test('the same seed on fresh instances picks the same line', () {
    final a = RobiPersona(randomSeed: 1).line(PersonaIntent.joke, seed: 2);
    final b = RobiPersona(randomSeed: 1).line(PersonaIntent.joke, seed: 2);
    expect(a, b);
  });

  test('never the same line twice in a row (forced same seed)', () {
    final p = RobiPersona();
    final first = p.line(PersonaIntent.joke, seed: 0);
    final second = p.line(PersonaIntent.joke, seed: 0);
    expect(second, isNot(first));
  });

  test('never the same line twice in a row across a long run', () {
    final p = RobiPersona(randomSeed: 99);
    String? last;
    for (var i = 0; i < 25; i++) {
      final line = p.line(PersonaIntent.yesPrompt, seed: i);
      expect(line, isNot(last));
      last = line;
    }
  });

  test('random run cycles through the whole pool', () {
    final p = RobiPersona();
    final seen = <String>{};
    for (var i = 0; i < 60; i++) {
      seen.add(p.line(PersonaIntent.goodbye));
    }
    expect(seen.length, pools[PersonaIntent.goodbye]!.length);
  });

  test('good night never promises to switch anything', () {
    // A greeting must not mass-toggle devices — the lines may only
    // speak. This pins the safety rule.
    for (final line in pools[PersonaIntent.goodNight]!) {
      expect(line.toLowerCase(), isNot(contains('turn')));
      expect(line.toLowerCase(), isNot(contains('off')));
      expect(line.toLowerCase(), isNot(contains('switch')));
    }
  });
}
