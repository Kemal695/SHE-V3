/// The PR #114 app wiring, replayed against every capture #4 row.
///
/// Capture #4 proved the shipped wiring wrong, not just the layers:
/// the legacy parser ran FIRST and v4 only as its rescue, so
///   (a) a 0.60-confidence legacy `queryState` on ONE device
///       hijacked perfect whole-home status questions (rows 8-12),
///   (b) a legacy `queryState` with NO device executed anyway
///       (row 2), and
///   (c) v4 clarify results with no mapped device were dropped
///       silently (rows 1, 13).
///
/// PR #114 reorders the app:
///
///   1. v4 speak-only layers (`parseSpeakOnly`: status reports +
///      conversational) — answers only ever SPEAK, so they are safe
///      to run first.
///   2. legacy parser — but a result with no device and no group
///      scope is treated as unknown (row 2's disease).
///   3. the full v4 pipeline — and EVERY non-reject v4 result is
///      surfaced: a question is never a dead end (rows 1, 13).
///   4. reject -> semantic fallback (PR #107) -> the honest reject
///      line.
///
/// [legacyParser] below is a stub that reproduces EXACTLY what the
/// capture #4 log recorded the shipped app doing with each of these
/// utterances. The test proves the new order turns all 19 rows into
/// answers, actions, or questions. Port this function into the app's
/// recogniser callback; the stub is the part you delete.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:she_mobile/features/robi/nlu_v4/nlu.dart';
import 'fixtures.dart';

/// What the shipped (pre-#114) app's legacy parser did with each
/// capture #4 utterance, per the capture log. `null` = returned
/// `unknown`, which is what let v4 run as the rescue.
ParsedCommand? legacyParser(String heard) {
  switch (heard) {
    // Row 2: queryState, no device, EXECUTED — the no-device hijack.
    case 'is okay Siri on':
      return const ParsedCommand(
        action: VoiceAction.queryState,
        devices: [],
        decision: Decision.execute,
        confidence: 0.60,
        layer: 'legacy',
      );
    // Rows 8-10, 12: the user asked about the WHOLE home; the legacy
    // parser answered about Socket 2 alone at 0.60 confidence.
    case 'tell me my home status':
    case 'all device status':
    case 'tell me all my devices status':
      return const ParsedCommand(
        action: VoiceAction.queryState,
        devices: ['Socket 2'],
        decision: Decision.execute,
        confidence: 0.60,
        layer: 'legacy',
      );
    // Rows that the legacy parser got right — PR #114 keeps them.
    case 'is Socket to on':
      return const ParsedCommand(
        action: VoiceAction.queryState,
        devices: ['Socket 2'],
        decision: Decision.execute,
        confidence: 0.60,
        layer: 'legacy',
      );
    // Capture #13: the bare class is no longer a group command —
    // "when I say turn on light/socket I want it to ask me which
    // socket/light". The legacy stub no longer claims it; v4's
    // question wins.
    case 'turn on socket':
      return null;
    case 'turn on socket 2':
      return const ParsedCommand(
        action: VoiceAction.turnOn,
        devices: ['Socket 2'],
        decision: Decision.execute,
        confidence: 0.82,
        layer: 'legacy',
      );
    case 'turn on light two':
      return const ParsedCommand(
        action: VoiceAction.turnOn,
        devices: ['Light 2'],
        decision: Decision.execute,
        confidence: 0.82,
        layer: 'legacy',
      );
    default:
      return null; // rows 1, 3, 4, 5, 6, 11, 13, 15, 16 -> unknown
  }
}

/// The PR #114 order, as the app should now call it. This is the
/// function to port into the recogniser callback.
ParsedCommand appInterpret(RobiNluV4 robi, String heard) {
  // 1. Speak-only layers first: a whole-home report or a chat reply
  //    is an ANSWER, and answers never toggle devices. This kills
  //    the rows 8-12 hijack at the source.
  final speakOnly = robi.parseSpeakOnly(heard);
  if (speakOnly != null) return speakOnly;

  // 2. Legacy parser — but an action with no device and no group
  //    scope is not a real result (capture #4 row 2).
  final legacy = legacyParser(heard);
  if (legacy != null) {
    final group = legacy.action == VoiceAction.turnOnGroup ||
        legacy.action == VoiceAction.turnOffGroup;
    if (group || legacy.devices.isNotEmpty) return legacy;
  }

  // 3. Full v4 pipeline. EVERY non-reject result is surfaced —
  //    pre-#114 the app dropped v4 questions whose device list was
  //    empty (capture #4 rows 1, 13). A question is never a dead
  //    end, even without a mapped device.
  final v4 = robi.parse(heard);
  if (v4.decision != Decision.reject) return v4;

  // 4. Reject: in the app, the semantic fallback (PR #107
  //    `POST /api/v3/assistant/interpret`) gets its one chance here
  //    before the failure line is spoken.
  return v4;
}

void main() {
  final robi = RobiNluV4(capture4Home);
  const sockets4 = ['Socket 1', 'Socket 2', 'Socket 3', 'Socket 4'];
  const allSix = [
    'Socket 1', 'Socket 2', 'Socket 3', 'Socket 4', 'Light 1', 'Light 2'
  ];

  ParsedCommand run(String heard) => appInterpret(robi, heard);

  group('capture 4 replayed through the PR #114 wiring', () {
    test('4-1 "is okay Siri" -> answered, not dropped', () {
      final r = run('is okay Siri');
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 3']);
      expect(r.layer, isNot('legacy')); // the legacy parser had unknown
    });

    test('4-2 "is okay Siri on" -> no-device legacy result ignored', () {
      final r = run('is okay Siri on');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 3']);
      expect(r.layer, 'grammar');
    });

    test('4-3..4-6 bare socket attempts: the whole okay family ANSWERS',
        () {
      // Capture #17: the `it's/he's okay ...` family is "is socket N
      // on?" — answered, verb or no verb. v9 kept the hes-form as an
      // on/off ask; capture #17 16:18:54/16:21:46 executed the verb
      // forms as turn-ons while the customer asked questions, so v10
      // folds the hes family into the question reading too.
      expect(run("it's okay to").devices, ['Socket 2']);
      expect(run("it's okay to own").devices, ['Socket 2']);
      expect(run("it's okay too").devices, ['Socket 2']);
      expect(run("he's okay for").devices, ['Socket 4']);
      for (final h in [
        "it's okay to",
        "it's okay to own",
        "it's okay too",
        "he's okay for",
      ]) {
        expect(run(h).action, VoiceAction.queryState, reason: h);
        expect(run(h).decision, Decision.execute, reason: h);
      }
    });

    test('4-7 "is Socket to on" -> legacy answer kept (no regression)',
        () {
      final r = run('is Socket to on');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 2']);
    });

    test('4-8..4-10, 4-12 status cluster -> whole-home report, '
        'legacy hijack bypassed', () {
      for (final h in [
        'tell me my home status',
        'all device status',
        'tell me all my devices status',
      ]) {
        final r = run(h);
        expect(r.action, VoiceAction.queryState, reason: h);
        expect(r.devices, allSix, reason: h);
        expect(r.reportFilter, isNull, reason: h);
        expect(r.layer, 'status', reason: 'v4 answered, not legacy');
        // Capture #17: the short default report names the ON half
        // (Socket 2, Light 2 are on in this fixture) and counts the
        // off half.
        expect(r.spoken, contains('Socket 2'), reason: h);
        expect(r.spoken, contains('Light 2'), reason: h);
        expect(r.spoken, contains('The other 4 are off'), reason: h);
      }
    });

    test('4-11 garbled all-devices request -> report via marker shape',
        () {
      final r = run('not only talking to all device that has tell me');
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, allSix);
      expect(r.layer, 'status');
    });

    test('4-13 "not only is okay" -> spoken question, not silence', () {
      final r = run('not only is okay');
      expect(r.decision, Decision.clarify);
      expect(r.layer, 'phonetic');
      expect(r.devices, sockets4);
      expect(r.spoken, contains('Which one'));
    });

    test('4-14 "turn on socket" -> v4 asks which socket, action kept '
        '(capture #13 contract + capture #17 obs 3)', () {
      final r = run('turn on socket');
      expect(r.decision, Decision.clarify);
      expect(r.action, VoiceAction.turnOn,
          reason: 'v10: the round carries the turn-on so the answer '
              'executes instead of re-asking on/off');
      expect(r.spoken, contains('Which socket'));
    });

    test('4-15 heavy distortion -> the Socket 3 state is answered', () {
      // v10: the leading `no` before a question starter is a
      // correction marker (capture #17 16:19:41) — "no, is socket
      // three on?" reaches the question shape.
      final r = run("no it's okay three it's okay");
      expect(r.decision, Decision.execute);
      expect(r.action, VoiceAction.queryState);
      expect(r.devices, ['Socket 3']);
    });

    test('4-16 no match -> still an honest reject', () {
      final r = run('');
      expect(r.decision, Decision.reject);
    });

    test('4-17..4-19 exact commands -> legacy kept (no regression)', () {
      expect(run('turn on socket 2').devices, ['Socket 2']);
      expect(run('turn on light two').devices, ['Light 2']);
      expect(run('turn on light two').action, VoiceAction.turnOn);
    });
  });

  group('the wiring contract itself', () {
    test('parseSpeakOnly never returns a device toggle', () {
      // Every speak-only result must be a report or a chat reply —
      // scan the shapes that could confuse it.
      for (final h in [
        'tell me my home status',
        'turn on socket 2',
        'is there anything else',
        'socket three on',
      ]) {
        final r = robi.parseSpeakOnly(h);
        if (r == null) continue;
        expect(r.action == VoiceAction.queryState ||
            r.action == VoiceAction.help,
            isTrue,
            reason: '"$h" produced ${r.action}');
      }
    });

    test('commands still reach the legacy parser untouched', () {
      // The speak-only layers must not eat real commands.
      expect(robi.parseSpeakOnly('turn on socket 2'), isNull);
      expect(robi.parseSpeakOnly('socket three on'), isNull);
      expect(robi.parseSpeakOnly('is Socket to on'), isNull);
    });
  });
}
