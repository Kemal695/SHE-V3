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
