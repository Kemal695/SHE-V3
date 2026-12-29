// =============================================================================
// SHE V3 — Cached scene definitions (seamless local-first UX, kit pass 5)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// A scene is a LIST OF WRITES. Executing one locally (at home, over the LAN —
// the same path a device toggle already takes) requires knowing those writes,
// but `SceneService.getScene()` is a plain API call: with the backend
// unreachable there was nothing to execute, so the old kit fallback (M4) could
// only ever work while the cloud was up — the one situation it was written
// for. This cache fixes that: the raw API payloads are persisted on every
// successful fetch, so the definition survives an outage.
//
// DESIGN
// ------
// Mirrors `core/offline/device_snapshot.dart` exactly — same box (`she_cache`,
// opened in main()), same never-persist-empty discipline, raw API maps (never
// model objects) so the reader just runs `Scene.fromJson` on them. The scene
// LIST is cached per home so the Scenes screen itself can render offline
// instead of dead-ending on "Could not load scenes".
// =============================================================================

import 'package:hive/hive.dart';

/// Box that holds the snapshots. Opened in main() (`she_cache` — shared with
/// the device snapshot; Hive boxes are cheap key namespaces, not tables).
const String sceneSnapshotBox = 'she_cache';

String sceneSnapshotKey(String id) => 'scene_$id';
String sceneListSnapshotKey(String homeId) => 'scenes_flat_$homeId';

/// The last non-empty scene list for [homeId], as raw API maps.
/// Null when nothing has been cached yet.
List<Map<String, dynamic>>? readSceneListSnapshot(String homeId) {
  // AUDIT v1 (F7): guard like lan_board_registry.build() — a read before
  // main() opens the box must return null, not throw.
  if (!Hive.isBoxOpen(sceneSnapshotBox)) return null;
  final raw = Hive.box(sceneSnapshotBox).get(sceneListSnapshotKey(homeId));
  if (raw is List && raw.isNotEmpty) {
    final out = <Map<String, dynamic>>[];
    for (final s in raw) {
      if (s is Map) out.add(s.cast<String, dynamic>());
    }
    if (out.isNotEmpty) return out;
  }
  return null;
}

/// Persist a scene list. Ignores an empty list: an empty result (unresolved
/// home id, a fresh home) must never wipe the last good snapshot — same rule
/// as the device snapshot.
///
/// Also writes each entry under its own key, so `readSceneSnapshot(id)` works
/// for a scene that was never opened individually — offline activation reads
/// that path.
Future<void> writeSceneListSnapshot(
  String homeId,
  List<Map<String, dynamic>> scenes,
) async {
  if (scenes.isEmpty) return;
  if (!Hive.isBoxOpen(sceneSnapshotBox)) return; // AUDIT v1 (F7)
  final box = Hive.box(sceneSnapshotBox);
  await box.put(sceneListSnapshotKey(homeId), scenes);
  for (final s in scenes) {
    final id = s['id']?.toString();
    if (id != null && id.isNotEmpty) {
      await box.put(sceneSnapshotKey(id), s);
    }
  }
}

/// One scene's raw API map, or null when it was never cached.
Map<String, dynamic>? readSceneSnapshot(String id) {
  if (!Hive.isBoxOpen(sceneSnapshotBox)) return null; // AUDIT v1 (F7)
  final raw = Hive.box(sceneSnapshotBox).get(sceneSnapshotKey(id));
  if (raw is Map) return raw.cast<String, dynamic>();
  return null;
}

/// Persist one scene (called after every successful `getScene`, and for each
/// entry of a successful list, so a scene created on another phone is cached
/// here too the moment it is listed).
Future<void> writeSceneSnapshot(Map<String, dynamic> scene) async {
  final id = scene['id']?.toString();
  if (id == null || id.isEmpty) return;
  if (!Hive.isBoxOpen(sceneSnapshotBox)) return; // AUDIT v1 (F7)
  await Hive.box(sceneSnapshotBox).put(sceneSnapshotKey(id), scene);
}
