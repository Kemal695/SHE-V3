import 'package:she_mobile/features/robi/voice/tts_router.dart';
import 'package:she_mobile/features/robi/voice/voice_profile.dart';
import 'package:flutter_test/flutter_test.dart';

/// Premium voice selection and the cloud-first router.
void main() {
  const selector = VoiceSelector(locale: 'en-US');
  const cloud = CloudVoice(
    name: 'en-US-Neural2-D',
    locale: 'en-US',
    provider: 'google',
  );
  const localVoices = [
    VoiceInfo(id: 'm', name: 'Daniel', locale: 'en-US'),
    VoiceInfo(id: 'f1', name: 'Samantha', locale: 'en-US'),
  ];

  group('voice tiers', () {
    test('a configured cloud voice is the premium profile', () {
      final profile = selector.select(localVoices, cloud: cloud);
      expect(profile.tier, VoiceTier.cloudNeural);
      expect(profile.isPremium, isTrue);
      expect(profile.cloud?.name, 'en-US-Neural2-D');
      expect(profile.needsVoiceInstall, isFalse);
      expect(profile.pitchShifted, isFalse);
    });

    test('without a cloud voice, the device male voice wins', () {
      final profile = selector.select(const [
        VoiceInfo(id: 'm', name: 'Daniel', locale: 'en-US'),
        VoiceInfo(id: 'f', name: 'Samantha', locale: 'en-US'),
      ]);
      expect(profile.tier, VoiceTier.localMale);
      expect(profile.isPremium, isFalse);
      expect(profile.pitch, 1.0);
    });

    test('a male voice that is not installed is localStandard', () {
      final profile = selector.select(const [
        VoiceInfo(
          id: 'net',
          name: 'Christopher',
          locale: 'en-US',
          installed: false,
          networkRequired: true,
        ),
        VoiceInfo(id: 'f', name: 'Samantha', locale: 'en-US'),
      ]);
      expect(profile.tier, VoiceTier.localStandard);
      expect(profile.needsVoiceInstall, isTrue);
    });

    test('no male voice anywhere is the pitch-shifted stopgap', () {
      final profile = selector.select(const [
        VoiceInfo(id: 'f1', name: 'Samantha', locale: 'en-US'),
      ]);
      expect(profile.tier, VoiceTier.pitchShifted);
      expect(profile.pitchShifted, isTrue);
      expect(profile.pitch, 0.85);
    });
  });

  group('the router', () {
    late _FakeLocal local;
    late _FakeCloud cloudClient;
    late _FakeSink sink;

    VoiceProfile cloudProfile() =>
        selector.select(localVoices, cloud: cloud);
    VoiceProfile localProfile() => selector.select(localVoices);

    TtsRouter router({bool withCloud = true, bool withSink = true}) => TtsRouter(
          local: local,
          cloudProfile: cloudProfile(),
          localProfile: localProfile(),
          cloud: withCloud ? cloudClient : null,
          audioSink: withSink ? sink : null,
        );

    setUp(() {
      local = _FakeLocal();
      cloudClient = _FakeCloud();
      sink = _FakeSink();
    });

    test('cloud audio plays and the result says premium', () async {
      final result = await router().speak('Socket 2 on.');
      expect(result.tier, VoiceTier.cloudNeural);
      expect(result.premium, isTrue);
      expect(result.usedFallback, isFalse);
      expect(sink.played, hasLength(1));
      expect(local.spoken, isEmpty);
    });

    test('no cloud audio falls back to the device voice', () async {
      cloudClient.audio = null;
      final result = await router().speak('Socket 2 on.');
      expect(result.tier, VoiceTier.localMale);
      expect(result.usedFallback, isTrue);
      expect(local.spoken, hasLength(1));
    });

    test('a cloud error falls back and records why', () async {
      cloudClient.throwOnCall = true;
      final result = await router().speak('Socket 2 on.');
      expect(result.tier, VoiceTier.localMale);
      expect(result.usedFallback, isTrue);
      expect(result.error, isNotNull);
      expect(local.spoken, hasLength(1));
    });

    test('audio with no sink is a configuration error, not silence', () async {
      final result = await router(withSink: false).speak('Socket 2 on.');
      expect(result.usedFallback, isTrue);
      expect(result.error, contains('audio sink'));
      expect(local.spoken, isEmpty);
    });

    test('allowCloud false skips the network entirely', () async {
      final result = await router().speak('Socket 2 on.', allowCloud: false);
      expect(result.tier, VoiceTier.localMale);
      expect(cloudClient.calls, 0);
      expect(local.spoken, hasLength(1));
    });

    test('no cloud configured speaks locally without a fallback flag', () async {
      final result = await router(withCloud: false).speak('Socket 2 on.');
      expect(result.tier, VoiceTier.localMale);
      expect(result.usedFallback, isFalse);
    });

    test('the result serialises for the JSONL row', () async {
      final json = (await router().speak('hi')).toJson();
      expect(json['tier'], 'cloudNeural');
      expect(json['premium'], isTrue);
      expect(json['used_fallback'], isFalse);
      expect(json['latency_ms'], isA<int>());
    });
  });
}

class _FakeLocal implements LocalTtsEngine {
  final spoken = <String>[];
  @override
  Future<void> speak(String text, VoiceProfile profile) async {
    spoken.add(text);
  }
}

class _FakeCloud implements CloudTtsClient {
  List<int>? audio = [1, 2, 3];
  bool throwOnCall = false;
  int calls = 0;

  @override
  Future<List<int>?> synthesize(String text, CloudVoice voice,
      {required Duration timeout}) async {
    calls++;
    if (throwOnCall) throw StateError('network down');
    return audio;
  }
}

class _FakeSink implements AudioSink {
  final played = <List<int>>[];
  @override
  Future<void> play(List<int> audio) async => played.add(audio);
}
