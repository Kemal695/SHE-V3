/// The capture arbiter tests — the three exact shapes capture #16
/// recorded, plus the ownership rules that make them impossible.
library;

import 'package:she_mobile/features/robi/asr/capture_arbiter.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('shape 1 — the 12:13:25 tap: a refused start never ends the capture',
      () {
    // The app's wake handler opens the capture; the voice screen's
    // own start arrives 116 ms later and was refused; the loser's
    // teardown then killed the winner's session (`error client`).
    final a = CaptureArbiter();
    final wake = a.request(CaptureOwner.wake);
    expect(wake.startPlatform, isTrue);

    final screen = a.request(CaptureOwner.screen);
    expect(screen.grant, CaptureGrant.attached);
    expect(screen.startPlatform, isFalse);

    // The screen's end request must NOT tear down the wake's capture.
    final end = a.end(CaptureOwner.screen);
    expect(end.grant, CaptureGrant.suppressed);
    expect(a.isOpen, isTrue, reason: 'the capture survives the loser');
    expect(a.refusedEnds, 1);
  });

  test('shape 2 — the 12:21:01 miss cascade: the prompt never starts', () {
    final a = CaptureArbiter();
    a.request(CaptureOwner.wake); // headless round owns it

    // The one-second prompt timer fires (the "I'm listening." line).
    final prompt = a.promptSpeaksOnly();
    expect(prompt.startPlatform, isFalse);
    expect(a.isOpen, isTrue, reason: 'speaking into the open capture');

    // A follow-up request during the open capture attaches, it does
    // not churn the session either.
    final follow = a.request(CaptureOwner.followUp);
    expect(follow.grant, CaptureGrant.attached);
    expect(a.isOpen, isTrue);
  });

  test('shape 3 — the 12:21:23 answer round: followUp is suppressed', () {
    final a = CaptureArbiter();
    a.request(CaptureOwner.wake); // the headless question round
    a.end(CaptureOwner.wake); // question's capture ends
    final answer = a.request(CaptureOwner.answer);
    expect(answer.startPlatform, isTrue);

    // The Siri follow-up window fires while the answer round is open.
    final follow = a.request(CaptureOwner.followUp);
    expect(follow.grant, CaptureGrant.suppressed);
    expect(follow.startPlatform, isFalse);
    expect(a.answerRoundOpen, isTrue);

    // The follow-up's end request is refused; the answer capture
    // lives to hear the answer.
    expect(a.end(CaptureOwner.followUp).grant, CaptureGrant.suppressed);
    expect(a.isOpen, isTrue);

    // The answer round itself may end its own capture.
    expect(a.end(CaptureOwner.answer).startPlatform, isTrue);
    expect(a.isOpen, isFalse);
  });

  test('same-owner re-request attaches without a platform call', () {
    final a = CaptureArbiter();
    a.request(CaptureOwner.wake);
    final again = a.request(CaptureOwner.wake);
    expect(again.grant, CaptureGrant.attached);
    expect(a.grants, 1, reason: 'one platform start, ever');
  });

  test('a prompt with no open capture is suppressed, not granted', () {
    final a = CaptureArbiter();
    expect(a.request(CaptureOwner.prompt).startPlatform, isFalse);
    expect(a.isOpen, isFalse);
  });

  test('the JSONL row names the owner and the grant', () {
    final a = CaptureArbiter();
    a.request(CaptureOwner.wake);
    a.end(CaptureOwner.wake);
    final j = a.toJson();
    expect(j['event'], 'capture_arbiter');
    expect(j['grants'], 1);
    expect(j['attachments'], 0);
  });
}
