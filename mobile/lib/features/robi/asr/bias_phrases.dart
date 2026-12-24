/// The recogniser bias list — capture #18's ASR contract.
///
/// The deployed app listens with 48 bias phrases, all of them full
/// imperative commands (`turn on socket two`). Capture #18's 30
/// sessions show what that list cannot hear:
///
/// * every question the customer asked — `is socket 2 on` came back
///   as `it's okay to own`, `it's okay for phone`, `it's okay at
///   5:00`, `it's okay too`, `it's okay three`;
/// * every ANSWER to a clarification — the bare `on`/`off` that
///   answers `Socket 4 — on, off, or status?` came back as `84` or
///   nothing at all (18:25:02, 18:24:32);
/// * the bare device names mostly worked (`socket three`, `light
///   five`) because the command forms share their words.
///
/// The conversational flows only complete when the recogniser is
/// biased for the CONVERSATION, not just the command. This module
/// generates that list from the live home: commands, questions,
/// bare device names, class questions, short answers, and the
/// status-report requests. Each phrase is short — one breath —
/// because a bias phrase is also what the customer can SAY without
/// an accent error (the customer's own words, capture #18: "easy
/// control instead of remembering long commands and also reduce
/// accent errors due to long commands").
///
/// Wire it where the app already passes its 48 phrases — the
/// recogniser options or the platform bias extra — and log the
/// count the way the app logs it today:
///
/// ```dart
/// final phrases = biasPhrasesFor(liveDevices);
/// recognizer.startListening(intent..biasHints = phrases);
/// logger.json({'event': 'asr_bias', 'phrases': phrases.length});
/// ```
library;

import '../nlu_v4/model.dart';

/// The fixed phrases every home gets: short answers, class rounds,
/// whole-home status. These are the words the answer round listens
/// for — they are the reason `on` transcribes as `on` and not `own`.
const List<String> fixedBiasPhrases = [
  // The on/off/status answers (capture #18's missing round).
  'on', 'off', 'on please', 'off please', 'turn on', 'turn off',
  'turn it on', 'turn it off', 'switch it on', 'switch it off',
  'status', 'check status', 'what status', 'is it on', 'is it off',
  'status please', 'the status', 'check the status',
  // The class round (`Turn on what?`).
  'lights', 'sockets', 'light', 'socket',
  // The group answers.
  'all', 'all lights', 'all sockets', 'every light', 'every socket',
  'yes', 'no', 'cancel', 'never mind',
  // The whole-home report requests.
  'update my home status', 'what is on', 'whats on', 'what is off',
  'tell me my home status', 'home status', 'device status',
  'turn on all devices', 'turn off all devices', 'turn everything off',
];

/// Bias phrases for one home: the fixed conversational set plus every
/// command, question, and bare-name form of every device.
///
/// For a numbered device `Socket 2` (`nameTokens = ['socket', '2']`):
/// `turn on socket two`, `turn on socket 2`, `turn off socket two`,
/// `socket two on`, `socket two off`, `is socket two on`,
/// `is socket two off`, `socket two status`, `socket two`,
/// `socket 2`. For a named device (`Bedroom light`): the same shapes
/// with the full name. Numbered devices get digit and word forms —
/// the recogniser produces both.
List<String> biasPhrasesFor(List<Device> home) {
  final out = <String>{...fixedBiasPhrases};
  for (final d in home) {
    final tokens = d.nameTokens;
    final isNumbered = tokens.length == 2 && int.tryParse(tokens[1]) != null;
    final wordNumber = isNumbered ? _wordFor(int.parse(tokens[1])) : null;
    final names = isNumbered && wordNumber != null
        ? ['${tokens[0]} ${tokens[1]}', '${tokens[0]} $wordNumber']
        : [d.name.toLowerCase()];
    for (final name in names) {
      out
        ..add('turn on $name')
        ..add('turn off $name')
        ..add('switch on $name')
        ..add('switch off $name')
        ..add('$name on')
        ..add('$name off')
        ..add('is $name on')
        ..add('is $name off')
        ..add('$name status')
        ..add(name);
    }
  }
  return out.toList()..sort();
}

const _words = <int, String>{
  0: 'zero', 1: 'one', 2: 'two', 3: 'three', 4: 'four', 5: 'five',
  6: 'six', 7: 'seven', 8: 'eight', 9: 'nine', 10: 'ten',
  11: 'eleven', 12: 'twelve', 13: 'thirteen', 14: 'fourteen',
  15: 'fifteen', 16: 'sixteen', 17: 'seventeen', 18: 'eighteen',
  19: 'nineteen', 20: 'twenty',
};

String? _wordFor(int n) => _words[n];

/// The v10 question-first 48-phrase generator, kept for the capture #17
/// contract tests (PORT-SPEC §15 v10). The app now uses [biasPhrasesFor]
/// (the c18 conversational list), so this is retained for parity only.
List<String> robiBiasPhrases({
  required List<String> deviceNames,
  int max = 512,
}) {
  final phrases = <String>[];

  void add(String phrase) {
    if (phrases.length < max && !phrases.contains(phrase)) {
      phrases.add(phrase);
    }
  }

  final numbered = <(String, int)>[];
  final wholeNames = <String>[];
  for (final name in deviceNames) {
    final m = RegExp(r'^(.+)\s+(\d+)$').firstMatch(name.trim());
    if (m != null) {
      numbered.add((m.group(1)!.toLowerCase(), int.parse(m.group(2)!)));
    } else {
      wholeNames.add(name.toLowerCase());
    }
  }

  String wordFor(int n) => _words[n] ?? '$n';

  for (final (cls, n) in numbered) {
    add('is $cls ${wordFor(n)} on');
  }
  for (final name in wholeNames) {
    add('is $name on');
  }
  add("what's on");
  add('what is on');
  add('on');
  add('off');
  add('yes');
  add('no');
  add('on please');
  add('off please');
  add('update my home status');
  add('update my device status');
  add('tell me my home status');
  add('which are on');
  add('which are off');
  for (final (cls, n) in numbered) {
    add('$cls ${wordFor(n)}');
  }
  for (final (cls, n) in numbered) {
    add('turn on $cls ${wordFor(n)}');
    add('turn off $cls ${wordFor(n)}');
  }
  final classes = numbered.map(((String, int) t) => t.$1).toSet();
  for (final cls in classes) {
    add('turn on all ${cls}s');
    add('turn off all ${cls}s');
  }
  for (final name in wholeNames) {
    add('turn on $name');
    add('turn off $name');
  }

  // 6. v11 (capture #20's "I can't turn on and off two devices at
  //    once"): same-class pair forms — `socket two and three`,
  //    `light two and four` — because the number words after `and`
  //    are the garble-prone part. Same-class pairs first (the common
  //    ask); a cross-class list leans on the individually biased class
  //    words and numbers.
  for (final cls in classes) {
    final ns = numbered
        .where(((String, int) t) => t.$1 == cls)
        .map(((String, int) t) => t.$2)
        .toList()
      ..sort();
    for (var a = 0; a < ns.length; a++) {
      for (var b = a + 1; b < ns.length && phrases.length < max; b++) {
        add('$cls ${wordFor(ns[a])} and ${wordFor(ns[b])}');
      }
    }
  }
  if (classes.length >= 2) {
    final it = classes.iterator..moveNext();
    final first = it.current;
    it.moveNext();
    final second = it.current;
    final a = numbered.firstWhere(((String, int) t) => t.$1 == first).$2;
    final b = numbered.firstWhere(((String, int) t) => t.$1 == second).$2;
    add('$first ${wordFor(a)} and $second ${wordFor(b)}');
  }

  return phrases;
}
