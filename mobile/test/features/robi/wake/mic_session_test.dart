import 'package:she_mobile/features/robi/wake/mic_session.dart';
import 'package:flutter_test/flutter_test.dart';

/// The push-to-talk probe: capture #7 had zero push-to-talk sessions and no
/// log of where the path stopped. This pins the chain.
void main() {
  MicSessionProbe probe({
    bool entitled = true,
    bool permission = true,
    bool ready = true,
    bool pauseThrows = false,
    bool startThrows = false,
    Object? result = 'a transcript',
    bool resultThrows = false,
  }) {
    return MicSessionProbe(
      entitled: () async => entitled,
      permissionGranted: () async => permission,
      recognizerReady: () async => ready,
      pauseWake: () async {
        if (pauseThrows) throw StateError('wake pause failed');
      },
      startRecognizer: () async {
        if (startThrows) throw StateError('recognizer start failed');
      },
      awaitFirstResult: (timeout) async {
        if (resultThrows) throw StateError('recognizer error');
        return result;
      },
    );
  }

  test('the whole chain passes when the app is healthy', () async {
    final report = await probe().run();
    expect(report.ok, isTrue);
    expect(report.reached, MicStep.firstResult);
    expect(report.failedAt, isNull);
  });

  test('entitlement is the first gate', () async {
    final report = await probe(entitled: false).run();
    expect(report.ok, isFalse);
    expect(report.failedAt, MicStep.entitlement);
    expect(report.reason, contains('plan'));
  });

  test('permission is the second gate', () async {
    final report = await probe(permission: false).run();
    expect(report.failedAt, MicStep.permission);
    expect(report.reason, contains('permission'));
  });

  test('a busy or missing recogniser stops at readiness', () async {
    final report = await probe(ready: false).run();
    expect(report.failedAt, MicStep.recognizerReady);
  });

  test('pausing the wake spotter is a real step', () async {
    final report = await probe(pauseThrows: true).run();
    expect(report.failedAt, MicStep.wakePaused);
    expect(report.reason, contains('wake spotter'));
  });

  test('a recogniser that never starts is named', () async {
    final report = await probe(startThrows: true).run();
    expect(report.failedAt, MicStep.started);
  });

  test('no result inside the deadline is a dead session', () async {
    final report = await probe(result: null).run();
    expect(report.failedAt, MicStep.firstResult);
    expect(report.reason, contains('no result'));
  });

  test('a recogniser error is reported, not swallowed', () async {
    final report = await probe(resultThrows: true).run();
    expect(report.failedAt, MicStep.firstResult);
    expect(report.reason, contains('recogniser'));
  });

  test('the report serialises for the JSONL row', () async {
    final report = await probe(permission: false).run();
    final json = report.toJson();
    expect(json['event'], 'mic_probe');
    expect(json['ok'], isFalse);
    expect(json['failed_at'], 'permission');
    expect(json['elapsed_ms'], isA<int>());
  });
}
