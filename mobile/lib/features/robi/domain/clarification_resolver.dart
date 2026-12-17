// =============================================================================
// SHE V3 — Clarification answer resolver (slot filling)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// The safety policy asks "Which one — Light 1, Light 2?" and then the dialogue
// handed the user's ANSWER back to the full command parser. A bare answer
// ("the second one", "light 1", "the living room", "40 percent") contains no
// verb, so it parsed as `unknown` and the user was told "I did not understand
// that" — after Robi itself asked the question. The documented flow
// ("I meant the bedroom") therefore never worked.
//
// This module resolves an answer against the OPEN QUESTION instead:
//
//   * an ordinal      ("the second one", "ሁለተኛ")       -> candidate #2
//   * "the other one"                                         -> the other candidate
//   * a bare name     ("light 1", "the living room")        -> merged target
//   * a bare level    ("40 percent")                         -> merged level
//   * a full command  ("no, turn off light 2")               -> used as-is
//
// It is PURE: no I/O, no Flutter, so it is unit-testable without a phone.
// =============================================================================

import 'package:flutter/foundation.dart';

import 'command_nlu.dart';
import 'custom_voice_command.dart';
import 'device_resolver.dart';
import 'voice_command.dart';

/// The result of resolving an answer to an open clarification.
@immutable
class ClarificationResolution {
  /// The intent to act on: the pending intent with the answered field filled in,
  /// or the answer's own parse when the user restated a whole command.
  final NluResult result;

  /// True when the answer actually named something. False means "the answer did
  /// not resolve the open field" — the caller must re-prompt, not execute.
  final bool namedTarget;

  /// How the answer was understood, for the log/diagnostics.
  final String source;

  const ClarificationResolution({
    required this.result,
    required this.namedTarget,
    required this.source,
  });
}

/// English + Amharic ordinal words, in order.
const List<String> _ordinals = [
  'first', 'one', '1st', '1',
  'second', 'two', '2nd', '2',
  'third', 'three', '3rd', '3',
  'fourth', 'four', '4th', '4',
  'fifth', 'five', '5th', '5',
];

/// Amharic ordinals ("first", "second", "third") — the forms a person actually
/// speaks. Kept small on purpose: they are matched as whole tokens only.
const List<String> _amOrdinals = [
  'አንደኛ', // first
  'አንድ', // one
  'ሁለተኛ', // second
  'ሁለት', // two
  'ሶስተኛ', // third
  'ሶስት', // three
];

/// Resolve [answer] against the question that is currently open.
///
/// [pending] is the interpretation that produced the question (the action is
/// already known; only the target/level is missing). [candidates] are the
/// devices the policy offered, in the order they were listed to the user.
ClarificationResolution resolveClarificationAnswer({
  required String answer,
  required NluResult pending,
  required List<VoiceDevice> devices,
  List<VoiceScene> scenes = const [],
  List<VoiceGroup> groups = const [],
  List<VoiceAutomation> automations = const [],
  List<CustomVoiceCommand> customCommands = const [],
  required List<DeviceMatch> candidates,
  bool latinDeviceTokens = true,
  bool amharic = true,
}) {
  final t = norm(answer);
  if (t.trim().isEmpty) {
    return ClarificationResolution(
      result: pending,
      namedTarget: false,
      source: 'empty',
    );
  }

  // ---- 0. A bare action word fills a MISSING action ----------------------
  // "Socket three — on or off?" is answered with "on" (or "off", "open",
  // "close", አብር, አጥፋ …). The pending parse named the device but carried no
  // action, so this word IS the missing slot (capture 2026-12-17: users retry
  // "socket three on" by saying just the name, and the follow-up answer is a
  // single polarity word). Only applies while the action is genuinely
  // missing — an "on" answered to "which device?" must fall through to the
  // name-matching steps below, not execute.
  if (pending.isUnknown) {
    final action = _bareActionWord(t);
    if (action != null) {
      return ClarificationResolution(
        result: _copyWith(pending, action: action),
        namedTarget: true,
        source: 'action(${action.name})',
      );
    }
  }

  // ---- 1. An ordinal picks from the candidates Robi just listed ------------
  final ordinal = _ordinalIndex(t);
  if (ordinal != null && candidates.length > ordinal) {
    final chosen = candidates[ordinal].device;
    return ClarificationResolution(
      result: _withDevice(pending, chosen),
      namedTarget: true,
      source: 'ordinal(${ordinal + 1})',
    );
  }

  // ---- 2. "the other one" — the candidate that is NOT the pending one ------
  if (_isOtherAnswer(t)) {
    final currentId = pending.device?.deviceId;
    for (final c in candidates) {
      if (c.device.deviceId != currentId) {
        return ClarificationResolution(
          result: _withDevice(pending, c.device),
          namedTarget: true,
          source: 'other-candidate',
        );
      }
    }
    // No candidate list (a low-confidence confirmation): fall through to a
    // normal name match so "the other room" can still resolve.
  }

  // ---- 3. A full command restated as the answer ----------------------------
  // "no, turn off light 2" is not a slot fill — it is a new command, and using
  // it as-is is the only way its action survives.
  final parsed = commandNlu.interpret(
    answer,
    devices: devices,
    scenes: scenes,
    groups: groups,
    automations: automations,
    customCommands: customCommands,
    latinDeviceTokens: latinDeviceTokens,
    amharic: amharic,
  );
  if (!parsed.isUnknown && _namesAnyTarget(parsed)) {
    return ClarificationResolution(
      result: parsed,
      namedTarget: true,
      source: 'restated-command',
    );
  }

  // ---- 4. A bare device name ("light 1", "ሳሎን መብራት") ---------------------
  final scored = scoreDevices(answer, devices);
  if (scored.isNotEmpty) {
    final best = scored.first;
    final runnerUp = scored.length > 1 ? scored[1].score : 0.0;
    // A bare name must be a confident, unambiguous pick. The ambiguity window
    // matches the policy's (0.05) so "light 1" cannot silently become "light 2".
    if (best.score >= 0.8 && best.score - runnerUp > 0.05) {
      return ClarificationResolution(
        result: _withDevice(pending, best.device),
        namedTarget: true,
        source: 'device(${best.device.label})',
      );
    }
  }

  // ---- 5. A user-defined group ("the living room") ------------------------
  final groupName = _bestGroupName(t, groups);
  if (groupName != null) {
    return ClarificationResolution(
      result: _copyWith(
        pending,
        group: null,
        deviceGroup: VoiceGroup(
          id: groupName.id,
          name: groupName.name,
          deviceIds: groupName.deviceIds,
        ),
        sceneId: null,
        automation: null,
        devices: const [],
      ),
      namedTarget: true,
      source: 'group(${groupName.name})',
    );
  }

  // ---- 6. A scene ("good morning") ---------------------------------------
  final scene = _bestScene(t, scenes);
  if (scene != null) {
    return ClarificationResolution(
      result: _copyWith(
        pending,
        sceneId: scene.id,
        devices: const [],
        deviceGroup: null,
        automation: null,
      ),
      namedTarget: true,
      source: 'scene(${scene.name})',
    );
  }

  // ---- 7. An automation ("morning routine") -------------------------------
  final automationName = _bestAutomation(t, automations);
  if (automationName != null) {
    return ClarificationResolution(
      result: _copyWith(
        pending,
        automation: automationName,
        devices: const [],
        deviceGroup: null,
        sceneId: null,
      ),
      namedTarget: true,
      source: 'automation(${automationName.name})',
    );
  }

  // ---- 8. A bare level ("40 percent", "to 40") ----------------------------
  final level = _levelFrom(t);
  if (level != null) {
    return ClarificationResolution(
      result: _copyWith(pending, level: level),
      namedTarget: true,
      source: 'level($level)',
    );
  }

  return ClarificationResolution(
    result: pending,
    namedTarget: false,
    source: 'unresolved',
  );
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

NluResult _withDevice(NluResult pending, VoiceDevice device) => _copyWith(
      pending,
      devices: [device],
      group: null,
      deviceGroup: null,
      // A device answer replaces a scene/automation target only when the
      // pending action is a device action; otherwise the name would be
      // misread. The caller's action is preserved either way.
      sceneId: _isDeviceAction(pending.action) ? null : pending.sceneId,
      automation: _isDeviceAction(pending.action) ? null : pending.automation,
    );

bool _isDeviceAction(VoiceAction action) =>
    action == VoiceAction.turnOn ||
    action == VoiceAction.turnOff ||
    action == VoiceAction.setBrightness ||
    action == VoiceAction.queryState;

bool _namesAnyTarget(NluResult r) =>
    r.devices.isNotEmpty ||
    r.deviceGroup != null ||
    r.sceneId != null ||
    r.automation != null ||
    r.group != null;

NluResult _copyWith(
  NluResult r, {
  VoiceAction? action,
  List<VoiceDevice>? devices,
  String? group,
  bool clearGroup = false,
  String? sceneId,
  bool clearScene = false,
  VoiceGroup? deviceGroup,
  VoiceAutomation? automation,
  int? level,
}) {
  return NluResult(
    transcript: r.transcript,
    normalized: r.normalized,
    language: r.language,
    action: action ?? r.action,
    devices: devices ?? r.devices,
    group: clearGroup ? null : (group ?? r.group),
    sceneId: clearScene ? null : (sceneId ?? r.sceneId),
    deviceGroup: deviceGroup ?? r.deviceGroup,
    automation: automation ?? r.automation,
    deviceType: r.deviceType,
    locked: r.locked,
    fromCustom: r.fromCustom,
    level: level ?? r.level,
    confidence: r.confidence,
    candidates: r.candidates,
  );
}

/// Index (0-based) of an ordinal in [text], or null.
///
/// Only a SHORT answer counts as an ordinal. "socket 1" and "turn off light 2"
/// contain numbers too, but they are names and commands — treating every digit
/// as "candidate #N" silently answered the wrong question (measured: "socket 1"
/// picked candidate 1, i.e. Light 1). The answer must consist of nothing but
/// the ordinal and filler words ("the second one", "number two", "2").
int? _ordinalIndex(String text) {
  final toks = tokens(text);
  if (toks.isEmpty) return null;

  int? found;
  for (final tok in toks) {
    final i = _ordinals.indexOf(tok);
    if (i >= 0) {
      found = i ~/ 4;
      break;
    }
    final j = _amOrdinals.indexOf(tok);
    if (j >= 0) {
      found = j ~/ 2;
      break;
    }
  }
  if (found == null) return null;

  const fillers = {'the', 'a', 'number', 'one', 'ቁጥር'};
  final onlyOrdinalAndFillers = toks.every((t) =>
      fillers.contains(t) ||
      _ordinals.contains(t) ||
      _amOrdinals.contains(t));
  return onlyOrdinalAndFillers ? found : null;
}

bool _isOtherAnswer(String text) {
  final toks = tokens(text);
  if (toks.isEmpty) return false;
  const otherWords = {'other', 'else', 'ሌላ', 'ሌላው'};
  if (!toks.any(otherWords.contains)) return false;
  // "other" alone, or "the other one/room". A longer sentence that merely
  // contains "other" is not an ordinal answer.
  return toks.length <= 4;
}

/// Words that may surround a bare polarity answer ("just on, please").
const Set<String> _actionAnswerFillers = {
  'please', 'just', 'it', 'the', 'turn', 'make', 'do', 'go', 'want', 'like',
};

/// Single words that mean ON when they are the whole answer.
const Set<String> _answerOnWords = {
  'on', 'open', 'start', 'begin', 'activate', 'resume',
  // Amharic imperatives (same families as the parser's verb tables)
  'አብር', 'አብሪ', 'አብሩ', 'አብሪው', 'አብራ', 'ክፈት', 'ክፈቱ', 'አስጀምር',
};

/// Single words that mean OFF when they are the whole answer.
const Set<String> _answerOffWords = {
  'off', 'close', 'stop', 'shut', 'kill', 'disable',
  'አጥፋ', 'አጥፊ', 'አጥፉ', 'አጥፊው', 'ዝጋ', 'ዝጉ', 'አቁም',
};

/// The action a bare [t] conveys, or null when [t] is anything else.
///
/// "on", "just on please", "አብር" -> turnOn; "off", "shut" -> turnOff. Any
/// other word (a device name, a number, a sentence fragment) returns null so
/// the caller falls through to the name/ordinal/level steps — an answer that
/// does not slot-fill is re-asked, never guessed.
VoiceAction? _bareActionWord(String t) {
  final toks = tokens(t);
  if (toks.isEmpty) return null;
  VoiceAction? found;
  for (final tok in toks) {
    if (_actionAnswerFillers.contains(tok)) continue;
    final isOn = _answerOnWords.contains(tok);
    final isOff = _answerOffWords.contains(tok);
    if (!isOn && !isOff) return null; // some other word: not an action answer
    if (isOn && found == VoiceAction.turnOff) return null; // contradictory
    if (isOff && found == VoiceAction.turnOn) return null; // contradictory
    found = isOn ? VoiceAction.turnOn : VoiceAction.turnOff;
  }
  return found;
}

VoiceGroup? _bestGroupName(String text, List<VoiceGroup> groups) {
  final toks = tokens(text).toSet();
  VoiceGroup? best;
  var bestLen = 0;
  for (final g in groups) {
    final nameToks = tokens(g.name);
    if (nameToks.isEmpty) continue;
    // Every token of the group's name must appear in the answer, so "living"
    // cannot match "living room" unless "room" is said too.
    if (!nameToks.every(toks.contains)) continue;
    if (nameToks.length > bestLen) {
      best = g;
      bestLen = nameToks.length;
    }
  }
  return best;
}

VoiceScene? _bestScene(String text, List<VoiceScene> scenes) {
  final toks = tokens(text).toSet();
  VoiceScene? best;
  var bestLen = 0;
  for (final s in scenes) {
    final nameToks = tokens(s.name);
    if (nameToks.isEmpty) continue;
    if (!nameToks.every(toks.contains)) continue;
    if (nameToks.length > bestLen) {
      best = s;
      bestLen = nameToks.length;
    }
  }
  return best;
}

VoiceAutomation? _bestAutomation(String text, List<VoiceAutomation> automations) {
  final toks = tokens(text).toSet();
  VoiceAutomation? best;
  var bestLen = 0;
  for (final a in automations) {
    final nameToks = tokens(a.name);
    if (nameToks.isEmpty) continue;
    if (!nameToks.every(toks.contains)) continue;
    if (nameToks.length > bestLen) {
      best = a;
      bestLen = nameToks.length;
    }
  }
  return best;
}

/// "40 percent" / "40%" / "to 40" / "አርባ በመቶ" -> 40.
int? _levelFrom(String text) {
  final m = RegExp(r'(\d{1,3})\s*(?:%|percent|per cent)?').firstMatch(text);
  if (m != null) {
    final v = int.tryParse(m.group(1)!);
    if (v != null && v >= 0 && v <= 100) return v;
  }
  const words = {
    'ten': 10, 'twenty': 20, 'thirty': 30, 'forty': 40, 'fifty': 50,
    'sixty': 60, 'seventy': 70, 'eighty': 80, 'ninety': 90, 'hundred': 100,
  };
  final toks = tokens(text);
  for (final tok in toks) {
    if (words.containsKey(tok)) return words[tok];
  }
  return null;
}
