/// The semantic-fallback seam: the reject branch is the ONLY place
/// the LLM path may run, and when it answers, the result is tagged
/// `semantic` so trials measure that layer separately too.
library;
import '../nlu_v4/fixtures.dart';

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';

void main() {
  test('deterministic layers get first claim on a command', () async {
    var fallbackCalls = 0;
    final robi = RobiNluV4(capture3Home,
        onUnknown: (heard) async {
      fallbackCalls++;
      return null;
    });
    final r = await robi.parseWithFallback('turn on socket three');
    expect(r.decision, Decision.execute);
    expect(r.layer, 'grammar');
    expect(fallbackCalls, 0,
        reason: 'the LLM must never see an utterance the '
            'deterministic core already handled');
  });

  test('the reject branch calls the fallback exactly once', () async {
    final heard = <String>[];
    final robi = RobiNluV4(capture3Home, onUnknown: (h) async {
      heard.add(h);
      return null; // fallback also fails -> honest reject
    });
    final r = await robi.parseWithFallback('put the kettle on');
    expect(heard, ['put the kettle on']);
    expect(r.decision, Decision.reject);
  });

  test('a fallback answer is tagged semantic, not grammar', () async {
    final robi = RobiNluV4(capture3Home, onUnknown: (h) async {
      return const ParsedCommand(
        action: VoiceAction.setBrightness,
        devices: ['Bedroom light'],
        decision: Decision.execute,
        confidence: 0.7,
        layer: 'semantic',
      );
    });
    final r = await robi.parseWithFallback('make it darker in here');
    expect(r.decision, Decision.execute);
    expect(r.action, VoiceAction.setBrightness);
    expect(r.devices, ['Bedroom light']);
    expect(r.layer, 'semantic');
  });
}
