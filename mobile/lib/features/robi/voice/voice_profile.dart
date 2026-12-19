/// Voice selection for Robi: a male voice, chosen from what the device has.
///
/// The customer's point is simple and correct: Robi is a boy's name, and the
/// assistant speaks in a woman's voice. That is a mismatch the user hears on
/// every single answer, and it makes the persona feel wrong even when the
/// answer is right.
///
/// What the platform gives us, honestly:
///
/// * Android's TTS engine does **not** expose gender in its voice list. It
///   exposes a name (`en-us-x-tpd-local`), a locale and a quality. Gender is
///   inferred from the voice name, or chosen by the user.
/// * Some devices ship only one or two voices for a locale, often female.
///   When that happens the correct fix is to install a male voice pack
///   (Google: Settings > Accessibility > Text-to-speech > Speech Services by
///   Google > Install voice data), not to pitch a female voice down.
/// * `flutter_tts` exposes `getVoices` as maps of `name`/`locale`; the app
///   should treat that as the source of truth and use this selector to rank
///   it, with a settings row that lets the user hear and pick a voice.
///
/// The selector therefore returns a [VoiceProfile] that always says what it
/// did: a real male voice, a male voice that needs installing, or — only
/// when no male voice exists anywhere — a documented pitch-shifted fallback.
library;

enum VoiceGender { male, female, unspecified }

/// One voice as the platform reports it. [gender] is optional: Android gives
/// no gender metadata, so the selector infers it from [name] when it is left
/// as [VoiceGender.unspecified].
class VoiceInfo {
  const VoiceInfo({
    required this.id,
    required this.name,
    required this.locale,
    this.gender = VoiceGender.unspecified,
    this.installed = true,
    this.networkRequired = false,
  });

  final String id;
  final String name;
  final String locale;
  final VoiceGender gender;
  final bool installed;

  /// True for cloud voices: they fail offline and add latency. A smart-home
  /// assistant that must answer with the internet down should avoid them.
  final bool networkRequired;

  @override
  String toString() => 'VoiceInfo($name, $locale)';
}

/// The chosen voice plus the synthesis settings that make it sound right.
class VoiceProfile {
  const VoiceProfile({
    required this.voice,
    required this.pitch,
    required this.rate,
    required this.volume,
    required this.needsVoiceInstall,
    required this.pitchShifted,
    required this.reason,
  });

  final VoiceInfo voice;
  final double pitch;
  final double rate;
  final double volume;

  /// True when the device has a male voice that is not installed/offline, or
  /// no male voice at all. The settings screen shows the install hint then.
  final bool needsVoiceInstall;

  /// True only in the documented fallback (no male voice exists). A lowered
  /// female voice is NOT a male voice; it is a stopgap until a voice pack is
  /// installed.
  final bool pitchShifted;

  /// Why this voice was chosen — logged, and shown in settings.
  final String reason;

  /// Stable value to persist; empty when the platform default is used.
  String get voiceId => voice.id;

  String get label =>
      voice.name.isEmpty ? 'Platform default' : '${voice.name} (${voice.locale})';

  @override
  String toString() => 'VoiceProfile(${voice.name}, pitch=$pitch, '
      'needsVoiceInstall=$needsVoiceInstall, pitchShifted=$pitchShifted)';
}

class VoiceSelector {
  const VoiceSelector({
    this.locale = 'en-US',
    this.preferredGender = VoiceGender.male,
    this.malePitch = 1.0,
    this.fallbackPitch = 0.85,
    this.rate = 0.95,
    this.volume = 1.0,
  });

  /// The assistant's speaking locale. The app speaks English, so `en-US`.
  final String locale;

  /// What the persona calls for. Robi is male, so male.
  final VoiceGender preferredGender;

  /// A male engine voice at its natural pitch.
  final double malePitch;

  /// The documented stopgap when no male voice exists at all.
  final double fallbackPitch;

  final double rate;
  final double volume;

  /// Names that reliably mark a male voice across common engines. Used only
  /// when the platform reports no gender. Matched as substrings, so they are
  /// real names, not fragments (`man` would also match `Samantha`).
  static const Set<String> maleNameHints = {
    'alex',
    'aaron',
    'adam',
    'andrew',
    'arthur',
    'brian',
    'christopher',
    'daniel',
    'david',
    'eric',
    'fred',
    'guy',
    'jack',
    'james',
    'kevin',
    'mark',
    'oliver',
    'ryan',
    'tom',
  };

  /// Names that reliably mark a female voice.
  static const Set<String> femaleNameHints = {
    'samantha',
    'victoria',
    'karen',
    'moira',
    'tessa',
    'fiona',
    'serena',
    'catherine',
    'zira',
    'susan',
    'hazel',
  };

  /// Generic words that name a gender. Exact tokens only, never substrings.
  static const Set<String> maleWords = {'male', 'man', 'boy'};
  static const Set<String> femaleWords = {'female', 'woman', 'girl'};

  /// Picks the best voice. [preferredVoiceId] honours an explicit user choice
  /// from settings (the user is allowed to pick any voice, including a
  /// female one); otherwise the male-preferred ranking decides.
  VoiceProfile select(List<VoiceInfo> voices, {String? preferredVoiceId}) {
    if (voices.isEmpty) {
      return VoiceProfile(
        voice: VoiceInfo(id: '', name: 'Platform default', locale: locale),
        pitch: fallbackPitch,
        rate: rate,
        volume: volume,
        needsVoiceInstall: true,
        pitchShifted: true,
        reason: 'the device reported no voices',
      );
    }

    if (preferredVoiceId != null && preferredVoiceId.isNotEmpty) {
      for (final voice in voices) {
        if (voice.id == preferredVoiceId) {
          final male = genderOf(voice) == VoiceGender.male;
          return VoiceProfile(
            voice: voice,
            pitch: male ? malePitch : fallbackPitch,
            rate: rate,
            volume: volume,
            needsVoiceInstall: !male,
            pitchShifted: !male,
            reason: male
                ? 'user-selected male voice'
                : 'user-selected voice (not male)',
          );
        }
      }
    }

    final ranked = voices.map((v) => MapEntry(v, _score(v))).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final best = ranked.first;
    final gender = genderOf(best.key);
    final male = gender == VoiceGender.male;
    final usableOffline = best.key.installed && !best.key.networkRequired;

    return VoiceProfile(
      voice: best.key,
      pitch: male ? malePitch : fallbackPitch,
      rate: rate,
      volume: volume,
      needsVoiceInstall: !male || !usableOffline,
      pitchShifted: !male,
      reason: !male
          ? 'no male voice on this device — install a male voice pack'
          : !usableOffline
              ? 'male voice found, but it is not installed for offline use'
              : 'male voice, available offline',
    );
  }

  /// Gender as reported, else inferred from the voice name.
  static VoiceGender genderOf(VoiceInfo voice) {
    if (voice.gender != VoiceGender.unspecified) return voice.gender;
    return inferGender(voice.name);
  }

  /// Name heuristic. Returns unspecified when the name says nothing, so the
  /// caller can prefer a voice with an explicit gender.
  ///
  /// Female names are tested first: `Samantha` contains the fragment `man`,
  /// so a male-first substring test would call her a man. Generic words
  /// (`man`, `woman`) are exact tokens only.
  static VoiceGender inferGender(String name) {
    final lower = name.toLowerCase();
    final tokens = lower
        .split(RegExp(r'[^a-z]+'))
        .where((token) => token.isNotEmpty)
        .toSet();

    final femaleName = femaleNameHints.any((hint) => lower.contains(hint));
    if (femaleName || tokens.any(femaleWords.contains)) {
      return VoiceGender.female;
    }
    final maleName = maleNameHints.any((hint) => lower.contains(hint));
    if (maleName || tokens.any(maleWords.contains)) return VoiceGender.male;
    return VoiceGender.unspecified;
  }

  double _score(VoiceInfo voice) {
    var score = 0.0;
    switch (genderOf(voice)) {
      case VoiceGender.male:
        score += 100;
        break;
      case VoiceGender.unspecified:
        score += 20;
        break;
      case VoiceGender.female:
        score -= 200;
        break;
    }
    if (voice.installed) score += 30;
    if (voice.networkRequired) score -= 60;

    final language = locale.split(RegExp('[-_]')).first.toLowerCase();
    final voiceLanguage =
        voice.locale.split(RegExp('[-_]')).first.toLowerCase();
    if (_sameLocale(voice.locale)) {
      score += 40;
    } else if (voiceLanguage == language) {
      score += 20;
    } else {
      score -= 30;
    }
    return score;
  }

  bool _sameLocale(String voiceLocale) {
    String norm(String s) => s.toLowerCase().replaceAll('_', '-');
    final a = norm(locale).split('-');
    final b = norm(voiceLocale).split('-');
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
