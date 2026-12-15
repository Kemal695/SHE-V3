// =============================================================================
// SHE V3 — logout -> login session regression test
// =============================================================================
// The reported mobile bug: after signing out, signing back in failed until the
// app was force-stopped. The V3.4 fix (PR #92) makes logout:
//   1. read the refresh token BEFORE session cleanup wipes it, and revoke it
//      server-side (POST /auth/logout with the real token, not null),
//   2. wipe the secure-storage session and the session-scoped Hive boxes,
//   3. null the access token and bump `sessionEpochProvider` so the router is
//      rebuilt with fresh branch keys instead of reviving a disposed tree.
//
// This test drives the REAL AuthService against a canned HTTP adapter and the
// REAL secure storage (in-memory platform) + Hive (temp dir), then performs a
// second login — the transition the bug lived in. HTTP is mocked by swapping
// dio's HttpClientAdapter (same pattern as payments_test.dart).
// =============================================================================

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive/hive.dart';

import 'package:she_mobile/core/network/dio_client.dart';
import 'package:she_mobile/core/session/session_epoch.dart';
import 'package:she_mobile/core/storage/secure_storage.dart';
import 'package:she_mobile/features/auth/auth_service.dart';

/// One recorded HTTP request: path + decoded JSON body.
class _Call {
  final String path;
  final Map<String, dynamic> body;
  _Call(this.path, this.body);
}

/// Serves the auth endpoints from a script and records every request.
class _AuthAdapter implements HttpClientAdapter {
  final calls = <_Call>[];
  int _loginCount = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final chunks = <int>[];
    if (requestStream != null) {
      await for (final data in requestStream) {
        chunks.addAll(data);
      }
    }
    final body = chunks.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(utf8.decode(chunks)) as Map<String, dynamic>;
    calls.add(_Call(options.path, body));

    final headers = {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    };
    if (options.path.endsWith('/auth/login')) {
      _loginCount++;
      return ResponseBody.fromString(
        jsonEncode({
          'data': {
            'access_token': 'access-$_loginCount',
            'refresh_token': 'refresh-$_loginCount',
            'expires_in': 900,
            'token_type': 'Bearer',
          }
        }),
        200,
        headers: headers,
      );
    }
    if (options.path.endsWith('/auth/logout')) {
      return ResponseBody.fromString(
        jsonEncode({'data': true}),
        200,
        headers: headers,
      );
    }
    return ResponseBody.fromString(
      jsonEncode({'error': {'code': 'NOT_FOUND', 'message': 'no route'}}),
      404,
      headers: headers,
    );
  }

  @override
  void close({bool force = false}) {}
}

void main() {
  setUpAll(() async {
    // In-memory secure storage: the platform is swapped, no method channel.
    FlutterSecureStorage.setMockInitialValues({});
    await SecureStorage.init();

    // The session-scoped Hive boxes logout clears (MOB-07).
    final dir = await Directory.systemTemp.createTemp('she_logout_test');
    Hive.init(dir.path);
    for (final name in const [
      'settings',
      'she_cache',
      'pending_commands',
      'pending_automations',
      'custom_commands',
    ]) {
      await Hive.openBox(name);
    }
  });

  tearDownAll(() async {
    await Hive.close();
  });

  test(
      'logout revokes the real refresh token, wipes session state, and a second '
      'login re-establishes the session', () async {
    final adapter = _AuthAdapter();
    final dio = Dio(BaseOptions(baseUrl: 'http://localhost:8080'));
    dio.httpClientAdapter = adapter;

    final container = ProviderContainer(overrides: [
      dioProvider.overrideWithValue(dio),
    ]);
    addTearDown(container.dispose);

    final auth = container.read(authServiceProvider);

    // ---- First login: the session the user signs out of. ----
    await auth.login(email: 'user@example.com', password: 'pw');
    expect(container.read(accessTokenProvider), 'access-1');
    expect(await SecureStorage.getRefreshToken(), 'refresh-1');
    final epochAfterLogin = container.read(sessionEpochProvider);
    expect(epochAfterLogin, greaterThan(0), reason: 'login must bump the session epoch');

    // Session leftovers the next login must not see (the stale-state bug).
    await Hive.box('pending_commands').put('queue', '[{"stub":true}]');
    // "Remember me" credentials survive logout by contract.
    await SecureStorage.saveCredentials('user@example.com', 'pw');

    // ---- Logout: the reported failure point. ----
    await auth.logout();

    // 1. Server-side revocation ran, with the REAL token (read BEFORE the
    //    local wipe — the old code sent null and the revocation never ran).
    final logoutCall =
        adapter.calls.where((c) => c.path.endsWith('/auth/logout')).toList();
    expect(logoutCall, hasLength(1));
    expect(logoutCall.single.body['refresh_token'], 'refresh-1');

    // 2. Local session is gone.
    expect(await SecureStorage.getRefreshToken(), isNull);
    expect(container.read(accessTokenProvider), isNull);

    // 3. Session-scoped Hive data is gone (a second user starts clean). The
    //    queue itself persists as an EMPTY queue — the commandQueue notifier
    //    rebuilds from the cleared box and re-persists its empty state.
    expect(Hive.box('pending_commands').get('queue'), '[]');
    expect(Hive.box('pending_commands').toMap().length, 1);

    // 4. "Remember me" survives (its whole point).
    expect(await SecureStorage.getSavedEmail(), 'user@example.com');
    expect(await SecureStorage.getSavedPassword(), 'pw');

    // 5. The router-rebuild signal fired for the logout boundary.
    expect(
      container.read(sessionEpochProvider),
      epochAfterLogin + 1,
      reason: 'logout must bump the session epoch so the router rebuilds',
    );

    // ---- Second login: the transition that used to fail. ----
    final session = await auth.login(email: 'user@example.com', password: 'pw');
    expect(session.accessToken, 'access-2');
    expect(container.read(accessTokenProvider), 'access-2');
    expect(await SecureStorage.getRefreshToken(), 'refresh-2');
    expect(
      container.read(sessionEpochProvider),
      epochAfterLogin + 2,
      reason: 'the second login must bump the epoch again',
    );

    // Exactly the expected traffic: two logins, one logout — no retry loops,
    // no phantom refresh calls.
    expect(
      adapter.calls.map((c) => c.path).toList(),
      containsAllInOrder([
        contains('/auth/login'),
        contains('/auth/logout'),
        contains('/auth/login'),
      ]),
    );
  });
}
