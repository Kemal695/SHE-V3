// The exact devices the three live captures used, in the state of capture #3
// (~18:21): Socket 3 on, everything else off. Test-only fixture.
import 'package:she_mobile/features/robi/nlu_v4/model.dart';

const capture3Home = <Device>[
  Device('Socket 1', isOn: false),
  Device('Socket 2', isOn: false),
  Device('Socket 3', isOn: true),
  Device('Tv soket', isOn: false),
  Device('Bedroom light', isOn: false),
];

// The capture #4 home: the log names Socket 2, Socket 4, Light 2 and a socket
// GROUP (row 14 `turn on socket` -> turnOnGroup), so the home had numbered
// sockets and numbered lights. Device STATES are not in the capture log (the
// app's spoken answers were not recorded); the fixture sets Socket 2 and
// Light 2 on to mirror the turn-ons that executed in rows 17-19. Test-only.
const capture4Home = <Device>[
  Device('Socket 1', isOn: false),
  Device('Socket 2', isOn: true),
  Device('Socket 3', isOn: false),
  Device('Socket 4', isOn: false),
  Device('Light 1', isOn: false),
  Device('Light 2', isOn: true),
];

/// The capture #5 home: the spoken report names 24 devices —
/// `bedroom light, Light 2..16, Tv soket, Socket 2..8` — so the home
/// has NO Socket 1 and NO Light 1 (the customer's numbering starts at
/// 2 for this home). Device states are the session-start state
/// (21:42:38, everything off); use [withState] to replay the state
/// AFTER the capture's turn-ons (21:45:04 Socket 2 on, 21:47:10
/// Socket 3 on) — see capture5_captures_test.dart: the report layer
/// answers with whatever state it is GIVEN, so the `None is on` lie
/// capture #5 recorded is an upstream (stale snapshot) bug, not a
/// report bug. Test-only fixture.
const capture5Home = <Device>[
  Device('Bedroom light', isOn: false),
  Device('Light 2', isOn: false),
  Device('Light 3', isOn: false),
  Device('Light 4', isOn: false),
  Device('Light 5', isOn: false),
  Device('Light 6', isOn: false),
  Device('Light 7', isOn: false),
  Device('Light 8', isOn: false),
  Device('Light 9', isOn: false),
  Device('Light 10', isOn: false),
  Device('Light 11', isOn: false),
  Device('Light 12', isOn: false),
  Device('Light 13', isOn: false),
  Device('Light 14', isOn: false),
  Device('Light 15', isOn: false),
  Device('Light 16', isOn: false),
  Device('Tv soket', isOn: false),
  Device('Socket 2', isOn: false),
  Device('Socket 3', isOn: false),
  Device('Socket 4', isOn: false),
  Device('Socket 5', isOn: false),
  Device('Socket 6', isOn: false),
  Device('Socket 7', isOn: false),
  Device('Socket 8', isOn: false),
];

/// A copy of [home] with [name]'s state set — the freshness contract
/// the app must honour: build the v4 home from LIVE device state at
/// interpret time (or refresh the snapshot after every voice
/// execution), and the report is truthful. Used by the capture-5
/// tests to replay `tell me my home status` after the capture's
/// turn-ons.
List<Device> withState(List<Device> home, String name, {required bool isOn}) =>
    [
      for (final d in home)
        d.name == name
            ? Device(d.name, isOn: isOn, brightness: d.brightness)
            : d
    ];
