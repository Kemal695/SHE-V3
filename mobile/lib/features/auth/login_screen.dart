// =============================================================================
// SHE V3 — Login Screen (branded, matches the approved SHE login mockup)
// =============================================================================
// Dark branded auth screen:
//   SHE logo -> "Welcome Home" -> label-less email / password fields ->
//   "Forgot password?" -> "Sign In" -> "or continue with" (only when at
//   least one social provider is usable in this build) ->
//   "Create account" outline -> footer.
//
// PRESERVED from the previous implementation (do not remove):
//   * _submit() -> authServiceProvider.login(), then context.go('/dashboard').
//   * Validators.validateEmail / the required-password check.
//   * _parseError() mapping (401 / 429 / socket) to human messages.
//   * PopScope(canPop: false) so Back exits instead of popping to splash.
//   * The Server settings entry point — the ONLY pre-auth way to fix a wrong
//     server URL (Settings sits behind the auth redirect).
//   * Keyboard safety: resizeToAvoidBottomInset + a scrollable min-height body.
//
// The screen follows the app's light/dark setting:
//   * DARK  -> exactly the approved mockup (Deep Navy #0B1D37, glowing logo with
//             white window panes, white heading, sky-blue Sign In with a glow).
//   * LIGHT -> the light palette with the navy-window logo variant
//             (she_logo_light.png), because white panes vanish on white.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/she_colors.dart';
import '../../core/constants/api_constants.dart';
import '../../core/network/api_error.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/logging/app_logger.dart';
import '../../core/utils/validators.dart';
import '../../l10n/app_localizations.dart';
import '../../core/network/base_url_provider.dart';
import '../../core/storage/secure_storage.dart';
import '../settings/server_settings_dialog.dart';
import '../auth/auth_service.dart';

class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen>
    with SingleTickerProviderStateMixin {
  final _formKey = GlobalKey<FormState>();
  final _emailCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _isLoading = false;
  bool _obscurePassword = true;

  /// "Remember me": persists the email + password in encrypted storage so the
  /// next launch is prefilled. Off by default — saving a password is the
  /// customer's choice, never an assumption.
  bool _rememberMe = false;
  String? _errorMessage;
  late AnimationController _fadeController;
  late Animation<double> _fadeAnimation;

  @override
  void initState() {
    super.initState();
    _fadeController = AnimationController(
      duration: const Duration(milliseconds: 600),
      vsync: this,
    );
    _fadeAnimation = CurvedAnimation(
      parent: _fadeController,
      curve: Curves.easeOut,
    );
    _fadeController.forward();
    _loadSavedCredentials();
  }

  /// Prefill from the "remember me" slot, if the customer opted in last time.
  /// A keychain failure (locked device, reinstall, corrupt entry) must never
  /// block signing in — it just means the fields start empty.
  Future<void> _loadSavedCredentials() async {
    try {
      final email = await SecureStorage.getSavedEmail();
      if (email == null || email.isEmpty) return;
      final password = await SecureStorage.getSavedPassword();
      if (!mounted) return;
      setState(() {
        _rememberMe = true;
        _emailCtrl.text = email;
        if (password != null && password.isNotEmpty) {
          _passwordCtrl.text = password;
        }
      });
    } catch (_) {
      // Ignored on purpose: see the contract above.
    }
  }

  /// Write or clear the saved credentials for the current box state.
  ///
  /// The text is PASSED IN, not read from the controllers: a successful login
  /// bumps the session epoch, which rebuilds the router and disposes this
  /// screen before the `await` returns. Reading `_emailCtrl.text` after that
  /// would touch a disposed controller and silently lose the saved login.
  Future<void> _persistRememberMe(String email, String password) async {
    try {
      if (_rememberMe) {
        await SecureStorage.saveCredentials(email, password);
      } else {
        await SecureStorage.clearCredentials();
      }
    } catch (_) {
      // The session is already established; a storage hiccup is not fatal.
    }
  }

  /// Hand the post-login navigation to the router — do NOT navigate directly.
  ///
  /// `AuthService.login()` sets `accessTokenProvider`; the router listens to it
  /// (`refreshListenable`) and its redirect guard moves an authenticated user
  /// off `/login` to `/dashboard`. Calling `context.go('/dashboard')` here as
  /// well issued a SECOND navigation in the same frame. With
  /// `StatefulShellRoute.indexedStack` the shell was then built, deactivated
  /// and re-activated within one frame, which threw
  /// `Null check operator used on a null value` from `StatefulElement.activate`
  /// — the black "Something went wrong" screen right after logout -> login.
  ///
  /// The redirect is the single source of truth. The post-frame fallback only
  /// exists so a future change to the guard cannot leave the customer stranded
  /// on a login screen they have already passed; by the next frame the redirect
  /// has already run, so it can no longer race it.
  void _leaveLoginScreen() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      try {
        if (GoRouterState.of(context).matchedLocation == '/login') {
          context.go('/dashboard');
        }
      } catch (_) {
        // No router in scope (e.g. a widget test pumping the screen alone).
        // The redirect guard still handles navigation in the real app.
      }
    });
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passwordCtrl.dispose();
    _fadeController.dispose();
    super.dispose();
  }

  /// Entry point for every sign-in trigger (button tap, keyboard "done").
  ///
  /// Wraps [_submitInner] so that NOTHING can fail silently. A throw before the
  /// try block used to escape into `PlatformDispatcher.onError`, which returns
  /// true in release builds and logs through a no-op — the customer saw a dead
  /// Sign In button with no message, no spinner and no request.
  Future<void> _submit({String? mfaCode}) async {
    try {
      await _submitInner(mfaCode: mfaCode);
    } catch (e, st) {
      appLogger.e('login submit failed: $e', error: e, stackTrace: st);
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = e.toString();
      });
    }
  }

  Future<void> _submitInner({String? mfaCode}) async {
    final l10n = AppLocalizations.of(context);

    // Snapshot the text BEFORE awaiting: a successful sign-in swaps the router
    // and disposes this screen, so the controllers are dead by the time the
    // remaining awaits complete.
    final email = _emailCtrl.text.trim();
    final password = _passwordCtrl.text;

    // Validate the two fields DIRECTLY, and use the Form only as a secondary
    // reporter. `_formKey.currentState!` used to be the sole gate: when that
    // state was detached the null-check threw inside the tap handler and the
    // button did nothing at all. The validators are the source of truth; the
    // Form is only a display surface.
    final emailError = localiseValidation(
      l10n,
      Validators.validateEmail(email),
    );
    final passwordError = password.isEmpty
        ? (l10n?.passwordRequired ?? 'Password required')
        : null;

    // Paint the inline errors under the fields (best effort — a detached Form
    // must not stop the sign-in attempt).
    _formKey.currentState?.validate();

    if (emailError != null || passwordError != null) {
      setState(() => _errorMessage = emailError ?? passwordError);
      return;
    }

    // Dismiss keyboard
    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await ref.read(authServiceProvider).login(
            email: email,
            password: password,
            mfaCode: mfaCode,
          );
      await _persistRememberMe(email, password);
      _leaveLoginScreen();
    } catch (e) {
      // Branch on the server's error CODE, not on the exception text: Dio's
      // message carries the status but not the body, so matching on
      // 'AUTH_MFA_REQUIRED' in e.toString() never worked and the user was told
      // "invalid email or password" while their password was fine.
      final code = apiErrorCode(e);

      if (code == 'AUTH_MFA_REQUIRED' && mfaCode == null) {
        if (mounted) {
          setState(() => _isLoading = false);
          final entered = await _askForMfaCode();
          if (entered != null && entered.isNotEmpty) {
            await _submit(mfaCode: entered);
            return;
          }
        }
        return;
      }

      if (mounted) {
        final l10n = AppLocalizations.of(context);
        setState(() {
          if (code == 'AUTH_MFA_INVALID') {
            _errorMessage = l10n?.mfaCodeInvalidApp ??
                'That code did not match. Check your authenticator app and try '
                    'the next code.';
          } else if (code == 'AUTH_INVALID_CREDENTIALS') {
            _errorMessage =
                l10n?.invalidCredentials ?? 'Invalid email or password';
          } else {
            _errorMessage =
                _parseError(e.toString(), AppLocalizations.of(context));
          }
        });
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// Code prompt shown only when the server says MFA is required.
  ///
  /// Accepts BOTH a 6-digit authenticator (TOTP) code and a 10-character
  /// single-use recovery code — the server decides which one it is, so the
  /// field must not be locked to a numeric keyboard or a 6-char limit. A user
  /// who lost their phone relies on the recovery code path to get back in.
  Future<String?> _askForMfaCode() {
    final controller = TextEditingController();
    final l10n = AppLocalizations.of(context);
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n?.twoFactorAuth ?? 'Two-factor authentication'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              l10n?.mfaPromptBody ??
                  'Enter the 6-digit code from your authenticator app, or a '
                      '10-character recovery code if you no longer have the app.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: TextInputType.text,
              textCapitalization: TextCapitalization.none,
              autocorrect: false,
              enableSuggestions: false,
              maxLength: 16,
              decoration: InputDecoration(
                labelText: l10n?.mfaCodeLabel ?? 'Code or recovery code',
                counterText: '',
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(l10n?.signIn ?? 'Sign in'),
          ),
        ],
      ),
    );
  }

  /// Password reset: ask for the email, then set a new password.
  ///
  /// The server returns the reset token in the response because this deployment
  /// has no mailer configured. With SMTP configured the token is emailed and the
  /// response is empty — then this screen would say "check your email" and stop.
  Future<void> _forgotPassword() async {
    final l10n = AppLocalizations.of(context);
    final email = await _promptText(
      title: l10n?.resetPasswordTitle ?? 'Reset your password',
      label: l10n?.email ?? 'Email',
      initial: _emailCtrl.text.trim(),
      keyboard: TextInputType.emailAddress,
      hint: l10n?.resetEmailHint ?? 'The email you signed up with',
    );
    if (email == null || email.isEmpty) return;

    setState(() => _isLoading = true);
    try {
      final token =
          await ref.read(authServiceProvider).requestPasswordReset(email);
      if (!mounted) return;

      if (token == null) {
        // Emailed (or the address is unknown — the server does not say which).
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(l10n?.resetLinkSent ??
                'If that email has an account, a reset link is on its way.'),
          ),
        );
        return;
      }

      final newPassword = await _promptNewPassword();
      if (newPassword == null || newPassword.isEmpty) return;

      await ref
          .read(authServiceProvider)
          .confirmPasswordReset(token, newPassword);
      if (!mounted) return;
      _passwordCtrl.text = newPassword;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text(l10n?.passwordChanged ??
                'Password changed — you can sign in now.')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMessage = apiErrorMessage(e));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  /// New password prompt — asked TWICE.
  ///
  /// A single field means a typo becomes a password nobody knows, which is the
  /// same dead end the user is already in. The dialog validates in place (length,
  /// policy, match) so the mistake is visible before the request is sent.
  Future<String?> _promptNewPassword() {
    final first = TextEditingController();
    final second = TextEditingController();
    String? localError;
    final l10n = AppLocalizations.of(context);

    return showDialog<String>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setDialogState) => AlertDialog(
          title: Text(l10n?.chooseNewPassword ?? 'Choose a new password'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: first,
                autofocus: true,
                obscureText: true,
                decoration: InputDecoration(
                    labelText: l10n?.newPassword ?? 'New password'),
              ),
              TextField(
                controller: second,
                obscureText: true,
                decoration: InputDecoration(
                    labelText: l10n?.confirmPassword ?? 'Confirm password'),
              ),
              const SizedBox(height: 8),
              Text(
                l10n?.passwordPolicyHint ??
                    'At least 12 characters, with uppercase, lowercase, a number '
                        'and a symbol.',
                style: TextStyle(
                  fontSize: 12,
                  color: V3Colors.textSecondary,
                ),
              ),
              if (localError != null) ...[
                const SizedBox(height: 6),
                Text(
                  localError!,
                  style: TextStyle(fontSize: 12, color: V3Colors.error),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: Text(l10n?.cancel ?? 'Cancel'),
            ),
            ElevatedButton(
              onPressed: () {
                final a = first.text;
                final b = second.text;
                String? problem;
                if (a.length < 12) {
                  problem = l10n?.pwRuleLength ??
                      'Password must be at least 12 characters';
                } else if (!RegExp(r'[A-Z]').hasMatch(a)) {
                  problem = l10n?.pwRuleUppercase ??
                      'Password must contain an uppercase letter';
                } else if (!RegExp(r'[a-z]').hasMatch(a)) {
                  problem = l10n?.pwRuleLowercase ??
                      'Password must contain a lowercase letter';
                } else if (!RegExp(r'\d').hasMatch(a)) {
                  problem =
                      l10n?.pwRuleNumber ?? 'Password must contain a number';
                } else if (!RegExp(r'[^A-Za-z0-9]').hasMatch(a)) {
                  problem =
                      l10n?.pwRuleSymbol ?? 'Password must contain a symbol';
                } else if (a != b) {
                  problem =
                      l10n?.pwRuleMismatch ?? 'The two passwords do not match';
                }
                if (problem != null) {
                  setDialogState(() => localError = problem);
                  return;
                }
                Navigator.of(dialogContext).pop(a);
              },
              child: Text(l10n?.setPassword ?? 'Set password'),
            ),
          ],
        ),
      ),
    );
  }

  /// One-field prompt, used by the reset flow.
  Future<String?> _promptText({
    required String title,
    required String label,
    String initial = '',
    String? hint,
    bool obscure = false,
    TextInputType? keyboard,
  }) {
    final controller = TextEditingController(text: initial);
    final l10n = AppLocalizations.of(context);
    return showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: obscure,
          keyboardType: keyboard,
          decoration: InputDecoration(labelText: label, helperText: hint),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n?.cancel ?? 'Cancel'),
          ),
          ElevatedButton(
            onPressed: () =>
                Navigator.of(dialogContext).pop(controller.text.trim()),
            child: Text(l10n?.continueLabel ?? 'Continue'),
          ),
        ],
      ),
    );
  }

  String _parseError(String error, AppLocalizations? l10n) {
    if (error.contains('401')) {
      return l10n?.invalidCredentials ?? 'Invalid email or password';
    }
    if (error.contains('429')) {
      return l10n?.tooManyAttempts ?? 'Too many attempts. Try again later.';
    }
    if (error.contains('SocketException') ||
        error.contains('HandshakeException')) {
      return l10n?.cannotReachServer ??
          'Cannot reach server. Check your connection.';
    }
    return l10n?.loginFailed ?? 'Login failed. Please try again.';
  }

  Future<void> _socialSignIn(String provider) async {
    if (_isLoading) return;
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final auth = ref.read(authServiceProvider);
      if (provider == 'Google') {
        await auth.loginWithGoogle();
      } else {
        await auth.loginWithApple();
      }
      if (mounted) _leaveLoginScreen();
    } catch (e) {
      setState(() => _errorMessage =
          _socialError(provider, e, AppLocalizations.of(context)));
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  String _socialError(String provider, Object e, AppLocalizations? l10n) {
    final s = e.toString().toLowerCase();
    if (s.contains('cancel')) {
      return l10n?.socialCancelled(provider) ?? '$provider sign-in cancelled';
    }
    if (s.contains('503') || s.contains('not configured')) {
      return l10n?.socialNotAvailable(provider) ??
          '$provider sign-in is not available on this server';
    }
    if (s.contains('socket') || s.contains('timeout')) {
      return l10n?.cannotReachServer ??
          'Cannot reach server. Check your connection.';
    }
    return l10n?.socialFailed(provider) ??
        '$provider sign-in failed. Please try again.';
  }

  @override
  Widget build(BuildContext context) {
    // Follow the app's light/dark setting so dark mode matches the approved
    // mockup and light mode uses the light palette.
    final p = context.sheColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final l10n = AppLocalizations.of(context);

    // Social sign-in availability: render each provider only when this build
    // can actually complete its flow — a button that is guaranteed to fail is
    // worse than no button.
    //   Google: needs the OAuth web client ID baked in at build time
    //   (--dart-define=GOOGLE_SERVER_CLIENT_ID=...). Without it the native SDK
    //   opens the account picker but never returns an ID token, which surfaces
    //   as the confusing "Google did not return an ID token" error.
    //   Apple: works out of the box only on iOS. On Android sign_in_with_apple
    //   needs webAuthenticationOptions (a Services ID plus a redirect domain)
    //   which this build does not configure.
    final googleReady = ApiConstants.googleServerClientId.isNotEmpty;
    final appleReady = Theme.of(context).platform == TargetPlatform.iOS;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        // Prevent navigating back — stay on login.
      },
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        // Light status-bar icons on navy, dark icons on the light palette.
        value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
        child: Scaffold(
          resizeToAvoidBottomInset: true,
          backgroundColor: p.background,
          body: SafeArea(
            child: FadeTransition(
              opacity: _fadeAnimation,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    // Always scrollable — prevents overflow when keyboard appears
                    physics: const ClampingScrollPhysics(),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 28,
                          vertical: V3Spacing.lg,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const SizedBox(height: 24),

                            // ---- Logo (wordmark lives in the footer) ----
                            const Center(child: _LoginLogo()),

                            const SizedBox(height: 26),

                            // ---- Heading ----
                            Text(
                              l10n?.welcomeHome ?? 'Welcome Home',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 30,
                                height: 1.1,
                                fontWeight: FontWeight.w700,
                                color: p.ink,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              l10n?.signInSubtitle ??
                                  'Sign in to control your home',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 14,
                                color: p.text2,
                              ),
                            ),

                            const SizedBox(height: 30),

                            // ---- Form ----
                            Form(
                              key: _formKey,
                              // Without this, validation errors persist after the
                              // user fixes the field — the screen showed
                              // "Password required" and "must be at least 12
                              // characters" while a 14-character password sat in
                              // the box, which reads as "your password is wrong".
                              autovalidateMode:
                                  AutovalidateMode.onUserInteraction,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _LoginField(
                                    controller: _emailCtrl,
                                    icon: Icons.mail_outline,
                                    hint: l10n?.emailAddressHint ??
                                        'Email address',
                                    enabled: !_isLoading,
                                    keyboardType: TextInputType.emailAddress,
                                    textInputAction: TextInputAction.next,
                                    // MOB-13: validateEmail returns a code;
                                    // localiseValidation maps it to l10n text.
                                    validator: (v) => localiseValidation(
                                        l10n, Validators.validateEmail(v)),
                                  ),
                                  const SizedBox(height: 14),
                                  _LoginField(
                                    controller: _passwordCtrl,
                                    icon: Icons.lock_outline,
                                    hint: l10n?.password ?? 'Password',
                                    enabled: !_isLoading,
                                    obscure: _obscurePassword,
                                    textInputAction: TextInputAction.done,
                                    onSubmitted: (_) => _submit(),
                                    validator: (v) => v == null || v.isEmpty
                                        ? l10n?.passwordRequired ??
                                            'Password required'
                                        : null,
                                    trailing: IconButton(
                                      icon: Icon(
                                        _obscurePassword
                                            ? Icons.visibility_off_outlined
                                            : Icons.visibility_outlined,
                                        size: 18,
                                      ),
                                      color: p.dim,
                                      onPressed: () => setState(() =>
                                          _obscurePassword = !_obscurePassword),
                                    ),
                                  ),

                                  // Error
                                  if (_errorMessage != null) ...[
                                    const SizedBox(height: 10),
                                    Text(
                                      _errorMessage!,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w500,
                                        color: p.errorAlt,
                                      ),
                                    ),
                                  ],

                                  const SizedBox(height: 10),

                                  // ---- Remember me + Forgot password ----
                                  // Same row so the two secondary actions do not
                                  // add a second block of vertical space above
                                  // the primary button.
                                  Row(
                                    children: [
                                      Expanded(
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          onTap: _isLoading
                                              ? null
                                              : () => setState(() =>
                                                  _rememberMe = !_rememberMe),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                                vertical: 6),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                SizedBox(
                                                  height: 24,
                                                  width: 24,
                                                  child: Checkbox(
                                                    value: _rememberMe,
                                                    onChanged: _isLoading
                                                        ? null
                                                        : (v) => setState(() =>
                                                            _rememberMe =
                                                                v ?? false),
                                                    activeColor: p.primary,
                                                    side: BorderSide(
                                                      color: p.dim,
                                                      width: 1.6,
                                                    ),
                                                    materialTapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                    visualDensity:
                                                        VisualDensity.compact,
                                                  ),
                                                ),
                                                const SizedBox(width: 8),
                                                Flexible(
                                                  child: Text(
                                                    l10n?.rememberMe ??
                                                        'Remember me',
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: TextStyle(
                                                      fontSize: 13,
                                                      fontWeight:
                                                          FontWeight.w500,
                                                      color: p.dim,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      // Forgot password — a real button, not a
                                      // bare Text: a Text with a
                                      // GestureDetector gives a tiny hit area
                                      // and no affordance, and the user
                                      // reported "there is no reset button".
                                      TextButton(
                                        onPressed:
                                            _isLoading ? null : _forgotPassword,
                                        style: TextButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          minimumSize: const Size(0, 36),
                                          tapTargetSize:
                                              MaterialTapTargetSize.padded,
                                        ),
                                        child: Text(
                                          l10n?.forgotPassword ??
                                              'Forgot password?',
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: p.primary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),

                                  const SizedBox(height: 18),

                                  // ---- Primary button ----
                                  SizedBox(
                                    height: 54,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: p.primary,
                                        borderRadius: BorderRadius.circular(14),
                                        boxShadow: [
                                          BoxShadow(
                                            color: p.primary.withValues(
                                                alpha: isDark ? 0.45 : 0.25),
                                            blurRadius: 26,
                                            spreadRadius: -4,
                                            offset: const Offset(0, 6),
                                          ),
                                        ],
                                      ),
                                      child: Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          onTap: _isLoading ? null : _submit,
                                          child: Center(
                                            child: _isLoading
                                                ? const SizedBox(
                                                    height: 22,
                                                    width: 22,
                                                    child:
                                                        CircularProgressIndicator(
                                                      strokeWidth: 2,
                                                      color: Colors.white,
                                                    ),
                                                  )
                                                : Text(
                                                    l10n?.signIn ?? 'Sign In',
                                                    style: const TextStyle(
                                                      fontSize: 16,
                                                      fontWeight:
                                                          FontWeight.w700,
                                                      color: Colors.white,
                                                    ),
                                                  ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            const SizedBox(height: 26),

                            // ---- or continue with (configured providers only) ----
                            if (googleReady || appleReady) ...[
                              Row(
                                children: [
                                  Expanded(
                                    child: Divider(height: 1, color: p.border),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    child: Text(
                                      l10n?.orContinueWith ?? 'or continue with',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: p.dim,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: Divider(height: 1, color: p.border),
                                  ),
                                ],
                              ),

                              const SizedBox(height: 18),

                              // ---- Google / Apple (each only when usable) ----
                              Row(
                                children: [
                                  if (googleReady)
                                    Expanded(
                                      child: _SocialButton(
                                        label: 'Google',
                                        glyph: const _GoogleGlyph(),
                                        onTap: _isLoading
                                            ? null
                                            : () => _socialSignIn('Google'),
                                      ),
                                    ),
                                  if (googleReady && appleReady)
                                    const SizedBox(width: 12),
                                  if (appleReady)
                                    Expanded(
                                      child: _SocialButton(
                                        label: 'Apple',
                                        glyph: Icon(Icons.apple,
                                            size: 20, color: p.ink),
                                        onTap: _isLoading
                                            ? null
                                            : () => _socialSignIn('Apple'),
                                      ),
                                    ),
                                ],
                              ),
                            ],

                            const SizedBox(height: 14),

                            // ---- Create account ----
                            SizedBox(
                              height: 52,
                              child: OutlinedButton.icon(
                                onPressed: _isLoading
                                    ? null
                                    : () => context.go('/register'),
                                icon:
                                    const Icon(Icons.person_outline, size: 18),
                                label: Text(
                                  l10n?.createAccount ?? 'Create account',
                                  style: const TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: p.ink,
                                  side: BorderSide(color: p.borderStrong),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(14),
                                  ),
                                ),
                              ),
                            ),

                            const SizedBox(height: 44),

                            // ---- Footer ----
                            Text(
                              l10n?.footerBrand ?? 'Smart Home Ethiopia • SHE',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: p.dim,
                              ),
                            ),

                            // Pre-auth server recovery — kept subtle.
                            Center(
                              child: TextButton.icon(
                                onPressed: () =>
                                    showServerSettingsDialog(context, ref),
                                icon: const Icon(Icons.dns, size: 14),
                                style: TextButton.styleFrom(
                                  foregroundColor: p.dim,
                                  minimumSize: Size.zero,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                label: Text(
                                  l10n?.serverLabel(
                                          ref.watch(apiBaseUrlProvider)) ??
                                      'Server: ${ref.watch(apiBaseUrlProvider)}',
                                  style: const TextStyle(fontSize: 11),
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),

                            // LOCAL-FIRST escape hatch (2026-10-28): if the
                            // backend is down this screen can never be
                            // completed, so offer direct Wi-Fi control instead
                            // of leaving the user stuck at a login form.
                            Center(
                              child: TextButton.icon(
                                onPressed: () => context.go('/local'),
                                icon: Icon(
                                  Icons.wifi_tethering,
                                  size: 14,
                                  color: p.primary,
                                ),
                                style: TextButton.styleFrom(
                                  foregroundColor: p.primary,
                                  minimumSize: Size.zero,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 4,
                                  ),
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                label: Text(
                                  l10n?.localControlNoInternet ??
                                      'Local control (no internet)',
                                  style: const TextStyle(fontSize: 11),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Official SHE logo with a soft brand glow.
class _LoginLogo extends StatelessWidget {
  const _LoginLogo();

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: 108,
      height: 108,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color:
                const Color(0xFF56B4FA).withValues(alpha: isDark ? 0.45 : 0.22),
            blurRadius: 54,
            spreadRadius: -8,
          ),
        ],
      ),
      child: Image.asset(
        // White panes read on navy; navy panes on the light palette.
        isDark
            ? 'assets/branding/she_logo.png'
            : 'assets/branding/she_logo_light.png',
        fit: BoxFit.contain,
        filterQuality: FilterQuality.high,
      ),
    );
  }
}

/// Rounded, label-less input row matching the mockup's field chrome.
class _LoginField extends StatelessWidget {
  const _LoginField({
    required this.controller,
    required this.icon,
    required this.hint,
    required this.enabled,
    this.obscure = false,
    this.trailing,
    this.keyboardType,
    this.textInputAction,
    this.validator,
    this.onSubmitted,
  });

  final TextEditingController controller;
  final IconData icon;
  final String hint;
  final bool enabled;
  final bool obscure;
  final Widget? trailing;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final String? Function(String?)? validator;
  final void Function(String)? onSubmitted;

  @override
  Widget build(BuildContext context) {
    final p = context.sheColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return FormField<String>(
      // Validate the CONTROLLER, not the FormField's own value.
      //
      // A FormField keeps a private `value` that only changes through
      // `state.didChange` (wired to onChanged). "Remember me" fills the fields
      // by assigning `controller.text` directly, which never fires onChanged —
      // so the FormField's value stayed null and both fields rendered
      // "Email is required" / "Password required" UNDER a visibly full field.
      // The controller is the single source of truth; the FormField is only
      // the surface that paints the message.
      initialValue: controller.text,
      validator: (v) => validator?.call(controller.text),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      builder: (state) {
        final hasError = state.hasError;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 52,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: p.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: hasError
                      ? p.errorAlt.withValues(alpha: 0.6)
                      : isDark
                          // The mockup's field outline is a faint blue, not a
                          // white hairline — keeps the fields readable on navy.
                          ? p.primary.withValues(alpha: 0.30)
                          : p.borderStrong,
                ),
              ),
              child: Row(
                children: [
                  Icon(icon, size: 19, color: p.dim),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: controller,
                      obscureText: obscure,
                      enabled: enabled,
                      keyboardType: keyboardType,
                      textInputAction: textInputAction,
                      onFieldSubmitted: onSubmitted,
                      onChanged: state.didChange,
                      cursorColor: p.primary,
                      style: TextStyle(fontSize: 14, color: p.ink),
                      decoration: InputDecoration(
                        isDense: true,
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        errorBorder: InputBorder.none,
                        focusedErrorBorder: InputBorder.none,
                        contentPadding: EdgeInsets.zero,
                        hintText: hint,
                        hintStyle: TextStyle(fontSize: 14, color: p.dim),
                        // Errors are surfaced below the field by `state`.
                        errorStyle: const TextStyle(
                          fontSize: 0,
                          height: 0,
                          color: Colors.transparent,
                        ),
                      ),
                    ),
                  ),
                  if (trailing != null) trailing!,
                ],
              ),
            ),
            if (hasError) ...[
              const SizedBox(height: 5),
              Text(
                state.errorText ?? '',
                style: TextStyle(fontSize: 12, color: p.errorAlt),
              ),
            ],
          ],
        );
      },
    );
  }
}

/// Outlined social sign-in button (Google / Apple).
class _SocialButton extends StatelessWidget {
  const _SocialButton({
    required this.label,
    required this.glyph,
    required this.onTap,
  });

  final String label;
  final Widget glyph;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.sheColors;
    return SizedBox(
      height: 52,
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          foregroundColor: p.ink,
          side: BorderSide(color: p.borderStrong),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          padding: EdgeInsets.zero,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            glyph,
            const SizedBox(width: 8),
            Text(
              label,
              style: const TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Google "G" mark (single-colour, matching the Google brand blue).
class _GoogleGlyph extends StatelessWidget {
  const _GoogleGlyph();

  @override
  Widget build(BuildContext context) {
    return const Text(
      'G',
      style: TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w800,
        color: Color(0xFF4285F4),
      ),
    );
  }
}
