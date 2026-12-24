import 'package:she_mobile/features/robi/siri/sound_cues.dart';
import 'package:flutter_test/flutter_test.dart';

/// The sound contract. The enum NAMES are the asset names the app maps
/// to sound files — renaming one breaks the app build, so they are
/// pinned here exactly.
void main() {
  test('the cue names are frozen (they are asset names)', () {
    expect(SiriCue.values.map((c) => c.name), [
      'wakeChime',
      'listenStart',
      'awaitAnswer',
      'listenEnd',
      'sessionEnd',
      'speechCancelled',
      'error',
    ]);
  });

  test('the phase names are frozen (the UI binds to them)', () {
    expect(SiriPhase.values.map((p) => p.name), [
      'idle',
      'waking',
      'listening',
      'speaking',
      'followUp',
    ]);
  });

  test('cue events serialise for the JSONL log', () {
    final e = SiriCueEvent(cue: SiriCue.wakeChime, phase: 'listening');
    expect(e.toJson(), {
      'event': 'siri_cue',
      'cue': 'wakeChime',
      'phase': 'listening',
    });
    expect(e.toString(), 'wakeChime@listening');
  });
}
