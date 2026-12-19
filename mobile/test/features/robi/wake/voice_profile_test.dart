import 'package:flutter_test/flutter_test.dart';
import 'package:she_mobile/features/robi/voice/voice_profile.dart';

void main() {
  const selector = VoiceSelector(locale: 'en-US');

  // A realistic Android voice list: the engine reports name + locale, no
  // gender. Some names are obvious, some are opaque engine IDs.
  const voices = [
    VoiceInfo(id: 'en-us-x-tpf-local', name: 'en-us-x-tpf-local', locale: 'en-US'),
    VoiceInfo(
      id: 'en-us-x-tpd-local',
      name: 'en-us-x-tpd-local',
      locale: 'en-US',
      gender: VoiceGender.male,
    ),
    VoiceInfo(id: 'en-us-female-1', name: 'Samantha', locale: 'en-US'),
    VoiceInfo(id: 'en-gb-male-1', name: 'Daniel', locale: 'en-GB'),
    VoiceInfo(
      id: 'en-us-network-male',
      name: 'en-us-network-male',
      locale: 'en-US',
      gender: VoiceGender.male,
      installed: false,
      networkRequired: true,
    ),
  ];

  group('choosing a male voice', () {
    test('picks a male voice over a female one', () {
      final profile = selector.select(voices);
      expect(VoiceSelector.genderOf(profile.voice), VoiceGender.male);
      expect(profile.pitchShifted, isFalse);
      expect(profile.needsVoiceInstall, isFalse);
      expect(profile.pitch, 1.0);
    });

    test('prefers the installed male voice over the network male voice', () {
      final profile = selector.select(voices);
      expect(profile.voice.id, 'en-us-x-tpd-local');
      expect(profile.voice.networkRequired, isFalse);
    });

    test('infers gender from a name when the platform does not say', () {
      expect(VoiceSelector.inferGender('Daniel'), VoiceGender.male);
      expect(VoiceSelector.inferGender('Samantha'), VoiceGender.female);
      expect(VoiceSelector.inferGender('en-us-x-tpf-local'), VoiceGender.unspecified);
    });

    test('prefers the exact locale over the same language', () {
      final profile = selector.select(const [
        VoiceInfo(id: 'gb', name: 'Daniel', locale: 'en-GB'),
        VoiceInfo(id: 'us', name: 'Mark', locale: 'en-US'),
      ]);
      expect(profile.voice.id, 'us');
    });

    test('a male voice that is not installed flags the install hint', () {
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
      expect(profile.voice.id, 'net');
      expect(profile.needsVoiceInstall, isTrue);
      expect(profile.pitchShifted, isFalse);
    });
  });

  group('when the device has no male voice', () {
    test('falls back, flags the install, and pitch-shifts honestly', () {
      final profile = selector.select(const [
        VoiceInfo(id: 'f1', name: 'Samantha', locale: 'en-US'),
        VoiceInfo(id: 'f2', name: 'Karen', locale: 'en-US'),
      ]);
      expect(profile.voice.id, isNotNull);
      expect(profile.needsVoiceInstall, isTrue);
      expect(profile.pitchShifted, isTrue);
      expect(profile.pitch, 0.85);
      expect(profile.reason, contains('male voice pack'));
    });

    test('an empty voice list still returns a usable profile', () {
      final profile = selector.select(const []);
      expect(profile.needsVoiceInstall, isTrue);
      expect(profile.pitchShifted, isTrue);
      expect(profile.voiceId, isEmpty);
    });
  });

  group('an explicit user choice', () {
    test('honours a saved female voice, and says it is not male', () {
      final profile = selector.select(voices, preferredVoiceId: 'en-us-female-1');
      expect(profile.voice.id, 'en-us-female-1');
      expect(profile.pitchShifted, isTrue);
      expect(profile.needsVoiceInstall, isTrue);
      expect(profile.reason, contains('user-selected'));
    });

    test('ignores a saved id the device no longer has', () {
      final profile = selector.select(voices, preferredVoiceId: 'gone-voice');
      expect(VoiceSelector.genderOf(profile.voice), VoiceGender.male);
    });
  });

  group('the profile the app applies', () {
    test('exposes a stable id and a human label', () {
      final profile = selector.select(voices);
      expect(profile.voiceId, profile.voice.id);
      expect(profile.label, contains('en-US'));
    });

    test('keeps the persona settings stable', () {
      final profile = selector.select(voices);
      expect(profile.rate, 0.95);
      expect(profile.volume, 1.0);
    });
  });
}
