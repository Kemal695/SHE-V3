// =============================================================================
// SHE V3 — Local store sync (converge board stores → cloud when online returns)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// While offline the user may add/remove board schedules, scenes and rules over
// the LAN. The board itself reports those changes to the broker the moment it
// reconnects (firmware kit: full-state sync on MQTT_EVENT_CONNECTED) — but the
// PHONE may reconnect on a different schedule (Wi-Fi vs mobile data), and the
// app's own mirror of the world should not depend on the board's timing alone.
//
// This provider watches connectivity transitions. When the app goes ONLINE it:
//   1. reads each registered board's three stores over the LAN (best effort —
//      a board may be off or on another network; that is fine, the board's own
//      MQTT report covers that case),
//   2. PUTs them to /api/v3/nodes/{id}/local-store/{kind} so the backend
//      mirror converges immediately — each board to ITS OWN node (pass 6:
//      multi-board homes converge every mirror, not just the first board's).
//
// CONFLICT POLICY
// ---------------
// The BOARD is the source of truth for its local stores. There is no merge:
// the last report wins, whether it arrived by MQTT (device-driven) or by this
// PUT (app-driven forward of what the board just answered). Cloud scenes and
// automations are separate entities and are never touched here.
// =============================================================================

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'lan_board_registry.dart';
import '../local/local_control_service.dart';
import '../network/active_home.dart';
import '../network/connectivity_provider.dart';
import '../storage/settings_store.dart';   // kit M5: same base URL as the app

final localStoreSyncProvider = Provider<LocalStoreSync>((ref) {
  final sync = LocalStoreSync(ref);
  // Fire on every online EDGE (not while already online): one reconcile per
  // outage, the same contract CommandQueue uses for flushing pending commands.
  ref.listen(connectivityStatusProvider, (prev, next) {
    if (prev != ConnectivityStatus.online &&
        next == ConnectivityStatus.online) {
      unawaited(sync.reconcile());
    }
  });
  return sync;
});

class LocalStoreSync {
  final Ref _ref;
  LocalStoreSync(this._ref);

  LocalControlService get _svc => _ref.read(localControlServiceProvider);
  LanBoardRegistry get _registry =>
      _ref.read(lanBoardRegistryProvider.notifier);

  bool _busy = false;

  /// Pull every registered board's stores over the LAN and mirror them to
  /// the backend — each board to its own node. Safe to call repeatedly;
  /// never throws; returns the kinds synced (any board).
  Future<List<String>> reconcile() async {
    if (_busy) return const [];
    _busy = true;
    try {
      // Cheap in-memory gates FIRST, before any LAN round-trips: the lookup
      // needs the ACTIVE HOME (the only node list the backend exposes is
      // GET /api/v3/homes/{homeId}/nodes). If no home is active the app has
      // not been through its normal online flow — nothing to mirror to.
      final homeId = _ref.read(activeHomeIdProvider);
      if (homeId == null || homeId.isEmpty) return const [];

      final synced = <String>{};

      // PASS 6 — multi-board: every registered board, each to its own node.
      final boards = _ref.read(lanBoardRegistryProvider);
      for (final b in boards.values) {
        final svc = _registry.svcForNode(b.nodeId);
        if (!svc.isConfigured || !svc.reachableRecently) continue;
        final kinds = await _reconcileBoard(svc, homeId);
        synced.addAll(kinds);
      }

      // Single-board homes where nothing is registered yet (the registry
      // fills from Local Mode's next connect / discovery — M18): the pass-2
      // path, unchanged, so behavior today is exactly what it was.
      if (boards.isEmpty) {
        if (_svc.isConfigured && _svc.reachableRecently) {
          synced.addAll(await _reconcileBoard(_svc, homeId));
        }
      }

      return synced.toList();
    } finally {
      _busy = false;
    }
  }

  /// One board → its cloud node. Returns the kinds actually mirrored.
  Future<List<String>> _reconcileBoard(
      LocalControlService svc, String homeId) async {
    final schedules = await svc.listSchedules();
    final scenes = await svc.listScenes();
    final rules = await svc.listRules();
    if (schedules == null && scenes == null && rules == null) {
      return const [];
    }

    // The board's cloud UUID: match the node whose node_id equals what
    // /she/info reports. RLS scopes the list to the caller's tenant, so a
    // foreign board's node_id simply does not match.
    final info = await svc.readInfo();
    final boardNodeId = info?['node_id']?.toString();
    if (boardNodeId == null || boardNodeId.isEmpty) return const [];

    final cloudNodeId = await LocalStoreApi.findCloudNodeId(homeId, boardNodeId);
    if (cloudNodeId == null) return const [];

    final synced = <String>[];
    if (schedules != null) {
      // Normalize to the MQTT report shape ({"count":N,"entries":[…]}) so
      // rows written by device reports and by this PUT are identical.
      final payload = <String, dynamic>{
        'count': schedules.length,
        'entries': [
          for (final s in schedules)
            {
              'i': s['index'],
              'h': s['hour'],
              'm': s['minute'],
              'mask': s['days_mask'],
              'relay': s['relay'],
              'act': s['action'],
            },
        ],
      };
      if (await LocalStoreApi.putStore(cloudNodeId, 'schedules', payload)) {
        synced.add('schedules');
      }
    }
    if (scenes != null) {
      final payload = <String, dynamic>{'scenes': scenes};
      if (await LocalStoreApi.putStore(cloudNodeId, 'scenes', payload)) {
        synced.add('scenes');
      }
    }
    if (rules != null) {
      final payload = <String, dynamic>{'rules': rules};
      if (await LocalStoreApi.putStore(cloudNodeId, 'rules', payload)) {
        synced.add('rules');
      }
    }
    return synced;
  }
}

// =============================================================================
// Thin API client for the backend endpoints added by the kit
// (backend/DeviceLocalStoreController.java). Kept separate from the sync
// logic so the transport can be swapped for the app's DioClient without
// touching the reconcile flow.
// =============================================================================

class LocalStoreApi {
  LocalStoreApi._();

  static Dio? _dio;
  static Dio get dio => _dio ??= Dio(BaseOptions(
        // LOCAL-FIRST (kit M5): resolve the base URL exactly like the rest of
        // the app — the persisted Settings -> Server override, falling back to
        // the --dart-define value. The kit's original
        // String.fromEnvironment('SHE_API_BASE', default 'https://api.she.et')
        // pointed every reconcile at a host this build never talks to, so the
        // mirror would have silently 404'd/refused on a LAN-only install.
        baseUrl: SettingsStore.apiBaseUrl,
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 10),
      ));

  /// Match a cloud node by its node_id string (e.g. "SHE-R24-AABBCC").
  ///
  /// Uses the same endpoint the app's node lists use —
  /// GET /api/v3/homes/{homeId}/nodes (NodeController.listByHome) — because
  /// there is no global /api/v3/nodes search endpoint. Response envelope is
  /// {"data": [NodeResponse{id, node_id, …}]}. RLS on the backend scopes the
  /// list to the caller's tenant, so a foreign board's node_id simply does not
  /// match.
  static Future<String?> findCloudNodeId(String homeId, String boardNodeId) async {
    try {
      final res = await dio.get<dynamic>('/api/v3/homes/$homeId/nodes');
      final data = res.data;
      if (data is! Map) return null;
      final list = data['data'];
      if (list is! List) return null;
      for (final n in list) {
        if (n is Map && n['node_id']?.toString() == boardNodeId) {
          return n['id']?.toString();
        }
      }
      return null;
    } on DioException {
      return null;
    }
  }

  static Future<bool> putStore(
      String cloudNodeId, String kind, Map<String, dynamic> payload) async {
    try {
      final res = await dio.put<dynamic>(
        '/api/v3/nodes/$cloudNodeId/local-store/$kind',
        data: payload,
      );
      return res.statusCode == 200;
    } on DioException {
      return false;
    }
  }
}
