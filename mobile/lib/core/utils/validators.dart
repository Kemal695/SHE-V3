// =============================================================================
// SHE V3 — Validators
// =============================================================================
// V3-ERROR-CODES §3.
//
// MOB-13: the validators return stable CODES, not English text. The message
// the user sees is resolved through the i18n layer by [localiseValidation]
// (same validation, localised everywhere it is shown). The English fallbacks
// in that mapper cover the brief window before the Localizations delegate
// is mounted.
// =============================================================================

import '../../l10n/app_localizations.dart';

class Validators {
  // ---- Codes (V3-ERROR-CODES §3) ----
  static const emailRequiredCode = 'VALIDATION_EMAIL_REQUIRED';
  static const emailInvalidCode = 'VALIDATION_EMAIL_INVALID';
  static const passwordRequiredCode = 'VALIDATION_PASSWORD_REQUIRED';
  static const passwordMinCode = 'VALIDATION_PASSWORD_WEAK_LENGTH';
  static const passwordUpperCode = 'VALIDATION_PASSWORD_WEAK_UPPER';
  static const passwordLowerCode = 'VALIDATION_PASSWORD_WEAK_LOWER';
  static const passwordDigitCode = 'VALIDATION_PASSWORD_WEAK_DIGIT';
  static const passwordSpecialCode = 'VALIDATION_PASSWORD_WEAK_SPECIAL';
  static const phoneInvalidCode = 'VALIDATION_PHONE_INVALID';

  static String? validateEmail(String? v) {
    if (v == null || v.isEmpty) return emailRequiredCode;
    if (!RegExp(r'^[\w.+-]+@[\w-]+\.[\w.-]+$').hasMatch(v)) return emailInvalidCode;
    return null;
  }

  /// V3-ERROR-CODES §3 — VALIDATION_PASSWORD_WEAK:
  /// min 12 chars, 1 upper, 1 lower, 1 digit, 1 special
  static String? validatePassword(String? v) {
    if (v == null || v.isEmpty) return passwordRequiredCode;
    if (v.length < 12) return passwordMinCode;
    if (!RegExp(r'[A-Z]').hasMatch(v)) return passwordUpperCode;
    if (!RegExp(r'[a-z]').hasMatch(v)) return passwordLowerCode;
    if (!RegExp(r'\d').hasMatch(v)) return passwordDigitCode;
    if (!RegExp(r'[^A-Za-z0-9]').hasMatch(v)) return passwordSpecialCode;
    return null;
  }

  /// V3-ERROR-CODES §3 — VALIDATION_PHONE_INVALID:
  /// Ethiopian: ^(\+251|0)?9\d{8}$
  static String? validatePhone(String? v) {
    if (v == null || v.isEmpty) return null;   // phone optional
    if (!RegExp(r'^(\+251|0)?9\d{8}$').hasMatch(v)) {
      return phoneInvalidCode;
    }
    return null;
  }
}

/// Maps a [Validators] code to the localized, user-facing message.
///
/// `l10n` is nullable (the Localizations delegate is not mounted everywhere —
/// e.g. the first frame of a dialog); the English literals are the same
/// fallback pattern the screens use with `l10n?.key ?? '...'`.
String? localiseValidation(AppLocalizations? l10n, String? code) {
  if (code == null) return null;
  return switch (code) {
    Validators.emailRequiredCode =>
      l10n?.emailRequired ?? 'Email is required',
    Validators.emailInvalidCode =>
      l10n?.emailInvalid ?? 'Enter a valid email address',
    Validators.passwordRequiredCode =>
      l10n?.passwordRequired ?? 'Password required',
    Validators.passwordMinCode =>
      l10n?.pwMinLength ?? 'Min 12 characters',
    Validators.passwordUpperCode =>
      l10n?.pwUpper ?? 'Must contain 1 uppercase',
    Validators.passwordLowerCode =>
      l10n?.pwLower ?? 'Must contain 1 lowercase',
    Validators.passwordDigitCode =>
      l10n?.pwDigit ?? 'Must contain 1 digit',
    Validators.passwordSpecialCode =>
      l10n?.pwSpecial ?? 'Must contain 1 special char',
    Validators.phoneInvalidCode =>
      l10n?.invalidPhone ?? 'Ethiopian phone format: +2519XXXXXXXX or 09XXXXXXXX',
    _ => code,
  };
}
