// =============================================================================
// SHE V3 — login screen: social sign-in availability gate
// =============================================================================
// The "or continue with" section renders only when at least one social
// provider is actually usable in this build:
//   * Google needs the OAuth web client ID baked in at build time
//     (--dart-define=GOOGLE_SERVER_CLIENT_ID=...). Without it the native SDK
//     opens the picker but never returns an ID token, so the button was a
//     guaranteed failure dressed up as a feature.
//   * Apple works out of the box only on iOS; the widget-test target is
//     Android, so the Apple button never renders here.
//
// The test branches on the compile-time constant so it stays correct under
// BOTH invocations: plain `flutter test` (no define -> the whole section is
// hidden) and `flutter test --dart-define=GOOGLE_SERVER_CLIENT_ID=...`
// (Google visible). CI uses the plain run.
// ==============================================================================

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

import 'package:she_mobile/core/constants/api_constants.dart';
import 'package:she_mobile/features/auth/login_screen.dart';

void main() {
  setUpAll(() async {
    // LoginScreen's footer watches `apiBaseUrlProvider`, whose initial state
    // reads the `settings` Hive box (persisted server override). main()
    // opens that box before the first frame; a bare pumpWidget test must do
    // the same or the build throws HiveError.
    final dir = await Directory.systemTemp.createTemp('she_login_test');
    Hive.init(dir.path);
    await Hive.openBox('settings');
  });

  tearDownAll(() async {
    await Hive.close();
  });

  testWidgets('social buttons match the build configuration',
      (tester) async {
    await tester.pumpWidget(const ProviderScope(
      child: MaterialApp(home: LoginScreen()),
    ));
    await tester.pumpAndSettle();

    if (ApiConstants.googleServerClientId.isEmpty) {
      // Plain run (how CI invokes it): no usable provider, so the whole
      // social section is hidden — buttons AND the divider row.
      expect(find.text('Google'), findsNothing);
      expect(find.text('Apple'), findsNothing);
      expect(find.text('or continue with'), findsNothing);
    } else {
      // Define-injected run: Google renders, Apple still does not (the
      // widget-test target is Android).
      expect(find.text('Google'), findsOneWidget);
      expect(find.text('Apple'), findsNothing);
      expect(find.text('or continue with'), findsOneWidget);
    }

    // The password form is untouched in either configuration: the Remember
    // me checkbox is what keeps this screen usable for password sign-in.
    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.text('Remember me'), findsOneWidget);
  });
}
