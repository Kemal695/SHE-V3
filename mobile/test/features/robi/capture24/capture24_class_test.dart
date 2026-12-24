/// Capture #24 — `turn on all socket` skipped `Tv soket` (and wrong-class
/// `all` in an open round switched the open class).
///
/// 20:21:27 `turn on all socket` → `exec: On class target(s) sent=7` with
/// devices [Socket 2 … Socket 8] — `Tv soket` left off. The customer:
/// "when I say turn on/off all socket the assistant skip tv soket".
/// 20:25:20 — with `Which light?` open after two misheard answers
/// (`turn on also kit`, `turn on old socket`), the customer said
/// `turn on all socket` and Robi switched **15 lights**.
library;

import 'package:she_mobile/features/robi/robi_assistant_v11.dart';
import 'package:flutter_test/flutter_test.dart';

List<Device> capture24Home() => [
      const Device('bedroom light', isOn: false),
      for (var i = 2; i <= 16; i++) Device('Light $i', isOn: false),
      for (var i = 2; i <= 8; i++) Device('Socket $i', isOn: false),
      const Device('Tv soket', isOn: false),
    ];

RobiAssistant fresh() => RobiAssistant(home: capture24Home());

void main() {
  group('the socket class includes `Tv soket`', () {
    test('`turn on all socket` turns on all 8 sockets incl. Tv soket', () {
      final t = fresh().handle('turn on all socket');
      expect(t.command.action, VoiceAction.turnOnGroup);
      expect(t.command.decision, Decision.execute);
      expect(t.command.devices, hasLength(8));
      expect(t.command.devices, contains('Tv soket'));
      expect(t.command.devices.where((d) => d.startsWith('Socket')), hasLength(7));
      expect(t.command.devices.where((d) => d.startsWith('Light')), isEmpty);
    });

    test('plural `turn off all sockets` and `on all sockets` include it too', () {
      final off = fresh().handle('turn off all sockets');
      expect(off.command.action, VoiceAction.turnOffGroup);
      expect(off.command.devices, hasLength(8));
      expect(off.command.devices, contains('Tv soket'));

      final short = fresh().handle('on all sockets');
      expect(short.command.action, VoiceAction.turnOnGroup);
      expect(short.command.devices, hasLength(8));
      expect(short.command.devices, contains('Tv soket'));
    });

    test('`turn on all lights` includes `bedroom light` (all 16 lights)', () {
      final t = fresh().handle('turn on all lights');
      expect(t.command.action, VoiceAction.turnOnGroup);
      expect(t.command.devices, hasLength(16));
      expect(t.command.devices, contains('bedroom light'));
      expect(t.command.devices, isNot(contains('Tv soket')));
    });

    test('an `all` answer in a which-socket round includes Tv soket', () {
      final a = fresh();
      a.handle('turn on socket');
      final r = a.handle('all');
      expect(r.command.action, VoiceAction.turnOnGroup);
      expect(r.command.devices, hasLength(8));
      expect(r.command.devices, contains('Tv soket'));
    });
  });

  group('wrong-class `all` in an open round never switches the open class', () {
    test('the 20:25 chain: light round → `turn on all socket` → sockets', () {
      final a = fresh();
      a.handle('turn on light'); // Which light? (carried turnOn)
      final t = a.handle('turn on all socket');
      expect(t.command.action, VoiceAction.turnOnGroup);
      expect(t.command.devices, hasLength(8));
      expect(t.command.devices, contains('Tv soket'));
      expect(t.command.devices.where((d) => d.startsWith('Light')), isEmpty,
          reason: 'never switch the lights when the customer asked for sockets');
    });

    test('`all socket off` in a light round turns sockets off, never lights', () {
      final a = fresh();
      a.handle('turn on light');
      final t = a.handle('all socket off');
      expect(t.command.action, VoiceAction.turnOffGroup);
      expect(t.command.devices, hasLength(8));
      expect(t.command.devices.where((d) => d.startsWith('Light')), isEmpty);
    });
  });
}
