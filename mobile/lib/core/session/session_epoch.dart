// =============================================================================
// SHE V3 — Session epoch
// =============================================================================
// Bumped every time the signed-in identity changes (sign-in or sign-out).
// `appRouterProvider` watches it and builds a FRESH `GoRouter` per session.
//
// Why this is not cosmetic:
//   `StatefulShellRoute.indexedStack` keeps a `GlobalKey<NavigatorState>` per
//   branch. Those keys are owned by the route configuration, so they outlive
//   the element tree they were attached to. When the shell is torn down on
//   sign-out and rebuilt on the next sign-in, `Element.inflateWidget` finds the
//   OLD element through that key, pulls it out of the inactive list and calls
//   `activate()` on a subtree whose `State`s were already disposed. The first
//   `StatefulElement` in that walk throws
//   `Null check operator used on a null value` (framework.dart, `state` getter
//   is `_state!`) and the whole tab body collapses into the release-safe
//   "Something went wrong" screen.
//
//   A new router allocates new branch keys, so there is nothing stale left to
//   revive. The cost is one navigation-stack reset at sign-in/sign-out, which
//   is exactly what those two events mean anyway.
// =============================================================================

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 0 = the first router of this process (cold start, keeps the /splash entry).
/// Every increment after that is a session boundary.
final sessionEpochProvider = StateProvider<int>((ref) => 0);
