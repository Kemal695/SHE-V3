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
