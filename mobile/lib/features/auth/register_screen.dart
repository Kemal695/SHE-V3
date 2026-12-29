// =============================================================================
// SHE V3 — Register Screen
// =============================================================================
// Premium, keyboard-safe, no overflow, Ethiopian phone validation.
// =============================================================================

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/network/api_error.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/utils/validators.dart';
import '../../l10n/app_localizations.dart';
import '../auth/auth_service.dart';

class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _passwordCtrl = TextEditingController();
  bool _isLoading = false;
  bool _obscurePassword = true;
  String? _errorMessage;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _passwordCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      await ref.read(authServiceProvider).register(
            email: _emailCtrl.text.trim(),
            password: _passwordCtrl.text,
            fullName: _nameCtrl.text.trim(),
            phoneNumber: _phoneCtrl.text.trim().isNotEmpty
                ? _phoneCtrl.text.trim()
                : null,
          );
      // Navigation belongs to the router's redirect guard (it reacts to the
      // access token this call just set). Navigating here as well produced a
      // second navigation in the same frame, which crashed the shell — see the
      // note in login_screen.dart `_leaveLoginScreen`.
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          if (GoRouterState.of(context).matchedLocation == '/register') {
            context.go('/dashboard');
          }
        } catch (_) {
          // No router in scope; the redirect guard still handles it.
        }
      });
    } catch (e) {
      if (!mounted) return;
      final l10n = AppLocalizations.of(context);
      setState(() {
        // Branch on the server's machine-readable code (apiErrorCode), not
        // `e.toString().contains('409')`: the status code alone misclassified
        // every other 409 (MFA state, provider email) as "email taken", and
        // a body containing "409" or "SocketException" anywhere could mislead.
        final code = apiErrorCode(e);
        if (code == 'CONFLICT_EMAIL_TAKEN') {
          _errorMessage = l10n?.emailAlreadyRegistered ??
              'Email already registered. Try logging in.';
        } else if (e is DioException &&
            e.type == DioExceptionType.connectionError) {
          _errorMessage = l10n?.cannotReachServer ??
              'Cannot reach server. Check your connection.';
        } else {
          _errorMessage = l10n?.registrationFailed ??
              'Registration failed. Please try again.';
        }
      });
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PopScope(
      canPop: true,
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        appBar: AppBar(
          leading: IconButton(
            icon: Icon(Icons.arrow_back, color: V3Colors.textPrimary),
            onPressed: () => context.go('/login'),
          ),
          title: Text(l10n?.createAccountTitle ?? 'Create Account'),
        ),
        body: SafeArea(
          child: SingleChildScrollView(
            physics: const ClampingScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: V3Spacing.lg),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: V3Spacing.xl),

                  // ---- Header ----
                  // Official SHE logo (transparent PNG). Align keeps it at its
                  // intrinsic size inside the stretch column.
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Image.asset(
                      // Dark surfaces use the white-window mark; light surfaces
                      // use the navy-window variant so the panes stay visible.
                      Theme.of(context).brightness == Brightness.dark
                          ? 'assets/branding/she_logo.png'
                          : 'assets/branding/she_logo_light.png',
                      width: 72,
                      height: 72,
                      fit: BoxFit.contain,
                      filterQuality: FilterQuality.high,
                    ),
                  ),
                  const SizedBox(height: V3Spacing.lg),
                  Text(l10n?.joinShe ?? 'Join Smart Home Ethiopia',
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: V3Spacing.sm),
                  Text(
                      l10n?.registerSubtitle ??
                          'Create your account to start controlling your home',
                      style: Theme.of(context).textTheme.bodyMedium),
                  const SizedBox(height: V3Spacing.xl),

                  // ---- Full Name (single field — Ethiopian naming convention) ----
                  TextFormField(
                    controller: _nameCtrl,
                    decoration: InputDecoration(
                      labelText: l10n?.fullName ?? 'Full Name',
                      prefixIcon: const Icon(Icons.person_outline, size: 20),
                    ),
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    validator: (v) => v == null || v.trim().length < 2
                        ? l10n?.nameTooShort ?? 'Name is too short'
                        : null,
                    enabled: !_isLoading,
                  ),
                  const SizedBox(height: V3Spacing.md),

                  // ---- Email ----
                  TextFormField(
                    controller: _emailCtrl,
                    decoration: InputDecoration(
                      labelText: l10n?.email ?? 'Email',
                      prefixIcon: const Icon(Icons.email_outlined, size: 20),
                    ),
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    validator: (v) =>
                        localiseValidation(l10n, Validators.validateEmail(v)),
                    enabled: !_isLoading,
                  ),
                  const SizedBox(height: V3Spacing.md),

                  // ---- Phone (Ethiopian: (+251|0)?9XXXXXXXX) ----
                  TextFormField(
                    controller: _phoneCtrl,
                    decoration: InputDecoration(
                      labelText: l10n?.phoneOptional ?? 'Phone (optional)',
                      prefixIcon: const Icon(Icons.phone_outlined, size: 20),
                      hintText: l10n?.phoneHintFormat ??
                          '+2519XXXXXXXX or 09XXXXXXXX',
                    ),
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.next,
                    validator: (v) =>
                        localiseValidation(l10n, Validators.validatePhone(v)),
                    enabled: !_isLoading,
                  ),
                  const SizedBox(height: V3Spacing.md),

                  // ---- Password ----
                  TextFormField(
                    controller: _passwordCtrl,
                    decoration: InputDecoration(
                      labelText: l10n?.password ?? 'Password',
                      prefixIcon: const Icon(Icons.lock_outline, size: 20),
                      suffixIcon: IconButton(
                        icon: Icon(
                          _obscurePassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                          size: 20,
                        ),
                        onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword),
                      ),
                      helperText: l10n?.passwordHelper ??
                          'Min 12 chars: 1 upper, 1 lower, 1 digit, 1 special',
                      helperStyle: TextStyle(
                        color: V3Colors.textSecondary.withValues(alpha: 0.5),
                        fontSize: V3Typography.captionSize,
                      ),
                    ),
                    obscureText: _obscurePassword,
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _submit(),
                    validator: (v) => localiseValidation(
                        l10n, Validators.validatePassword(v)),
                    enabled: !_isLoading,
                  ),
                  const SizedBox(height: V3Spacing.lg),

                  // ---- Error ----
                  if (_errorMessage != null)
                    Container(
                      padding: const EdgeInsets.all(V3Spacing.md),
                      margin: const EdgeInsets.only(bottom: V3Spacing.md),
                      decoration: BoxDecoration(
                        color: V3Colors.error.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(V3Radius.md),
                        border: Border.all(
                            color: V3Colors.error.withValues(alpha: 0.3)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.error_outline,
                              color: V3Colors.error, size: 20),
                          const SizedBox(width: V3Spacing.sm),
                          Expanded(
                            child: Text(_errorMessage!,
                                style: TextStyle(
                                    color: V3Colors.error,
                                    fontSize: V3Typography.captionSize)),
                          ),
                        ],
                      ),
                    ),

                  // ---- Register button ----
                  ElevatedButton(
                    onPressed: _isLoading ? null : _submit,
                    child: _isLoading
                        ? const SizedBox(
                            height: 22,
                            width: 22,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : Text(l10n?.createAccountTitle ?? 'Create Account'),
                  ),
                  const SizedBox(height: V3Spacing.md),

                  // ---- Login link ----
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                          l10n?.alreadyHaveAccount ??
                              'Already have an account? ',
                          style: Theme.of(context).textTheme.bodyMedium),
                      TextButton(
                        onPressed:
                            _isLoading ? null : () => context.go('/login'),
                        child: Text(l10n?.login ?? 'Login'),
                      ),
                    ],
                  ),
                  const SizedBox(height: V3Spacing.xl),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
