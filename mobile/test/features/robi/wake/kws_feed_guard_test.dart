/// The KWS feed guard tests — capture #16's SIGSEGV, as shapes.
///
///   12:17:01.546 F libc: Fatal signal 11 (SIGSEGV), fault addr 0x8
///   #00 Java_com_k2fsa_sherpa_onnx_OnlineStream_acceptWaveform+80
///   #02 e6.h.run (a Dart thread feeding the wake spotter)
library;

import 'package:she_mobile/features/robi/wake/kws_feed_guard.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the crash shape — feed after release is refused, not segfaulted',
      () {
    final g = KwsFeedGuard();
    g.startGeneration();
    final gen = g.generation;
    expect(g.feed(gen).allowed, isTrue);

    // The mic hands back to the KWS: park, then release.
    g.park();
    g.release();

    // The feed loop wakes up late and tries to pump the dead stream —
    // this is exactly the call that faulted at 0x8.
    final d = g.feed(gen);
    expect(d.allowed, isFalse);
    expect(d.reason, contains('null handle'));
    expect(d.call, KwsFeedCall.drop);
  });

  test('release under a live loop is refused — the crash has no path', () {
    final g = KwsFeedGuard();
    g.startGeneration();
    final d = g.release(); // forgot to park
    expect(d.call, KwsFeedCall.drop);
    expect(d.reason, contains('park() first'));
    // And the stream is still live: feeds keep flowing.
    expect(g.feed(g.generation).allowed, isTrue);
  });

  test('a stale generation can never feed the new stream', () {
    final g = KwsFeedGuard();
    g.startGeneration();
    final gen1 = g.generation;
    g.park();
    g.release();
    g.startGeneration();
    final gen2 = g.generation;

    // The old loop's late call targets ITS generation.
    final d = g.feed(gen1);
    expect(d.allowed, isFalse);
    expect(d.reason, contains('stale'));

    // The new loop feeds its own.
    expect(g.feed(gen2).allowed, isTrue);
  });

  test('a parked loop refuses feeds until a new generation starts', () {
    final g = KwsFeedGuard();
    g.startGeneration();
    final gen = g.generation;
    g.park();
    expect(g.feed(gen).allowed, isFalse);
    expect(g.feed(gen).reason, contains('parked'));
  });

  test('two live generations are refused', () {
    final g = KwsFeedGuard();
    g.startGeneration();
    final d = g.startGeneration(); // old one never released
    expect(d.call, KwsFeedCall.drop);
    expect(d.reason, contains('still live'));
    expect(g.generation, 1);
  });

  test('double release and double park are safe no-ops', () {
    final g = KwsFeedGuard();
    g.startGeneration();
    g.park();
    expect(g.park().reason, contains('already parked'));
    g.release();
    expect(g.release().reason, contains('already released'));
    expect(g.generation, -1);
  });

  test('the capture row carries the counters a capture can prove', () {
    final g = KwsFeedGuard();
    g.startGeneration();
    final gen = g.generation;
    g.feed(gen);
    g.feed(gen);
    g.park();
    g.release();
    g.feed(gen); // refused
    final j = g.toJson();
    expect(j['event'], 'kws_feed_guard');
    expect(j['feeds'], 2);
    expect(j['refused'], 1);
    expect(j['releases'], 1);
    expect(j['generation'], -1);
  });
}
