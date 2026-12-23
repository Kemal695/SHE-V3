/// The recorder entry policy — the customer's capture #18 follow-up:
/// the voice recorder must not exist on login or onboarding pages,
/// and the in-app recorder must run the SAME conversation engine as
/// hands-free Robi.
library;

import 'package:she_mobile/features/robi/robi_assistant_v8.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the recorder never appears pre-auth', () {
    const blockedRoutes = [
      '/login',
      '/login/email',
      '/Login',
      '/signin',
      '/signup',
      '/register',
      '/auth',
      '/auth/verify',
      '/onboarding',
      '/onboarding/step2',
      '/Onboarding/Step-3',
      '/welcome',
      '/splash',
      '/forgot-password',
      '/reset',
      '/verify',
      '/otp',
    ];
    for (final route in blockedRoutes) {
      test('$route is blocked', () {
        expect(
          VoiceEntryPolicy.recorderAllowed(route),
          VoiceEntryDecision.blocked,
          reason: route,
        );
      });
    }

    test('an empty route is blocked (no route = not signed in yet)', () {
      expect(VoiceEntryPolicy.recorderAllowed(''), VoiceEntryDecision.blocked);
    });

    test('the blocked log row is JSONL-shaped', () {
      final row = VoiceEntryPolicy.blockedBecause('/login');
      expect(row['event'], 'voice_entry');
      expect(row['allowed'], false);
      expect(row['route'], '/login');
      expect(row['reason'], contains('login'));
    });
  });

  group('the recorder lives in the main app', () {
    const allowedRoutes = [
      '/home',
      '/dashboard',
      '/devices',
      '/devices/socket-2',
      '/scenes',
      '/settings',
      '/profile',
      '/home/room/kitchen',
    ];
    for (final route in allowedRoutes) {
      test('$route is allowed', () {
        expect(
          VoiceEntryPolicy.recorderAllowed(route),
          VoiceEntryDecision.allowed,
          reason: route,
        );
      });
    }
  });

  group('the recorder shares the hands-free conversation engine', () {
    // The contract behind "apply the above feature when I use voice
    // recorder inside the mobile app, not only in Robi (hands-free)":
    // ONE assistant, both entry points. A round opened by one entry
    // point is answered by the other.
    test('a round opened by wake-word is finished by the recorder '
        'transcript', () {
      final assistant = RobiAssistant(home: capture5Home);
      // hands-free path:
      expect(assistant.handle('socket two').spoken,
          'Socket 2 — on, off, or status?');
      // recorder path (same assistant, same handle):
      final turn = assistant.handle('on');
      expect(turn.execute, isTrue);
      expect(turn.command.devices, ['Socket 2']);
    });

    test('a round opened by the recorder is finished by hands-free', () {
      final assistant = RobiAssistant(home: capture5Home);
      expect(assistant.handle('turn on light').spoken,
          startsWith('Which light?'));
      final turn = assistant.handle('seven');
      expect(turn.execute, isTrue);
      expect(turn.command.devices, ['Light 7']);
    });

    test('awaitingAnswer is the recorder keep-listening signal', () {
      final assistant = RobiAssistant(home: capture5Home);
      assistant.handle('socket four');
      expect(assistant.awaitingAnswer, isTrue);
      assistant.handle('status');
      expect(assistant.awaitingAnswer, isFalse);
    });
  });
}
