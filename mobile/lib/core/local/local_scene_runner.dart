// =============================================================================
// SHE V3 — Local scene runner (offline fallback for CLOUD scene activation)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// SceneService.activate() is a cloud API call; with the backend unreachable a
// scene button in the app does nothing. This runner is the fallback: when the
// cloud path fails AND the board is on the LAN, it resolves each scene action
// to the board's FIRMWARE device name (via homeDevicesProvider, which already
// falls back to the cached device snapshot) and drives it through
// LocalControlService.sendCommand — the same serialized, single-socket path
// the Devices tab uses.
//
// PASS 6 — MULTI-BOARD
// --------------------
// A scene's actions may span TWO boards (the whole point of closing G-1.2).
// Each action resolves to the device's node id when the row carries one
// (exact path — the registry keys boards by their self-reported node_id) and
// falls back to the owning board by firmware name; the send then goes
// through THAT board's own service instance, so two boards in one scene are
// driven in parallel with the R24 serial discipline intact per board. A
// single-board home takes the same path it always did (the registry's
// `svcForNode` falls back to the default service).
//
// WHAT IT IS NOT
// --------------
// It is NOT a copy of the scene in board storage. It executes a CLOUD scene
// over the LAN. For a scene that must fire with NO phone present, push it to
// the board (LocalScenesScreen / device-local scenes) — that is a different
// guarantee, and the UI should offer both.
// =============================================================================

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../features/scenes/scene_service.dart' show homeDevicesProvider, SceneDeviceOption;
import 'lan_board_registry.dart';
import 'local_control_service.dart';
import '../network/connectivity_provider.dart';

final localSceneRunnerProvider = Provider<LocalSceneRunner>((ref) {
  return LocalSceneRunner(ref);
});

class LocalSceneRunner {
  final Ref _ref;
  LocalSceneRunner(this._ref);

  LocalControlService get _svc => _ref.read(localControlServiceProvider);
  LanBoardRegistry get _registry =>
      _ref.read(lanBoardRegistryProvider.notifier);

  /// Outcome of one local scene execution.
  /// [applied] counts actions the board confirmed; [failed] names the ones it
  /// could not (device missing from the board, PoP wrong, board unreachable).
  ///
  /// [homeId] scopes the device lookup (homeDevicesProvider is a family).
  Future<LocalSceneResult> run({
    required String homeId,
    required List<Map<String, dynamic>> actions,
  }) async {
    // Cheap gate: if NO board has answered recently, do not burn seconds of
    // timeout per action — the caller can queue instead. (Multi-board: every
    // registered board's instance carries its own reachableRecently.)
    if (!_anyBoardRecentlyReachable) {
      return const LocalSceneResult(applied: 0, failed: ['board unreachable']);
    }

    // Resolve nodeDeviceId → firmware device_name once. homeDevicesProvider
    // already degrades to the cached snapshot when the cloud is down, which is
    // precisely the case we are in.
    final options = await _ref
        .read(homeDevicesProvider(homeId).future)
        .catchError((_) => const <SceneDeviceOption>[]);

    int applied = 0;
    final failed = <String>[];

    for (final action in actions) {
      final deviceId = action['node_device_id']?.toString() ??
          action['nodeDeviceId']?.toString();
      final paramName =
          action['param_name']?.toString() ?? action['paramName']?.toString();
      final value = action['value'];

      if (deviceId == null || paramName == null) {
        failed.add('malformed action');
        continue;
      }

      final match = options.where((o) => o.deviceId == deviceId).firstOrNull;
      if (match == null) {
        failed.add('device not in cached list');
        continue;
      }

      // PASS 6: which board owns this device? Exact path first — the row's
      // node id, whatever the option calls it (repo shapes differ across
      // screens; both spellings are checked, absent on older rows).
      final nodeId = _nodeIdOf(match);
      // Name fallback: a board that OWNS this firmware name (registry index).
      final board = nodeId != null
          ? _ref.read(lanBoardRegistryProvider)[nodeId]
          : _registry.boardForDeviceName(match.deviceName);

      final svc = _registry.svcForNode(board?.nodeId ?? nodeId);

      // Skip a board we know is dark — fail fast, do not burn the
      // per-request timeout on a board the poll just marked stale.
      if (!svc.reachableRecently) {
        failed.add('${match.deviceName}: its board is unreachable');
        continue;
      }

      // Scenes overwhelmingly drive Power; pass any param through untouched —
      // the board ignores params it does not declare (handler_ctrl semantics).
      final ok = await svc.sendCommand(
        deviceName: match.deviceName,
        params: {paramName: value},
      );
      if (ok) {
        applied++;
      } else {
        failed.add('${match.deviceName}: ${svc.lastError ?? '?'}');
      }
    }

    return LocalSceneResult(applied: applied, failed: failed);
  }

  /// The device option's node id, defensively: SceneDeviceOption's exact
  /// fields live in repo code this kit does not patch, so both common
  /// spellings are tried (dynamic lookup — no compile-time dependency).
  String? _nodeIdOf(SceneDeviceOption o) {
    try {
      final dyn = o as dynamic;
      final a = dyn.nodeId;
      if (a is String && a.isNotEmpty) return a;
      final b = dyn.node_id;
      if (b is String && b.isNotEmpty) return b;
    } catch (_) {
      // Expected: the option carries no node id — the name fallback takes over.
    }
    return null;
  }

  bool get _anyBoardRecentlyReachable {
    // The default service first (single-board homes: its board IS the home's
    // board — this alone answers the question), then every registered
    // board's own instance. svcForNode never probes — instances are created
    // lazily and only marked reachable by warm-up/poll/contact.
    if (_svc.reachableRecently) return true;
    final boards = _ref.read(lanBoardRegistryProvider);
    for (final b in boards.values) {
      if (_registry.svcForNode(b.nodeId).reachableRecently) return true;
    }
    return false;
  }

  /// Convenience: should a scene activation even TRY local? True when the
  /// cloud is unreachable and a board recently answered.
  bool get shouldTryLocal =>
      _ref.read(connectivityStatusProvider) != ConnectivityStatus.online &&
      (_svc.reachableRecently || _anyBoardRecentlyReachable);
}

class LocalSceneResult {
  final int applied;
  final List<String> failed;
  const LocalSceneResult({required this.applied, required this.failed});

  bool get allApplied => failed.isEmpty && applied > 0;
}
