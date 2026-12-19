// =============================================================================
// SHE V3 — Robi spoken feedback (text-to-speech)
// =============================================================================
// The user hears a short confirmation when Robi wakes ("Yes?") and the outcome
// when a command fails or executes. One shared engine for the whole app.
//
// Design notes (why it looks the way it does):
//
//  * AWAIT-BEFORE-MIC. The microphone is exclusive, so the wake confirmation is
//    awaited BEFORE the recognizer opens — otherwise Robi's own "Yes?" is
//    captured and transcribed. `awaitSpeakCompletion(true)` is what makes
//    speak() resolve when the utterance has actually finished, not when queued.
//
//  * NEWEST WINS. Two overlapping messages must not interleave their stop()/
//    speak() and cut each other off. A generation counter makes a newer speak()
//    cancel an older in-flight one, so the latest feedback always plays whole.
//
//  * NEVER BLOCKS FOREVER. A stuck TTS engine must not stop the recognizer from
//    opening, so each utterance has a length-aware timeout.
//
//  * NEVER THROWS. No engine / no language data just means silence; the beep,
//    vibration and notification remain the feedback.
//
// English is forced because every message Robi speaks today is English (see
// HandleUtterance / CommandExecutor). If the phone has no en-US data, we fall
// back to the device default rather than staying mute.
// =============================================================================

import 'dart:convert';

import 'package:flutter_tts/flutter_tts.dart';
import '../../../core/logging/app_logger.dart';
import '../../../core/storage/settings_store.dart';
import '../voice/tts_router.dart';
import '../voice/voice_profile.dart';
import 'amharic_normalizer.dart';
import 'voice_diagnostics.dart';

class RobiTts {
  RobiTts._();

  static final RobiTts instance = RobiTts._();

  final FlutterTts _tts = FlutterTts();

  /// Voice selection (PR #118). `rate` stays at the tuned 0.55 the customer
  /// asked for ("a little bit slower"); the selector's default 0.95 is the
  /// reference package's baseline, not this app's measured pace.
  static const VoiceSelector _voiceSelector =
      VoiceSelector(locale: 'en-US', rate: 0.55);

  /// Sample spoken by the "Play sample" button in Settings (PORT-SPEC §3.2).
  static const String sampleLine =
      "Hi, I'm Robi. I can switch your lights and sockets.";

  /// One-time hint when the phone has no male voice (PORT-SPEC §3.3).
  static const String installHint =
      "Robi's male voice isn't installed on this phone. Install a male voice "
      'pack (Settings > Accessibility > Text-to-speech > Speech Services by '
      'Google > Install voice data) and Robi will sound right.';

  /// The chosen voice profile, once TTS has been initialised.
  VoiceProfile? _profile;

  /// Voices the platform reported at the last selection.
  List<VoiceInfo> _voices = const [];

  /// Ensures the (async) engine setup runs exactly once.
  Future<void>? _initFuture;

  /// Bumped by every speak()/stop(); an older in-flight speak() sees the change
  /// and bows out, so only the newest message is spoken to completion.
  int _gen = 0;

  /// The language the engine is currently set to, so a run of English
  /// confirmations does not call setLanguage() for every sentence.
  String? _language;

  /// The customer's voice language ('am-ET' | 'en-US'), when the caller knows
  /// it. An Ethiopic message always wins over this preference.
  String? _preferredLanguage;

  /// Tell the engine which language the customer speaks. Called when the voice
  /// locale is known (the voice screen's availability probe).
  void setPreferredLanguage(String locale) {
    _preferredLanguage = locale;
  }

  /// Initialise the engine early (call at app start) so the first "Yes?" is not
  /// delayed by TextToSpeech start-up.
  Future<void> warmUp() => _init();

  Future<void> _init() => _initFuture ??= _doInit();

  Future<void> _doInit() async {
    try {
      // awaitSpeakCompletion(true) is deliberately OFF.
      //
      // With it on, speak() only resolves when the engine fires its completion
      // callback — and on the TECNO LE6 that callback never arrives. Measured:
      //   RobiTts: speak failed — TimeoutException after 0:00:15.000000
      //   RobiTts: speak failed — TimeoutException after 0:00:04.620000
      // i.e. Robi never said "Yes?" and never read a result back. Nothing needs
      // the completion any more: the wake cue is spoken concurrently with the
      // microphone opening, so "say it, THEN listen" is no longer the design.
      await _tts.awaitSpeakCompletion(false);
      // Prefer en-US; if the engine has no en-US data, keep the device default
      // rather than going silent.
      final ok = await _tts.setLanguage('en-US');
      if (ok != 1) {
        appLogger.d('RobiTts: en-US unavailable — using the device default voice');
      } else {
        _language = 'en-US';
      }
      // 0.5 was painfully slow: "Yes?" took over a second, so the cue was still
      // playing when the microphone opened and it got transcribed as the command.
      // QUEUE_FLUSH (0) makes every speak() cancel the previous utterance
      // atomically. Calling stop() right before speak() instead — the previous
      // implementation — dropped the new utterance on Android: measured, the
      // "Yes?" cue produced NO AudioPlaybackConfiguration at all and the user
      // heard nothing, so they never knew when to speak.
      await _tts.setQueueMode(0);
      // 0.5 read as painfully slow, 0.75 as rushed, 0.6 still a touch fast — the
      // user asked for "a little bit" slower, so 0.55 splits the difference.
      await _tts.setSpeechRate(0.55);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      // Pick a male voice from what this device reports (PORT-SPEC §3.1).
      // Android exposes name + locale, not gender, so VoiceSelector infers it
      // and states what it got.
      await _applyVoiceSelection();
    } catch (e) {
      // No TTS engine / unsupported language: stay silent, never throw.
      appLogger.d('RobiTts: init failed — $e');
    }
  }

  // ---- Voice selection (PR #118) -------------------------------------------

  /// The voice currently applied, or null before initialisation.
  VoiceProfile? get voiceProfile => _profile;

  /// Voices reported by the platform at the last selection.
  List<VoiceInfo> get availableVoices => List.unmodifiable(_voices);

  /// Make sure the engine is initialised and a voice is selected, then return
  /// the profile. Used by Settings so it never shows an empty row.
  Future<VoiceProfile?> ensureVoice() async {
    await _init();
    return _profile ?? await _applyVoiceSelection();
  }

  /// Persist and apply the user's explicit choice. An empty [voiceId] returns
  /// to automatic (male-preferred) selection.
  Future<VoiceProfile?> chooseVoice(String voiceId) async {
    await _init();
    try {
      await SettingsStore.setRobiVoiceId(voiceId);
    } catch (e) {
      appLogger.d('RobiTts: could not persist voice choice — $e');
    }
    return _applyVoiceSelection(preferredVoiceId: voiceId);
  }

  /// Speak the Settings sample line in the current assistant voice.
  Future<void> speakSample() => speak(sampleLine);

  /// True exactly once per install when the phone has no male voice: the
  /// settings screen shows the install hint, the caller may surface it.
  Future<bool> consumeInstallHintOnce() async {
    final profile = _profile;
    if (profile == null || !profile.needsVoiceInstall) return false;
    try {
      if (SettingsStore.robiVoiceHintShown) return false;
      await SettingsStore.setRobiVoiceHintShown(true);
      return true;
    } catch (_) {
      // Hive not open (tests/desktop): never block voice on the hint flag.
      return false;
    }
  }

  Future<VoiceProfile?> _applyVoiceSelection({String? preferredVoiceId}) async {
    try {
      var preferred = preferredVoiceId;
      if (preferred == null) {
        try {
          preferred = SettingsStore.robiVoiceId;
        } catch (_) {
          preferred = '';
        }
      }

      final raw = await _tts.getVoices;
      final voices = <VoiceInfo>[];
      if (raw is List) {
        for (final v in raw) {
          if (v is! Map) continue;
          final name = '${v['name'] ?? ''}'.trim();
          final locale = '${v['locale'] ?? ''}'.trim();
          if (name.isEmpty && locale.isEmpty) continue;
          voices.add(VoiceInfo(
            // Android's name is the stable id used by setVoice.
            id: name.isNotEmpty ? name : locale,
            name: name,
            locale: locale,
            // Gender is not reported by Android; VoiceSelector infers it from
            // the name. `installed`/`network_required` appear on some engines.
            installed: v['installed'] != false,
            networkRequired:
                v['network_required'] == true || v['networkRequired'] == true,
          ));
        }
      }
      _voices = voices;

      final profile = _voiceSelector.select(
        voices,
        preferredVoiceId: preferred,
      );
      _profile = profile;

      if (profile.voiceId.isNotEmpty) {
        await _tts.setVoice({
          'name': profile.voice.name,
          'locale': profile.voice.locale,
        });
      }
      await _tts.setPitch(profile.pitch);
      await _tts.setSpeechRate(profile.rate);
      await _tts.setVolume(profile.volume);

      _logVoice(profile);
      appLogger.d('RobiTts: voice ${profile.label} — ${profile.reason}');
      return profile;
    } catch (e) {
      appLogger.d('RobiTts: voice selection failed — $e');
      return _profile;
    }
  }

  /// One `voice` JSONL row at startup (PORT-SPEC §3.4), so the next capture can
  /// prove which voice spoke.
  void _logVoice(VoiceProfile profile) {
    final row = <String, Object?>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'event': 'voice',
      'tier': profile.tier.name,
      'name': profile.voice.name,
      'locale': profile.voice.locale,
      'pitch': profile.pitch,
      'rate': profile.rate,
      'needs_voice_install': profile.needsVoiceInstall,
      'pitch_shifted': profile.pitchShifted,
      'reason': profile.reason,
    };
    VoiceLog.log(jsonEncode(row));
  }

  /// Re-apply the selected voice after the engine switched language, so an
  /// Amharic sentence cannot silently reset English speech to the default
  /// female voice.
  Future<void> _reapplyVoiceForLanguage(String target) async {
    final profile = _profile;
    if (profile == null) return;
    if (!target.toLowerCase().startsWith('en')) return;
    try {
      if (profile.voiceId.isNotEmpty) {
        await _tts.setVoice({
          'name': profile.voice.name,
          'locale': profile.voice.locale,
        });
      }
      await _tts.setPitch(profile.pitch);
      await _tts.setSpeechRate(profile.rate);
      await _tts.setVolume(profile.volume);
    } catch (e) {
      appLogger.d('RobiTts: could not re-apply voice — $e');
    }
  }

  /// Speak [text] and complete when it finishes (or on timeout). Never throws.
  ///
  /// The language follows the TEXT: an Ethiopic message is spoken with the
  /// Amharic voice when the phone has one, everything else with the customer's
  /// preferred voice language (or en-US). This is what stops Robi from reading
  /// an Amharic transcript back in an English voice.
  Future<void> speak(String text) async {
    final t = text.trim();
    if (t.isEmpty) return;

    final myGen = ++_gen;
    final watch = Stopwatch()..start();
    try {
      await _init();
      // A newer message arrived while we were initialising — let it win.
      if (myGen != _gen) return;

      await _applyLanguageFor(t);
      if (myGen != _gen) return;

      // No stop() here — QUEUE_FLUSH in _doInit already supersedes the previous
      // utterance. stop()+speak() in one tick is what silenced the cue.

      // Length-aware safety timeout: a long result must not be cut at a fixed
      // 5 s, but a stuck engine must not block the caller forever.
      final ms = (3000 + t.length * 60).clamp(3000, 15000).toInt();
      // Logged so "the user heard nothing" is diagnosable: no line here means the
      // call never ran, a line with no audio means the engine dropped it.
      appLogger.d('RobiTts: speak "$t"');
      await _tts.speak(t).timeout(Duration(milliseconds: ms));
      _logTtsSpeech(watch.elapsed);
    } catch (e) {
      appLogger.d('RobiTts: speak failed — $e');
      _logTtsSpeech(watch.elapsed, error: '$e');
    }
  }

  /// One `tts` row per utterance: which tier actually spoke. The cloud neural
  /// tier is only available once the backend TTS endpoint and an audio sink
  /// are wired (PORT-SPEC §4); today this is the device tier.
  void _logTtsSpeech(Duration latency, {String? error}) {
    final tier = _profile?.tier ?? VoiceTier.pitchShifted;
    final row = <String, Object?>{
      'ts': DateTime.now().toUtc().toIso8601String(),
      'event': 'tts',
      'tier': tier.name,
      'premium': tier == VoiceTier.cloudNeural,
      'used_fallback': false,
      'latency_ms': latency.inMilliseconds,
      'error': error,
    };
    VoiceLog.log(jsonEncode(row));
  }

  /// Stop speaking and cancel any in-flight utterance.
  Future<void> stop() async {
    _gen++;
    try {
      await _tts.stop();
    } catch (_) {
      // Expected: nothing playing / engine gone — ignored.
    }
  }

  /// Pick the voice language for [text] and switch the engine only when it
  /// changed. A missing Amharic voice falls back to English rather than silence.
  Future<void> _applyLanguageFor(String text) async {
    final wantsAmharic = amharicNormalizer.containsEthiopic(text);
    final target = wantsAmharic
        ? 'am-ET'
        : (_preferredLanguage ?? 'en-US');
    if (_language == target) return;
    try {
      final ok = await _tts.setLanguage(target);
      if (ok == 1) {
        _language = target;
        await _reapplyVoiceForLanguage(target);
        return;
      }
      if (target != 'en-US') {
        final fallback = await _tts.setLanguage('en-US');
        if (fallback == 1) {
          _language = 'en-US';
          await _reapplyVoiceForLanguage('en-US');
          appLogger.d('RobiTts: $target unavailable — using en-US');
        }
      }
    } catch (e) {
      // No engine data for this language: keep the current voice.
      appLogger.d('RobiTts: language $target failed — $e');
    }
  }
}
