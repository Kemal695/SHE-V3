/// The whole-home status report intent — capture #3 rows 11-18.
///
/// The user asked `tell me which device is on`, `tell me all my
/// device status`, `tell me which devices` — the recogniser heard every
/// word **perfectly**, and the assistant still answered only about
/// Socket 3 (the last mentioned device, at 0.60 confidence). Eight of
/// the thirteen failures in capture #3 were perfect hearing met by a
/// grammar that had no status-report intent at all. That gap is this
/// file.
///
/// Grammar, deliberately loose where the user's grammar was loose:
///
///   (tell me | give me | show me | what's) ... (which | all | every)
///   ... device[s] [is|are] [on|off]      -> filtered report
///   status report / device status        -> full report
///   (also stats / state — capture #5 row 3: the recogniser dropped
///   the "us" from "status" and v4.1 rejected a perfect hearing)
///   what's on / what is off              -> filtered report
///   how many devices are on              -> count
///   is anything on / is everything off   -> boolean report
///
/// The copula (`is`/`are`) and the number agreement (`device`/
/// `devices`) are OPTIONAL because row 13 (`tell me which devices`,
/// no copula) was rejected by the shipped grammar — a grammatical
/// variation must never be a dead end again.
library;

import 'model.dart';

/// Capture #16: the report SPOKE 21 off device names, every time —
/// a ~15-second list for a question the answer to which is "21 are
/// off". The clarify questions already cap their lists (`Light 2, ...,
/// and 10 more`); the report now does the same: counts stay exact,
/// spoken lists stop at 5 names plus "and N more".
///
/// Capture #17 (the customer's words, 2026-12-23): "updating my home
/// status is too long, i want update me in short and precise way".
/// The v8 cap still read a 21-name teaser. The DEFAULT report is now
/// one breath — total, the ON half by name (the actionable half,
/// capped), and the OFF half as a COUNT only:
///
///   You have 24 devices. 3 are on: Socket 4, Socket 6 and Socket 7.
///   The other 21 are off.
///
/// The off names are still available the moment the customer asks
/// for them (`which are off?` — the shape below), capped the same way.
/// Explicit filters (`which devices are off`) are unchanged: an
/// explicit request earns the list.
String _capList(List<String> names) {
  if (names.length <= 5) return _join(names);
  return naturalPreview(names);
}

/// Returns a status-report [ParsedCommand] when [utterance] matches,
/// else null. [home] supplies the device states for the spoken answer.
ParsedCommand? parseStatusReport(String utterance, List<Device> home) {
  final t = _normalise(utterance);
  if (t.isEmpty) return null;
  final words = t.split(' ');

  // -- complaint veto FIRST (capture #6 row 10, capture #7 item 3).
  //    `you telling me my home status is incorrect` contains the words
  //    `home status`, so every shape below would answer a complaint with
  //    the very answer being complained about. A statement ABOUT the
  //    report is not a request for the report: acknowledge, re-read, and
  //    say the data is fresh.
  if (_complaint.hasMatch(t) && _statusWord.hasMatch(t)) {
    return _acknowledgedReport(home);
  }

  // -- capture #13: the REFRESH intent — `update my home status`,
  //    `update my devices`, `refresh my home`, `sync my devices`.
  //    The customer wants the home state re-read from the live
  //    providers, not the assistant's local copy. Layer contract: the
  //    command EXECUTES on the app side (refresh providers ->
  //    `RobiAssistant.syncHome(fresh)`), and the app then speaks
  //    `RobiAssistant.statusReport()` — the fresh line — instead of
  //    this command's `spoken`, which is the pre-refresh line the
  //    assistant could build without the network.
  final refresh = _refreshRequest(t);
  if (refresh) {
    return ParsedCommand(
      action: VoiceAction.refreshHome,
      devices: home.map((d) => d.name).toList(),
      decision: Decision.execute,
      confidence: 0.90,
      spoken: homeStatusReport(home),
      layer: 'status',
    );
  }

  // -- shape: <ask> ... which/all/every ... device[s] [is/are] [on/off]
  final ask =
      RegExp(r'^(tell|give|show)\s+me\b|^what(?: i?s| are)?\b|^how\b');
  final which = RegExp(r'\b(which|all|every|any|how many)\b');
  final device = RegExp(r'\bdevices?\b');
  final state = RegExp(r'\b(is|are)\s+(on|off)\b');
  final bareState = RegExp(r'\b(on|off)\b');

  if (ask.hasMatch(t) && which.hasMatch(t) && device.hasMatch(t)) {
    // how many -> count
    if (t.contains('how many')) {
      final m = bareState.allMatches(t).lastOrNull;
      final filter = m?.group(1);
      return _report(home, filter, count: true);
    }
    final st = state.allMatches(t).lastOrNull;
    if (st != null) return _report(home, st.group(2));
    // `tell me which devices` — bare plural, no copula. Full report.
    return _report(home, null);
  }

  // -- shape: status report / device status / home status
  //    (`tell me my home status`, capture #4 rows 8-9 — the user's
  //    word was HOME, not DEVICE; the pre-#114 grammar only knew
  //    `device`/`report`, so these fell through to the legacy parser,
  //    which answered about Socket 2 alone at 0.60)
  //
  //    PR #116 (capture #5 row 3): `stats` and `state` join `status`.
  //    The recogniser DROPPED the "us" from "status" — the user
  //    asked `tell me my home stats` (heard perfectly by the app's
  //    own log) and v4.1 rejected it because the shape matched
  //    `\bstatus\b` only. The companion guard (report/device/home/
  //    house) is unchanged, so `socket one stats` stays a
  //    single-device question and never becomes a whole-home report.
  if (RegExp(r'\b(status|stats|state)\b').hasMatch(t) &&
      RegExp(r'\breport\b|\bdevices?\b|\bhome\b|\bhouse\b').hasMatch(t)) {
    final off = RegExp(r'\boff\b').hasMatch(t);
    final on = RegExp(r'\bon\b').hasMatch(t);
    return _report(home, on && !off ? 'on' : (off && !on ? 'off' : null));
  }

  // -- shape: what's on / what is off (short form; must be short AND
  //    contain no device-class word, so `what's on the TV` is never
  //    eaten by this shape)
  if (words.length <= 4 &&
      RegExp(r"^what(?:'?s| is)?\b").hasMatch(t) &&
      !_mentionsDeviceClass(home, t)) {
    final m = bareState.allMatches(t).lastOrNull;
    if (m != null) return _report(home, m.group(1));
  }

  // -- capture #17: `which are on?` / `which are off?` / `which ones
  //    are on` — the follow-up to the short default report, which no
  //    longer speaks the off names. Short utterance, a `which`, an
  //    on/off word, and NO device-class word (so `which socket is on`
  //    stays a device question, not a whole-home half).
  if (words.length <= 4 &&
      RegExp(r'^which\b').hasMatch(t) &&
      bareState.hasMatch(t) &&
      !_mentionsDeviceClass(home, t)) {
    final m = bareState.allMatches(t).lastOrNull;
    if (m != null) return _report(home, m.group(1));
  }

  // -- shape: is anything on / is everything off
  if (RegExp(r'^is\s+(anything|everything|any)\b').hasMatch(t) &&
      bareState.hasMatch(t)) {
    return _report(home, t.contains(' off') ? 'off' : 'on');
  }

  // -- shape: a garbled whole-home request. Capture #4 row 11:
  //    `not only talking to all device that has tell me` — the user
  //    is explaining they want ALL devices to tell them the state,
  //    mid-sentence, with no `status` word anywhere. The markers:
  //    `all` + `device[s]` + a `tell/show/give me` verb, and NO
  //    power verb (`turn on all devices and tell me when done` is
  //    a command, not a question — the command shapes above already
  //    rejected it, but a power verb anywhere vetoes this shape too).
  if (RegExp(r'\ball\b').hasMatch(t) &&
      RegExp(r'\bdevices?\b').hasMatch(t) &&
      RegExp(r'\b(tell|show|give)\s+me\b').hasMatch(t) &&
      !RegExp(r'\b(turn|switch|put)\s+(on|off)\b').hasMatch(t)) {
    return _report(home, null);
  }

  return null; // not a status report
}

ParsedCommand _report(List<Device> home, String? filter,
    {bool count = false}) {
  // Capture #8: the report read its lists alphabetically ("Light 10,
  // Light 11, ... Light 2") because the device provider sorts that way.
  // A person hears numbers; speak them in number order.
  final on = sortedNatural(home.where((d) => d.isOn).map((d) => d.name));
  final off = sortedNatural(home.where((d) => !d.isOn).map((d) => d.name));

  String spoken;
  if (count) {
    spoken = filter == 'off'
        ? '${off.length} device${off.length == 1 ? '' : 's'} '
            '${off.length == 1 ? 'is' : 'are'} off.'
        : '${on.length} device${on.length == 1 ? '' : 's'} '
            '${on.length == 1 ? 'is' : 'are'} on.';
  } else if (filter == 'on') {
    spoken = on.isEmpty
        ? 'Nothing is on.'
        : '${on.length} ${on.length == 1 ? 'device is' : 'devices are'} '
            'on: ${_capList(on)}.';
  } else if (filter == 'off') {
    spoken = off.isEmpty
        ? 'Everything is off.'
        : '${off.length} ${off.length == 1 ? 'device is' : 'devices are'} '
            'off: ${_capList(off)}.';
  } else {
    // The capture #17 default: short and precise. One sentence for
    // the on half (by name, capped), one COUNT for the off half —
    // never the 21-name wall. `All N devices are off/on.` covers the
    // uniform homes in three words.
    if (on.isEmpty) {
      spoken = 'All ${home.length} devices are off.';
    } else if (off.isEmpty) {
      spoken = 'All ${home.length} devices are on.';
    } else {
      spoken = 'You have ${home.length} devices. '
          '${on.length} ${on.length == 1 ? 'is' : 'are'} on: '
          '${_capList(on)}. '
          'The other ${off.length} ${off.length == 1 ? 'is' : 'are'} off.';
    }
  }

  return ParsedCommand(
    action: VoiceAction.queryState,
    devices: home.map((d) => d.name).toList(),
    decision: Decision.execute,
    confidence: 0.90,
    spoken: spoken,
    reportFilter: filter,
    reportCount: count,
    layer: 'status',
  );
}

String _join(List<String> names) =>
    names.length == 1 ? names.first : '${names.sublist(0, names.length - 1).join(', ')} and ${names.last}';

/// The capture #13 refresh verbs and their object. `update my home
/// status`, `update my devices`, `update device status`, `refresh my
/// home`, `sync devices`, `reload my devices` — the customer re-reads
/// the home on demand.
///
/// The complaint veto has already run by the time this is checked, so
/// `update my home status correctly` never reaches here (it is a
/// complaint, not a refresh). A bare `update` is not a refresh — the
/// object must name the home, the devices, or the status.
bool _refreshRequest(String t) =>
    RegExp(r'\b(update|refresh|sync|re-?read|reload)\b').hasMatch(t) &&
    RegExp(r'\b(home|house|devices?|status|states?)\b').hasMatch(t) &&
    // `what can you update` and other capability questions stay
    // questions; polite forms (`can you update my devices`) pass.
    !RegExp(r'^(what|how|who|when|where|why)\b').hasMatch(t);

/// The whole-home report line the app speaks after a refresh — the same
/// text the status layer builds for `tell me my home status`, exposed so
/// `RobiAssistant.statusReport()` can reuse it after `syncHome(fresh)`.
String homeStatusReport(List<Device> home) =>
    _report(home, null).spoken!;

/// Words that mark a statement ABOUT the report rather than a request for it.
/// `correctly` is here because capture #7 heard `update my home status
/// correctly` — a complaint, not a report request.
final _complaint = RegExp(
  r'\b(incorrect|wrong|not right|not correct|correctly|lying|lie|lied|'
  r'mistake|stale|outdated|fix it|fix that|fix your)\b',
);

/// The status family, so `the weather is wrong` stays out of scope.
final _statusWord = RegExp(r'\b(status|stats|state|report)\b');

/// A complaint is answered with an apology and a report the assistant has
/// just re-read — never with the same sentence the customer is complaining
/// about. `Decision.respond` keeps it speak-only: a complaint never toggles.
ParsedCommand _acknowledgedReport(List<Device> home) {
  final report = _report(home, null);
  return ParsedCommand(
    action: VoiceAction.queryState,
    devices: report.devices,
    decision: Decision.respond,
    confidence: 0.90,
    spoken: "Sorry about that. I've re-read your devices just now. "
        '${report.spoken}',
    reportFilter: report.reportFilter,
    reportCount: report.reportCount,
    layer: 'complaint',
  );
}

String _normalise(String utterance) => utterance
    .toLowerCase()
    .replaceAll(RegExp(r"[^a-z0-9\s']"), ' ')
    .replaceAll("'", '')
    .trim()
    .replaceAll(RegExp(r'\s+'), ' ');

/// True when the utterance names a device class word from THIS home
/// — used to keep short-form status shapes from eating
/// device-specific questions like `what's on the TV`.
bool _mentionsDeviceClass(List<Device> home, String t) {
  for (final d in home) {
    for (final w in d.nameTokens) {
      if (int.tryParse(w) != null) continue; // skip instance numbers
      if (RegExp('\\b${RegExp.escape(w)}\\b').hasMatch(t)) return true;
    }
  }
  return false;
}

extension _LastOrNull<T> on Iterable<T> {
  T? get lastOrNull => isEmpty ? null : last;
}
