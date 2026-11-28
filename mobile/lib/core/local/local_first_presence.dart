// =============================================================================
// SHE V3 — LAN presence (seamless local-first UX, kit pass 5)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// The command layer is already local-first and mode-less: CommandQueue drives
// the board directly whenever it answered recently (command_queue.dart, the
// "LOCAL FIRST (transparent)" branch), cloud or not. But the UI still had four
// seams where an internet cut VISIBLY changed the app:
//
//   1. `_toggle` refused to send when the CLOUD said a node was offline
//      (devices_screen.dart:617) — even with the board on the same Wi-Fi.
//   2. The device card dimmed and its switch disabled off the same cloud flag
//      (`enabled: device.isOnline`, devices_screen.dart:870-934) — so the
//      moment the broker's LWT fired, every card went grey while still being
//      perfectly controllable over the LAN.
//   3. A cold start with no cached snapshot dead-ended on "Cannot reach SHE
//      cloud" (devices_screen.dart:117-124) instead of asking the board.
//   4. Scenes were a cloud-only API call (scene_service.dart:346).
//
// This file closes seams 1 and 2: it tracks WHICH nodes' boards just answered
// on the LAN, so "online" stops meaning "the cloud's MQTT LWT view" and starts
// meaning "controllable right now".
//
// FEEDING IT
// ----------
// The Devices tab already polls the board every 20 s (`_pollBoard`). Patch M9
// makes that poll call [LanPresence.reconcile] on every tick — the poll and
// the presence stay in lockstep, and no new traffic is generated. Away from
// home the board never answers, the set stays empty, and the app behaves
// exactly as before.
// =============================================================================

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Node ids (cloud UUIDs) whose boards answered on the LAN recently.
///
/// Read it wherever the cloud's `is_online` flag is used to gate or dim a
/// control: `d.isOnline || ref.watch(lanAliveProvider).contains(d.nodeId)`.
final lanAliveProvider =
    NotifierProvider<LanPresence, Set<String>>(LanPresence.new);

class LanPresence extends Notifier<Set<String>> {
  @override
  Set<String> build() => const {};

  /// Fold one board-poll tick into the presence set.
  ///
  /// * [boardReachable] — the LAN service's own view (`reachableRecently`),
  ///   which any successful command also refreshes. False means the board has
  ///   been silent past its TTL: every entry is dropped.
  /// * [powerByDeviceName] — the board's `/she/info` Power map keyed by
  ///   FIRMWARE name ("Socket 5"), exactly what `readAllPower()` returns.
  ///   Null when the read itself failed but the board is still reachable
  ///   (e.g. a command just landed): nothing is learned, nothing changes.
  /// * [deviceRows] — the Devices-tab rows in `_DeviceRow.toJson()` shape
  ///   (`{nodeId, deviceId, name, kind, isOnline, isOn, raw}`), used to map a
  ///   firmware name to its cloud node id. The caller can pass the snapshot
  ///   rows when the live list is unavailable offline.
  ///
  /// The mapping is name-based because the LAN protocol has no cloud ids: the
  /// board addresses devices by firmware name only — so this method can only
  /// ever be right for ONE board at a time (the G-1.2 assumption). PASS 6
  /// adds the exact path above ([reconcileBoard]): the registry keys boards
  /// by their self-reported `node_id`, and multi-board homes get correct
  /// presence from it. This method stays for the default single-board
  /// service path, where it remains exactly right.
  void reconcile({
    required bool boardReachable,
    Map<String, bool>? powerByDeviceName,
    List<Map<String, dynamic>> deviceRows = const [],
  }) {
    if (!boardReachable) {
      if (state.isNotEmpty) state = const {};
      return;
    }
    if (powerByDeviceName == null) return; // nothing new learned this tick

    if (deviceRows.isEmpty) return; // cannot map names → keep the last truth

    // firmware name → cloud node id (only rows that can be driven locally).
    final nodeIdByName = <String, String>{};
    for (final row in deviceRows) {
      final nodeId = row['nodeId']?.toString() ?? '';
      final raw = row['raw'];
      final name = raw is Map ? raw['device_name']?.toString() : null;
      if (nodeId.isNotEmpty && name != null && name.isNotEmpty) {
        nodeIdByName[name] = nodeId;
      }
    }

    final alive = <String>{};
    for (final name in powerByDeviceName.keys) {
      final nodeId = nodeIdByName[name];
      if (nodeId != null) alive.add(nodeId);
    }

    // Only touch state on a real change so watchers do not rebuild every 20 s.
    if (state.length == alive.length && state.containsAll(alive)) return;
    state = alive;
  }

  /// PASS 6 (multi-board): the EXACT path — a board that answered IS its
  /// node alive. The registry (`lan_board_registry.dart`) keys boards by the
  /// `node_id` they self-report in `/she/info`, so no name mapping is needed
  /// and the G-1.2 single-board assumption in [reconcile] above no longer
  /// bounds correctness: two boards on one Wi-Fi each mark their own node.
  /// [reconcile] stays for the default single-board service path (pass 5).
  void reconcileBoard(String nodeId, {required bool reachable}) {
    if (nodeId.isEmpty) return;
    final has = state.contains(nodeId);
    if (reachable && !has) {
      state = {...state, nodeId};
    } else if (!reachable && has) {
      state = {...state}..remove(nodeId);
    }
    // No change → no assignment → watchers do not rebuild.
  }
}

/// The control-surface truth: a device is operable when the CLOUD says it is
/// online OR its board just answered on the LAN.
///
/// The cloud flag can only lag reality in one direction that matters here:
/// LWT fires while the board keeps serving the LAN (router up, ISP down — the
/// standard Ethiopian outage). The reverse (cloud online, board dead) is
/// handled by the command path itself, which falls back to the cloud.
bool effectiveOnline(bool cloudOnline, String nodeId, Set<String> lanAlive) =>
    cloudOnline || lanAlive.contains(nodeId);
