/// Conversational fallback tests (capture #3 row 17) and the safety
/// guards that keep the fallback from eating real commands.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/conversational.dart';

void main() {
  test('"is there anything else" -> capabilities answer (row 3-17)', () {
    final r = parseConversational('is there anything else');
    expect(r, isNotNull);
    expect(r!.decision, Decision.respond);
    expect(r.action, VoiceAction.help);
    expect(r.spoken, contains('status'));
  });

  test('"what else can you do"', () {
    final r = parseConversational('what else can you do');
    expect(r, isNotNull);
    expect(r!.decision, Decision.respond);
  });

  test('"help"', () {
    expect(parseConversational('help')!.decision, Decision.respond);
  });

  test('"thank you" -> spoken acknowledgement', () {
    final r = parseConversational('thank you');
    expect(r!.decision, Decision.respond);
    expect(r.spoken, contains('welcome'));
  });

  test('"hi" greets', () {
    expect(parseConversational('hi')!.decision, Decision.respond);
  });

  test('guard: long utterances are never conversational', () {
    expect(
        parseConversational('hi there could you maybe turn on the '
            'bedroom light for me please'),
        isNull);
  });

  test('guard: a device command is never conversational', () {
    expect(parseConversational('okay five'), isNull);
    expect(parseConversational('socket three'), isNull);
  });
}
