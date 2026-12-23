/// The recogniser bias list — the ASR half of capture #18's fix.
///
/// The deployed app listened with 48 bias phrases, all imperative
/// commands; every question and every short answer arrived garbled
/// (`it's okay for phone`, `84`). The list generated here covers the
/// whole CONVERSATION: commands, questions, bare names, class
/// rounds, short answers, status requests.
library;

import 'package:she_mobile/features/robi/asr/bias_phrases.dart';
import 'package:she_mobile/features/robi/nlu_v4/model.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final home = capture5Home; // 24 devices: Light 2-16, Socket 2-8...

  test('every numbered device gets command, question, and name forms',
      () {
    final phrases = biasPhrasesFor(home);
    expect(phrases, containsAll([
      'turn on socket two',
      'turn on socket 2',
      'turn off socket two',
      'socket two on',
      'socket two off',
      'is socket two on',
      'is socket two off',
      'socket two status',
      'socket two',
      'socket 2',
    ]));
    expect(phrases, containsAll([
      'turn on light five',
      'turn on light 5',
      'is light five on',
      'light five',
    ]));
  });

  test('named (non-numbered) devices get their full-name forms', () {
    final phrases = biasPhrasesFor([
      const Device('Bedroom light', isOn: false),
      const Device('Tv soket', isOn: true),
    ]);
    expect(phrases, containsAll([
      'turn on bedroom light',
      'is bedroom light on',
      'bedroom light',
      'turn on tv soket',
      'is tv soket on',
    ]));
  });

  test('the ANSWER words are in the list — the round capture #18 '
      'kept losing', () {
    final phrases = biasPhrasesFor(home);
    expect(phrases, containsAll([
      'on', 'off', 'turn on', 'turn off', 'turn it on', 'turn it off',
      'status', 'check status', 'is it on', 'is it off',
    ]));
  });

  test('the class round and group answers are in the list', () {
    final phrases = biasPhrasesFor(home);
    expect(phrases, containsAll([
      'lights', 'sockets', 'all lights', 'all sockets',
      'every light', 'every socket',
      'turn on all devices', 'turn everything off',
    ]));
  });

  test('the status requests are in the list', () {
    final phrases = biasPhrasesFor(home);
    expect(phrases,
        containsAll(['update my home status', 'what is on', 'home status']));
  });

  test('no duplicates, and the list is comfortably larger than the '
      'deployed 48', () {
    final phrases = biasPhrasesFor(home);
    expect(phrases.toSet().length, phrases.length);
    expect(phrases.length, greaterThan(150),
        reason: 'a conversation needs more than 48 command forms');
  });

  test('numbers beyond twenty fall back to the digit form only', () {
    final phrases = biasPhrasesFor(
        [const Device('Socket 21', isOn: false)]);
    expect(phrases, contains('turn on socket 21'));
    expect(phrases, isNot(contains('turn on socket twenty one')));
  });
}
