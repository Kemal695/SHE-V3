/// Cloud-first speech with an offline fallback.
///
/// The customer asked for a voice that sounds premium. A phone's bundled TTS
/// voice does not; a cloud neural voice does. But a smart-home assistant that
/// goes silent when the internet drops is worse than one that sounds plain, so
/// the rule is: try the cloud, with a hard deadline, and fall back to the
/// device voice on timeout, error or empty audio. The tier that actually spoke
/// is returned and logged, so a capture can prove which one the customer
/// heard.
library;

import 'voice_profile.dart';

/// The app's cloud TTS client (Google Cloud TTS, Azure Speech, or the
/// project's own endpoint). Returns audio bytes, or null when the service has
/// nothing to return.
abstract class CloudTtsClient {
  Future<List<int>?> synthesize(
    String text,
    CloudVoice voice, {
    required Duration timeout,
  });
}

/// The app's on-device engine — `flutter_tts` today.
abstract class LocalTtsEngine {
  Future<void> speak(String text, VoiceProfile profile);
}

/// Plays synthesized bytes (the app's audio player).
abstract class AudioSink {
  Future<void> play(List<int> audio);
}

class TtsResult {
  const TtsResult({
    required this.tier,
    required this.usedFallback,
    required this.latency,
    this.error,
  });

  /// The tier that actually spoke.
  final VoiceTier tier;

  /// True when the premium path was available but the local voice spoke.
  final bool usedFallback;

  final Duration latency;

  /// Why the cloud path did not speak, when it did not.
  final String? error;

  bool get premium => tier == VoiceTier.cloudNeural;

  Map<String, Object?> toJson() => {
        'tier': tier.name,
        'premium': premium,
        'used_fallback': usedFallback,
        'latency_ms': latency.inMilliseconds,
        'error': error,
      };

  @override
  String toString() =>
      'TtsResult(${tier.name}, fallback=$usedFallback, '
      '${latency.inMilliseconds}ms${error == null ? '' : ', $error'})';
}

class TtsRouter {
  TtsRouter({
    required this.local,
    required this.cloudProfile,
    required this.localProfile,
    this.cloud,
    this.audioSink,
    this.cloudTimeout = const Duration(milliseconds: 1200),
  });

  final LocalTtsEngine local;
  final CloudTtsClient? cloud;
  final AudioSink? audioSink;

  /// The premium profile (tier [VoiceTier.cloudNeural]) and the device
  /// fallback. Both come from one [VoiceSelector.select] call: the cloud one
  /// with `cloud:` set, the local one without.
  final VoiceProfile cloudProfile;
  final VoiceProfile localProfile;

  /// The deadline for the cloud path. A smart-home answer must not wait for a
  /// slow network; 1.2 s is roughly the pause a person tolerates before
  /// wondering whether the assistant heard.
  final Duration cloudTimeout;

  /// Speaks [text]. [allowCloud] false forces the device voice — use it when
  /// the app already knows it is offline, so it does not pay the timeout.
  Future<TtsResult> speak(String text, {bool allowCloud = true}) async {
    final watch = Stopwatch()..start();
    if (allowCloud && cloud != null && cloudProfile.cloud != null) {
      try {
        final audio = await cloud!
            .synthesize(text, cloudProfile.cloud!, timeout: cloudTimeout)
            .timeout(cloudTimeout);
        if (audio != null && audio.isNotEmpty && audioSink != null) {
          await audioSink!.play(audio);
          return TtsResult(
            tier: cloudProfile.tier,
            usedFallback: false,
            latency: watch.elapsed,
          );
        }
        if (audio != null && audio.isNotEmpty) {
          // Audio arrived but there is no sink to play it: treat as a
          // configuration error, not as silence.
          return TtsResult(
            tier: localProfile.tier,
            usedFallback: true,
            latency: watch.elapsed,
            error: 'cloud audio received but no audio sink is configured',
          );
        }
      } catch (e) {
        await _speakLocal(text);
        return TtsResult(
          tier: localProfile.tier,
          usedFallback: true,
          latency: watch.elapsed,
          error: e.toString(),
        );
      }
    }
    return _speakLocal(text, watch: watch);
  }

  Future<TtsResult> _speakLocal(String text, {Stopwatch? watch}) async {
    final w = watch ?? (Stopwatch()..start());
    await local.speak(text, localProfile);
    return TtsResult(
      tier: localProfile.tier,
      // A fallback is only a fallback when the premium path existed and was
      // not used. With no cloud client configured, nothing was skipped.
      usedFallback: cloud != null && cloudProfile.isPremium,
      latency: w.elapsed,
    );
  }
}
