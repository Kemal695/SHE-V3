// =============================================================================
// SHE V3 — Which home should the app act on?
// =============================================================================
// 🔴 WHY THIS EXISTS (root cause, 2026-10-11)
//
// Every screen used to resolve the home with `listHomes().first`. A tenant
// ACCUMULATES homes — this dev tenant has 32, all named "My Home" (one per test
// provisioning run) — so `first` is effectively ARBITRARY. Whichever one it
// landed on:
//   * the Devices tab showed "No devices found", and
//   * the Automations tab showed "0/0 enabled · No automations yet",
// even though the real home has 24 devices and 5 automations. It also looked
// intermittent, because the ordering could differ between launches.
//
// Resolution order:
//   1. the last home that WORKED (cached in Hive), if it is still in the list
//      AND still has nodes;
//   2. otherwise the first home that actually HAS nodes;
//   3. otherwise the cached home (if any), else the first home.
// The winner is cached, so later launches are instant and stable.
//
// 🟠 2026-11-10 — the cache used to be trusted WITHOUT checking for nodes, so
// step 1 returned before anything was probed. Once an empty home got cached the
// app stayed on it forever and the "first home that HAS nodes" step never ran.
// Symptom: board online and publishing, app showed "no devices" indefinitely
// while hammering GET /homes/<empty>/nodes. A cached home is now only returned
// if it still has nodes — or if the probe fails, where the cache is the best
// guess available (offline path).
// =============================================================================

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

import '../../features/device_detail/node_models.dart';
import '../../features/device_detail/node_service.dart';
import '../logging/app_logger.dart';
import '../offline/device_snapshot.dart' show deviceSnapshotBox;

/// Mirrors the desktop repo's `activeHomeIdProvider` so ported screens can read
/// the active home synchronously via `ref.watch(activeHomeIdProvider)`.
///
/// Seed it (e.g. in a screen's initState) from [resolveActiveHomeId].
final activeHomeIdProvider = StateProvider<String?>((ref) => null);

/// Hive key holding the home id that last resolved successfully.
const String activeHomeIdKey = 'active_home_id';

/// The home the app should act on, or null when the list is empty/unreachable.
///
/// Takes a [WidgetRef] because every caller is a ConsumerState; pass [force] to
/// re-probe even when a cached id exists.
Future<String?> resolveActiveHomeId(WidgetRef ref, {bool force = false}) async {
  Box? box;
  try {
    box = Hive.box(deviceSnapshotBox);
  } catch (e) {
    // Should not happen (main() opens it) — fall through to probing.
    appLogger.w('active home: snapshot box not open: $e');
    box = null;
  }
  final cached = box?.get(activeHomeIdKey)?.toString();

  List<HomeSummary> homes;
  try {
    homes = await ref.read(nodeServiceProvider).listHomes();
  } catch (e) {
    // Offline: the cache is the best answer available.
    appLogger.d('active home: listHomes failed, using cache: $e');
    return (cached != null && cached.isNotEmpty) ? cached : null;
  }
  if (homes.isEmpty) return null;

  String? idOf(HomeSummary h) {
    final v = h.id;
    return (v == null || v.isEmpty) ? null : v;
  }

  // 1. The home that worked last time — but only if it STILL HAS NODES.
  //    Returning the cached id blindly is what pinned the app to an empty home
  //    forever (see the header note). The id still has to exist in the list.
  String? cachedInList;
  if (cached != null && cached.isNotEmpty) {
    for (final h in homes) {
      if (idOf(h) == cached) {
        cachedInList = cached;
        break;
      }
    }
  }

  final service = ref.read(nodeServiceProvider);

  if (!force && cachedInList != null) {
    final cachedId = cachedInList;
    try {
      final nodes = await service.listNodesByHome(cachedId);
      if (nodes.isNotEmpty) return cachedId;
      // Cached home is empty — fall through and find one that is not.
    } catch (e) {
      // Backend unreachable: the cache is the best answer we have, and probing
      // the rest would fail too. Keeps cold starts on a flaky network instant.
      appLogger.d('active home: cached-home node probe failed, keeping cache: $e');
      return cachedId;
    }
  }

  // 2. The first home that actually has nodes. This is the step that matters:
  //    the other 31 homes are empty husks from earlier provisioning runs.
  for (final h in homes) {
    final id = idOf(h);
    if (id == null) continue;
    try {
      final nodes = await service.listNodesByHome(id);
      if (nodes.isNotEmpty) {
        await box?.put(activeHomeIdKey, id);
        return id;
      }
    } catch (_) {
      // Home unreachable — expected on a flaky link; skipped, try the next.
    }
  }

  // 3. Nothing has nodes: keep the previous home rather than jumping to
  //    `homes.first`, so the UI at least stays where the user last was.
  final fallback = cachedInList ?? idOf(homes.first);
  if (fallback != null) await box?.put(activeHomeIdKey, fallback);
  return fallback;
}
