// The live-capture fixtures now live in the v9 `model.dart` (the package
// ships them with the model so the pure-Dart tests are self-contained).
// This file stays as a re-export so the repo's older test imports keep
// working without declaring duplicate symbols.
export 'package:she_mobile/features/robi/nlu_v4/model.dart'
    show capture3Home, capture4Home, capture5Home, withState;
