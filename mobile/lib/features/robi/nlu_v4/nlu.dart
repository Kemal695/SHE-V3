/// The NLU v4 pipeline.
///
///   1. normalise (fillers, PR #112 alias families)   grammar.dart
///   2. exact grammar shapes                           grammar.dart
///   3. whole-home status reports                      status_report.dart
///   4. conversational (short utterances only)         conversational.dart
///   5. phonetic device rescue                          phonetics.dart
///      strong sound match  -> shape logic re-runs on the canonical name
///      near miss            -> "Did you mean ...?" question
///      instance not in home-> "I don't have a Socket 5. I have ..." question
///   6. reject — and HERE the app should call the
///      semantic fallback (`POST /api/v3/assistant/interpret`,
///      built in PR #107, still behind SHE_ASSISTANT_LLM_API_KEY)
///      before ever speaking the failure line.
///
/// Order matters: every deterministic layer gets its chance before
/// anything statistical, and the reject branch is the only place a
/// network call belongs. The hook is [RobiNluV4.onUnknown] — inject
/// the app's fallback client there; the tests inject a stub to prove
/// the seam works.
///
/// PR #114 adds [RobiNluV4.parseSpeakOnly]: the app calls the
/// speak-only layers (3-4) BEFORE the legacy parser, then this full
/// pipeline as the legacy parser's rescue. See PORT-SPEC §4 —
/// capture #4 proved the opposite order lets a 0.60 legacy
/// `queryState` hijack a perfect whole-home status question.
library;

import 'model.dart';
import 'grammar.dart';
import 'status_report.dart' as status;
import 'conversational.dart' as chat;
import 'phonetics.dart';

typedef SemanticFallback = Future<ParsedCommand?> Function(String heard);

class RobiNluV4 {
  final List<Device> home;
  final SemanticFallback? onUnknown;

  RobiNluV4(this.home, {this.onUnknown});

  /// The PR #114 app wiring, step 1: the speak-only layers —
  /// whole-home status reports and conversational replies. The app
  /// calls this BEFORE the legacy parser, so `tell me my home
  /// status` is answered as a whole-home report and never hijacked
  /// by the legacy parser's low-confidence single-device `queryState`
  /// (capture #4 rows 8-12: `queryState Socket 2` at 0.60 when the
  /// user asked about every device). Both layers only ever SPEAK —
  /// no path here toggles a device — which is what makes running
  /// them first safe. Returns null when neither layer matches; the
  /// caller then runs the legacy parser, with the full v4 pipeline
  /// ([parse]) as its rescue.
  ParsedCommand? parseSpeakOnly(String utterance) {
    final report = status.parseStatusReport(utterance, home);
    if (report != null) return report;
    return chat.parseConversational(utterance);
  }

  /// Synchronous parse of one recogniser transcript.
  ParsedCommand parse(String utterance) {
    if (utterance.trim().isEmpty) {
      return ParsedCommand.reject(utterance);
    }

    // 1-2. normalisation + exact grammar
    final tokens = normalise(utterance);
    if (tokens.isNotEmpty) {
      final r = parseShapes(home, tokens);
      if (r.decision != Decision.reject) return r;
    }

    // 3. whole-home status reports
    final report = status.parseStatusReport(utterance, home);
    if (report != null) return report;

    // 4. conversational fallback (guarded to short utterances)
    final chatResult = chat.parseConversational(utterance);
    if (chatResult != null) return chatResult;

    // 5. phonetic rescue: resolve the device by sound, then re-run
    //    the shape logic with the canonical name injected. Filler
    //    words are KEPT here — `also get` hides the `s` of `socket`
    //    inside the filler `also`.
    final rawTokens = normalise(utterance, stripFillers: false);
    if (rawTokens.isNotEmpty) {
      final m = matchDevices(home, rawTokens);
      if (m != null) {
        if (m.coverage < 0.99) {
          // Near miss: never execute on a 2/3 sound match — ask.
          if (m.device != null) {
            // The class sound was only 2/3 but the number word
            // resolved a real instance (unseen surface forms like
            // `as okay siri`): name THAT device and ask on/off. A
            // question about a real device beats the class
            // question — and executions stay behind full coverage.
            return ParsedCommand(
              action: VoiceAction.unknown,
              devices: [m.device!.name],
              decision: Decision.clarify,
              confidence: 0.60,
              spoken: '${m.device!.name} — on, off, or status?',
              layer: 'phonetic',
              viaPhoneticRescue: true,
            );
          }
          // Class-only near miss: ask — but only for SHORT,
          // command-shaped utterances: a rambling sentence that
          // happens to contain device-like sounds is noise, not a
          // request (`the cat sat on the mat`).
          if (rawTokens.length <= 4) {
            return ParsedCommand(
              action: VoiceAction.unknown,
              devices: m.candidates,
              decision: Decision.clarify,
              confidence: 0.50,
              spoken: _didYouMean(m),
              layer: 'phonetic',
              viaPhoneticRescue: true,
            );
          }
        } else if (m.device != null) {
          // Capture #16 (12:17:29): `it's okay to 7` — the phonetic
          // alias carried its own number (`to` -> two) and the
          // rewrite produced `socket two 7`, so the customer's
          // trailing digit was thrown away and Socket 2 answered for
          // a question about Socket 7. A trailing digit the customer
          // actually SAID is stronger evidence than the number inside
          // a fuzzy alias: if the leftovers name an instance of the
          // same class, that instance wins.
          var replacement = m.device!.nameTokens;
          final leftovers = rawTokens.sublist(m.tokenEnd);
          for (final t in leftovers) {
            final n = numberFor(t) ?? int.tryParse(t);
            if (n == null) continue;
            final cls = replacement.first;
            final hasIt = home.any((d) =>
                d.nameTokens.length == 2 &&
                d.nameTokens.first == cls &&
                int.tryParse(d.nameTokens[1]) == n);
            if (hasIt) {
              replacement = [cls, '$n'];
              break;
            }
          }
          final r = parseShapes(
              home,
              _rewriteWith(
                  rawTokens, replacement, m.tokenStart, m.tokenEnd),
              viaPhonetic: true);
          if (r.decision != Decision.reject) return r;
        } else if (m.instance != null) {
          // The user named a device the home does not have.
          return ParsedCommand(
            action: VoiceAction.unknown,
            devices: const [],
            decision: Decision.clarify,
            confidence: 0.60,
            spoken: "I don't have a ${m.classDisplay} ${m.instance}. "
                "I have ${spokenList(m.candidates)}.",
            layer: 'phonetic',
            viaPhoneticRescue: true,
          );
        } else {
          // Class heard, instance not: e.g. `also get` -> which socket?
          final r = parseShapes(
              home,
              _rewriteWith(
                  rawTokens, [m.classDisplay], m.tokenStart, m.tokenEnd),
              viaPhonetic: true);
          if (r.decision != Decision.reject) return r;
          return ParsedCommand(
            action: VoiceAction.unknown,
            devices: m.candidates,
            decision: Decision.clarify,
            confidence: 0.60,
            spoken: _didYouMean(m),
            layer: 'phonetic',
            viaPhoneticRescue: true,
          );
        }
      }
    }

    // 6. reject — in the app, the semantic fallback goes here.
    return ParsedCommand.reject(utterance);
  }

  /// The async entry point the app actually calls: parse, and on
  /// reject give the semantic fallback its one chance.
  Future<ParsedCommand> parseWithFallback(String utterance) async {
    final direct = parse(utterance);
    if (direct.decision != Decision.reject) return direct;
    if (onUnknown != null) {
      final rescued = await onUnknown!(utterance);
      if (rescued != null && rescued.decision != Decision.reject) {
        return ParsedCommand(
          action: rescued.action,
          devices: rescued.devices,
          decision: rescued.decision,
          confidence: rescued.confidence,
          spoken: rescued.spoken,
          reportFilter: rescued.reportFilter,
          reportCount: rescued.reportCount,
          layer: 'semantic',
        );
      }
    }
    return direct;
  }

  String _didYouMean(DeviceMatch m) => m.candidates.length == 1
      ? 'Did you mean ${m.candidates.first}?'
      : 'Did you mean the ${m.classDisplay}? '
          'Which one — ${spokenList(m.candidates)}?';

  List<String> _rewriteWith(
      List<String> tokens, List<String> replacement, int start, int end) {
    return [
      ...tokens.sublist(0, start),
      ...replacement,
      ...tokens.sublist(end),
    ];
  }
}
