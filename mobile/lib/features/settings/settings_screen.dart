// =============================================================================
// SHE V3 — Settings Screen
// =============================================================================
// Premium, no overflow (ListView), proper sections.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/theme/v3_design_tokens.dart';
import 'plan_card.dart';
import 'robi_wake_tile.dart';
import '../../core/storage/secure_storage.dart';
import '../../core/network/base_url_provider.dart';
import '../auth/auth_service.dart';
import 'server_settings_dialog.dart';
import '../../l10n/app_localizations.dart';

/// Voice recognition language: null = auto (follow the UI locale), 'en', 'am'.
/// Separate from the UI locale so someone can read Amharic but speak English.
final _voiceLocaleProvider =
    FutureProvider<String?>((ref) => SecureStorage.getVoiceLocale());

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return PopScope(
      canPop: true,
      child: Scaffold(
        appBar: AppBar(
          leading: IconButton(
            icon:  Icon(Icons.arrow_back, color: V3Colors.textPrimary),
            onPressed: () => context.canPop() ? context.pop() : context.go('/dashboard'),
          ),
          title: Text(AppLocalizations.of(context)?.settings ?? 'Settings'),
        ),
        body: SafeArea(
          child: ListView(
            children: [
              const SizedBox(height: V3Spacing.sm),

              // ---- Plan card (SEC-06): current plan, renewal, usage vs limits.
              // Renders nothing when the entitlements fetch fails, so a
              // monetisation read can never block Settings.
              const Padding(
                padding: EdgeInsets.symmetric(horizontal: V3Spacing.lg),
                child: PlanCard(),
              ),

              // ---- Account section ----
              _sectionHeader(context, AppLocalizations.of(context)?.account ?? 'Account'),
              ListTile(
                leading: Container(
                  width: 40, height: 40,
                  decoration: BoxDecoration(
                    color: V3Colors.primary.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(V3Radius.full),
                  ),
                  child:  Icon(Icons.person, color: V3Colors.primary, size: 20),
                ),
                title: Text(AppLocalizations.of(context)?.profile ?? 'Profile'),
                subtitle: Text(AppLocalizations.of(context)?.profileSubtitle ??
                    'View and edit your account info'),
                trailing:  Icon(Icons.chevron_right, color: V3Colors.textSecondary),
                onTap: () => context.push('/profile'),
              ),
              ListTile(
                leading: Container(
                  width: 40, height: 40,
                  decoration: BoxDecoration(
                    color: V3Colors.warning.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(V3Radius.full),
                  ),
                  child:  Icon(Icons.workspace_premium, color: V3Colors.warning, size: 20),
                ),
                title: Text(AppLocalizations.of(context)?.subscription ?? 'Subscription'),
                subtitle: Text(AppLocalizations.of(context)?.freePlanUpgrade ??
                    'Free plan — upgrade to Premium'),
                trailing:  Icon(Icons.chevron_right, color: V3Colors.textSecondary),
                onTap: () => context.push('/plans'),
              ),
              const Divider(indent: 16, endIndent: 16),

              // ---- Preferences section ----
              _sectionHeader(context, AppLocalizations.of(context)?.preferences ?? 'Preferences'),
              ListTile(
                leading: Container(
                  width: 40, height: 40,
                  decoration: BoxDecoration(
                    color: V3Colors.primary.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(V3Radius.full),
                  ),
                  child:  Icon(Icons.record_voice_over, color: V3Colors.primary, size: 20),
                ),
                title: Text(AppLocalizations.of(context)?.voiceLanguage ?? 'Voice language'),
                subtitle: ref.watch(_voiceLocaleProvider).when(
                      loading: () => const Text('…'),
                      error: (_, __) =>
                          Text(AppLocalizations.of(context)?.autoFollowLanguage ??
                              'Auto (follow app language)'),
                      data: (v) => Text(v == 'en'
                          ? (AppLocalizations.of(context)?.english ?? 'English')
                          : v == 'am'
                              ? (AppLocalizations.of(context)?.amharic ?? 'አማርኛ (Amharic)')
                              : (AppLocalizations.of(context)?.autoFollowLanguage ??
                                  'Auto (follow app language)')),
                    ),
                trailing:  Icon(Icons.chevron_right, color: V3Colors.textSecondary),
                onTap: () => _showVoiceLanguageDialog(context, ref),
              ),
              // ---- Server / endpoint override ----
              // Also reachable from the login screen, so a bad URL can be fixed
              // even when you cannot authenticate.
              ListTile(
                leading: Container(
                  width: 40, height: 40,
                  decoration: BoxDecoration(
                    color: V3Colors.secondary.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(V3Radius.full),
                  ),
                  child:  Icon(Icons.dns, color: V3Colors.secondary, size: 20),
                ),
                title: Text(AppLocalizations.of(context)?.server ?? 'Server'),
                subtitle: Text(
                  ref.watch(apiBaseUrlProvider),
                  overflow: TextOverflow.ellipsis,
                ),
                trailing:  Icon(Icons.chevron_right, color: V3Colors.textSecondary),
                onTap: () => showServerSettingsDialog(context, ref),
              ),
              const Divider(indent: 16, endIndent: 16),

              // ---- Robi voice assistant (Phase 4) ----
              const RobiWakeTile(),
              const Divider(indent: 16, endIndent: 16),

              // ---- About section ----
              _sectionHeader(context, AppLocalizations.of(context)?.about ?? 'About'),
              ListTile(
                leading: Container(
                  width: 40, height: 40,
                  decoration: BoxDecoration(
                    color: V3Colors.textSecondary.withValues(alpha: 0.2),
                    borderRadius: BorderRadius.circular(V3Radius.full),
                  ),
                  child:  Icon(Icons.info_outline, color: V3Colors.textSecondary, size: 20),
                ),
                title: Text(AppLocalizations.of(context)?.version ?? 'Version'),
                subtitle: Text(AppLocalizations.of(context)?.versionSubtitle ?? 'SHE V3 — 3.0.0'),
                trailing:  Icon(Icons.chevron_right, color: V3Colors.textSecondary),
                onTap: () {},
              ),
              const Divider(indent: 16, endIndent: 16),

              // ---- Logout ----
              const SizedBox(height: V3Spacing.md),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: V3Spacing.lg),
                child: ElevatedButton(
                  onPressed: () async {
                    await ref.read(authServiceProvider).logout();
                    if (context.mounted) context.go('/login');
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: V3Colors.error.withValues(alpha: 0.15),
                    foregroundColor: V3Colors.error,
                  ),
                  child: Text(AppLocalizations.of(context)?.logout ?? 'Logout'),
                ),
              ),
              const SizedBox(height: V3Spacing.xl),
            ],
          ),
        ),
      ),
    );
  }

  Widget _sectionHeader(BuildContext context, String title) {
    return Padding(
      padding: const EdgeInsets.only(left: V3Spacing.lg, top: V3Spacing.md, bottom: V3Spacing.xs),
      child: Text(
        title.toUpperCase(),
        style:  TextStyle(
          color: V3Colors.textSecondary,
          fontSize: V3Typography.overlineSize,
          fontWeight: FontWeight.w600,
          letterSpacing: 1.2,
        ),
      ),
    );
  }

  void _showVoiceLanguageDialog(BuildContext context, WidgetRef ref) {
    final current = ref.read(_voiceLocaleProvider).valueOrNull;

    showDialog(
      context: context,
      builder: (dialogContext) {
        Widget check(bool on) => on
            ? Icon(Icons.check, color: V3Colors.primary)
            : const SizedBox.shrink();
        Future<void> choose(String? value) async {
          await SecureStorage.saveVoiceLocale(value);
          ref.invalidate(_voiceLocaleProvider);
          if (dialogContext.mounted) Navigator.pop(dialogContext);
        }

        return AlertDialog(
          title: Text(AppLocalizations.of(dialogContext)?.voiceLanguage ??
              'Voice language'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: Text(AppLocalizations.of(dialogContext)?.autoFollowLanguage ??
                    'Auto (follow app language)'),
                leading: check(current == null),
                onTap: () => choose(null),
              ),
              ListTile(
                title: Text(
                    AppLocalizations.of(dialogContext)?.english ?? 'English'),
                leading: check(current == 'en'),
                onTap: () => choose('en'),
              ),
              ListTile(
                title: Text(
                    AppLocalizations.of(dialogContext)?.amharic ??
                        'አማርኛ (Amharic)'),
                leading: check(current == 'am'),
                onTap: () => choose('am'),
              ),
            ],
          ),
        );
      },
    );
  }

}
