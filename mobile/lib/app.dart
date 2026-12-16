// =============================================================================
// SHE V3 — App root widget
// =============================================================================
// Premium dark-mode-first theme. Deep Navy + Bright Sky Blue. NO indigo.
// V3-DESIGN-SYSTEM §1-2. ADR-009.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/location/geofence_watcher.dart';
import 'core/media/media_service.dart';
import 'core/voice/robi_wake_listener.dart';
import 'features/voice/voice_dock_button.dart';
import 'core/theme/v3_design_tokens.dart';
import 'core/theme/she_colors.dart';
import 'core/widgets/offline_banner.dart';
import 'core/network/base_url_provider.dart';
import 'l10n/app_localizations.dart';
import 'routing/app_router.dart';

class SheApp extends ConsumerWidget {
  const SheApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);
    final locale = ref.watch(localeProvider);
    final themeMode = ref.watch(themeModeProvider);

    // Uploaded scene/group images are stored as server-relative paths; keep the
    // resolver's base in sync with the active API URL (it changes from Settings).
    MediaUrls.base = ref.watch(apiBaseUrlProvider);

    // ADR-009 is dark-first, but the palette is now switchable. `V3Colors.*`
    // (referenced across ~40 screens) reads [SheColors.current], so point it at
    // the active palette before the tree builds.
    final isLight = themeMode == ThemeMode.light;
    SheColors.current = isLight ? SheColors.light : SheColors.dark;
    final brightness = isLight ? Brightness.light : Brightness.dark;

    return MaterialApp.router(
      // Localised app title (V3-I18N): onGenerateTitle re-evaluates on locale
      // change, unlike the static `title:` parameter.
      onGenerateTitle: (context) =>
          AppLocalizations.of(context)?.appTitle ?? 'Smart Home Ethiopia',
      debugShowCheckedModeBanner: false,

      // ---- Theme (V3-DESIGN-SYSTEM, ADR-009 — dark-first + light mode) ----
      theme: _buildTheme(brightness),
      darkTheme: _buildTheme(brightness),
      themeMode: isLight ? ThemeMode.light : ThemeMode.dark,

      // ---- Localization (V3-I18N — Amharic first) ----
      locale: locale,
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: const [
        AppLocalizations.delegate,
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],

      // ---- Routing (go_router 14+) ----
      routerConfig: router,

      // ---- Premium scroll behavior — no overscroll glow on Android ----
      builder: (context, child) {
        return KeyedSubtree(
          // Force a full subtree rebuild when the palette changes. The screens
          // read V3Colors directly (not through Theme.of), so they would not
          // otherwise re-render on a theme switch.
          key: ValueKey(isLight ? 'light' : 'dark'),
          child: ScrollConfiguration(
            behavior: _NoGlowScrollBehavior(),
            // Screen 22 (Offline state): floats the amber "You're offline"
            // banner above every route — tabs and full-screen detail pages
            // alike.
            child: RobiWakeListener(
            child: OfflineBannerHost(
              child: GeofenceWatcher(
                // The draggable mic: on every page, movable so it never
                // covers content. It hides itself on the voice/auth routes.
                child: VoiceDockHost(child: child!),
              ),
            ),
          ),
          ),
        );
      },
    );
  }

  /// Builds the Material [ColorScheme] for the active palette.
  ///
  /// `ColorScheme.dark()`/`.light()` provide the correct default on-* pairings;
  /// the brand colours are then overridden from the active [SheColors].
  ColorScheme _colorScheme(Brightness brightness) {
    final base = brightness == Brightness.dark
        ? const ColorScheme.dark()
        : const ColorScheme.light();
    return base.copyWith(
      primary: V3Colors.primary,
      secondary: V3Colors.secondary,
      surface: V3Colors.surface,
      error: V3Colors.error,
      onPrimary: Colors.white,
      onSecondary: Colors.white,
      onSurface: V3Colors.textPrimary,
      onError: Colors.white,
    );
  }

  ThemeData _buildTheme(Brightness brightness) {
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      scaffoldBackgroundColor: V3Colors.background,
      // Register the active palette so `context.sheColors` works for new code.
      extensions: [SheColors.current],
      colorScheme: _colorScheme(brightness),

      // ---- AppBar ----
      appBarTheme:  AppBarTheme(
        backgroundColor: V3Colors.background,
        foregroundColor: V3Colors.textPrimary,
        elevation: 0,
        centerTitle: false,
        titleTextStyle: TextStyle(
          color: V3Colors.textPrimary,
          fontSize: V3Typography.headlineSize,
          fontWeight: FontWeight.w600,
        ),
      ),

      // ---- Cards ----
      cardTheme: CardThemeData(
        color: V3Colors.surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(V3Radius.lg),
        ),
        margin: EdgeInsets.zero,
      ),

      // ---- Buttons ----
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          backgroundColor: V3Colors.primary,
          foregroundColor: Colors.white,
          // 🔴 REQUIRED. `ElevatedButton.styleFrom` overrides the Material
          // disabled colours as well as the enabled ones. Without these two,
          // EVERY disabled ElevatedButton in the app rendered in full bright
          // primary — indistinguishable from a live button, so tapping it
          // silently did nothing. That is the "the button does not work" class
          // of bug (e.g. the automation wizard's Next/Save).
          disabledBackgroundColor: V3Colors.primary.withValues(alpha: 0.18),
          disabledForegroundColor: V3Colors.textSecondary.withValues(alpha: 0.5),
          minimumSize: const Size(double.infinity, 52),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(V3Radius.md),
          ),
          textStyle: const TextStyle(
            fontSize: V3Typography.labelSize,
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: V3Colors.primary,
          textStyle: const TextStyle(
            fontSize: V3Typography.bodySize,
            fontWeight: FontWeight.w500,
          ),
        ),
      ),

      // ---- Inputs (keyboard-safe) ----
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: V3Colors.surface,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(V3Radius.md),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(V3Radius.md),
          borderSide: BorderSide(color: V3Colors.textSecondary.withValues(alpha: 0.2)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(V3Radius.md),
          borderSide:  BorderSide(color: V3Colors.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(V3Radius.md),
          borderSide:  BorderSide(color: V3Colors.error),
        ),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        labelStyle:  TextStyle(color: V3Colors.textSecondary),
        hintStyle: TextStyle(color: V3Colors.textSecondary.withValues(alpha: 0.5)),
        floatingLabelStyle:  TextStyle(color: V3Colors.primary),
      ),

      // ---- Text ----
      textTheme:  TextTheme(
        displayLarge: TextStyle(color: V3Colors.textPrimary, fontSize: V3Typography.displaySize, fontWeight: FontWeight.w700, height: 1.2),
        headlineMedium: TextStyle(color: V3Colors.textPrimary, fontSize: V3Typography.headlineSize, fontWeight: FontWeight.w600, height: 1.3),
        titleLarge: TextStyle(color: V3Colors.textPrimary, fontSize: V3Typography.titleSize, fontWeight: FontWeight.w600, height: 1.3),
        titleMedium: TextStyle(color: V3Colors.textPrimary, fontSize: V3Typography.bodySize, fontWeight: FontWeight.w500),
        bodyLarge: TextStyle(color: V3Colors.textPrimary, fontSize: V3Typography.bodySize, height: 1.5),
        bodyMedium: TextStyle(color: V3Colors.textSecondary, fontSize: V3Typography.labelSize),
        bodySmall: TextStyle(color: V3Colors.textSecondary, fontSize: V3Typography.captionSize),
        labelLarge: TextStyle(color: V3Colors.textPrimary, fontSize: V3Typography.labelSize, fontWeight: FontWeight.w500),
      ),

      // ---- Divider ----
      dividerTheme: DividerThemeData(
        color: V3Colors.textSecondary.withValues(alpha: 0.1),
        thickness: 1,
        space: 1,
      ),

      // ---- Switch (fallback — we use SHEToggle) ----
      // Mirrors SHEToggle: white thumb, solid primary when on, a mid-tone
      // neutral when off. The old pair (textPrimary thumb on primary@30%) was
      // nearly the same value in both states.
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((s) => Colors.white),
        trackColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? V3Colors.primary
                : V3Colors.textSecondary.withValues(alpha: 0.42)),
        trackOutlineColor: WidgetStateProperty.resolveWith((s) =>
            s.contains(WidgetState.selected)
                ? V3Colors.primary
                : V3Colors.borderStrong),
      ),

      // ---- Snackbar ----
      snackBarTheme: SnackBarThemeData(
        backgroundColor: V3Colors.surface,
        // Flutter 3.44 removed SnackBarThemeData.contentTextColor; style the
        // content text instead.
        contentTextStyle:  TextStyle(color: V3Colors.textPrimary),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(V3Radius.md)),
      ),

      // ---- Dialog ----
      dialogTheme: DialogThemeData(
        backgroundColor: V3Colors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(V3Radius.xl)),
        titleTextStyle:  TextStyle(color: V3Colors.textPrimary, fontSize: V3Typography.titleSize, fontWeight: FontWeight.w600),
        contentTextStyle:  TextStyle(color: V3Colors.textSecondary, fontSize: V3Typography.bodySize),
      ),

      // ---- Bottom sheet ----
      bottomSheetTheme:  BottomSheetThemeData(
        backgroundColor: V3Colors.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(V3Radius.xl)),
        ),
      ),
    );
  }
}

// No overscroll glow — premium feel
class _NoGlowScrollBehavior extends ScrollBehavior {
  @override
  // Flutter 3.44: the third parameter is ScrollableDetails, not ScrollMetrics.
  Widget buildOverscrollIndicator(
      BuildContext context, Widget child, ScrollableDetails details) {
    return child;  // No glow — premium apps don't show overscroll
  }
}
