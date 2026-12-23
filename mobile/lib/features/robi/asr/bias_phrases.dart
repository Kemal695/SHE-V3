/// The recogniser's bias phrases — capture #17's root fix.
///
/// The capture's own numbers: 38 sessions, and the recogniser produced
/// a clean "is socket N on" **zero** times. Every question came back
/// as `it's okay to own`, `he's okay to own`, `is nice to`,
/// `his life too on`, `he's like three on`, `is luxury on`… while the
/// imperative forms transcribed perfectly (`turn on socket`,
/// `socket 5`, `socket one`, `turn off light`). The app logs
/// `native speech: listening (en-US, 48 bias phrases)` — the 48 cover
/// the command shapes, not the question shapes, so the acoustic model
/// free-runs exactly on the utterance the customer asks most.
///
/// The round ANSWERS were missing too: capture #17 contains no bare
/// `on`/`off` transcript at all — three consecutive answers to
/// "Socket 5 — on or off?" came back as `socketful`, `socket for`,
/// `socket one` (16:18:19 → 16:18:35), each restarting the round.
///
/// This module generates the list the app should hand the recogniser
/// (speech-context hints / biasing), in priority order, capped at
/// [max] (48 today — the platform budget the app already uses):
///
/// 1. **questions** — `is socket two on`, `is light three on` (the
///    zero-for-38 family; number words, because that is the sound the
///    recogniser garbles);
/// 2. **answers** — `on`, `off`, `yes`, `no`, `socket five` (the
///    words the open rounds are waiting for);
/// 3. **status** — `what's on`, `update my home status`;
/// 4. **commands** — `turn on socket two` (already transcribe well;
///    they get the leftover budget).
///
/// Wiring (PORT-SPEC §12): the speech layer replaces its hardcoded
/// 48-phrase list with `robiBiasPhrases(deviceNames: …)` — same
/// recogniser call, generated list, and the count stays ~48 for a
/// 24-device home. Regenerate when devices are added or removed.
library;

/// The number word for 0-16 — spoken numbers are what the recogniser
/// garbles, so the bias phrases use the words, not the digits.
const _numberWords = <int, String>{
  0: 'zero', 1: 'one', 2: 'two', 3: 'three', 4: 'four', 5: 'five',
  6: 'six', 7: 'seven', 8: 'eight', 9: 'nine', 10: 'ten',
  11: 'eleven', 12: 'twelve', 13: 'thirteen', 14: 'fourteen',
  15: 'fifteen', 16: 'sixteen',
};

/// Bias phrases for one home, priority-ordered and capped at [max].
///
/// [deviceNames] are the home's device names exactly as the app knows
/// them (`Socket 2`, `Light 14`, `bedroom light`). Numbered devices
/// get per-instance question/command forms; whole-name devices get
/// the un-numbered forms.
List<String> robiBiasPhrases({
  required List<String> deviceNames,
  int max = 48,
}) {
  final phrases = <String>[];

  void add(String phrase) {
    if (phrases.length < max && !phrases.contains(phrase)) {
      phrases.add(phrase);
    }
  }

  // Split "Socket 2" -> ("socket", 2); "bedroom light" -> whole name.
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

  String wordFor(int n) => _numberWords[n] ?? '$n';

  // 1. Questions — the family capture #17 heard cleanly zero times.
  //    The ON form per device: the ending is the part the recogniser
  //    garbles, and one well-biased ending generalises to `off` — the
  //    capture asked `on` 15+ times and `off` never.
  for (final (cls, n) in numbered) {
    add('is $cls ${wordFor(n)} on');
  }
  for (final name in wholeNames) {
    add('is $name on');
  }
  add("what's on");
  add('what is on');

  // 2. Round answers — bare first (a bare `on` never appeared in 38
  //    capture #17 transcripts).
  add('on');
  add('off');
  add('yes');
  add('no');
  add('on please');
  add('off please');

  // 3. Status — capture #17 opened with "update my home status".
  add('update my home status');
  add('update my device status');
  add('tell me my home status');
  add('which are on');
  add('which are off');

  // 4. The device-named answers the which-one questions wait for
  //    (`socket five`) — these garbled to `socketful`/`socket for` in
  //    capture #17, so they earn their slots.
  for (final (cls, n) in numbered) {
    add('$cls ${wordFor(n)}');
  }

  // 5. Commands — they already transcribe well; leftover budget only.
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

  return phrases;
}
