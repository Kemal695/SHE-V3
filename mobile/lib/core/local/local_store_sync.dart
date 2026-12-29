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

import '../logging/app_logger.dart';
import '../network/dio_client.dart';
import 'lan_board_registry.dart';
import '../local/local_control_service.dart';
import '../network/active_home.dart';
import '../network/connectivity_provider.dart';
import '../storage/settings_store.dart';   // kit M5: same base URL as the app

final localStoreSyncProvider = Provider<LocalStoreSync>((ref) {
  // MOB-11: route the sync API through the app's AUTHENTICATED Dio (JWT
  // interceptor + base-URL watching) instead of a bare client.
  LocalStoreApi.dioFactory = () => ref.read(dioProvider);
  LocalStoreApi.ref = ref;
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

      // AUDIT v1 (F5): fetch the home's node list ONCE per reconcile instead
      // of once per board (findCloudNodeId was N+1 cloud calls per sync).
      final nodeIdByBoard = await LocalStoreApi.fetchNodeIdMap(homeId);
      if (nodeIdByBoard.isEmpty) {
        // AUDIT v1 (F10): log why the mirror did not converge.
        appLogger.d('local-store sync: no cloud nodes for home $homeId');
        return const [];
      }

      final synced = <String>{};

      // PASS 6 — multi-board: every registered board, each to its own node.
      final boards = _ref.read(lanBoardRegistryProvider);
      for (final b in boards.values) {
        final svc = _registry.svcForNode(b.nodeId);
        if (!svc.isConfigured || !svc.reachableRecently) continue;
        final kinds = await _reconcileBoard(svc, homeId, nodeIdByBoard);
        synced.addAll(kinds);
      }

      // Single-board homes where nothing is registered yet (the registry
      // fills from Local Mode's next connect / discovery — M18): the pass-2
      // path, unchanged, so behavior today is exactly what it was.
      if (boards.isEmpty) {
        if (_svc.isConfigured && _svc.reachableRecently) {
          synced.addAll(await _reconcileBoard(_svc, homeId, nodeIdByBoard));
        }
      }

      // AUDIT v1 (F10): a broken mirror is diagnosable from the log.
      appLogger.d('local-store sync: mirrored ${synced.toList()}');
      return synced.toList();
    } finally {
      _busy = false;
    }
  }

  /// One board → its cloud node. Returns the kinds actually mirrored.
  /// [nodeIdByBoard] is the home's node list fetched once in [reconcile]
  /// (AUDIT v1 F5).
  Future<List<String>> _reconcileBoard(LocalControlService svc, String homeId,
      Map<String, String> nodeIdByBoard) async {
    final schedules = await svc.listSchedules();
    final scenes = await svc.listScenes();
    final rules = await svc.listRules();
    if (schedules == null && scenes == null && rules == null) {
      appLogger.d('local-store sync: board read all null (unreachable)'); // F10
      return const [];
    }

    // The board's cloud UUID: match the node whose node_id equals what
    // /she/info reports. RLS scopes the list to the caller's tenant, so a
    // foreign board's node_id simply does not match.
    final info = await svc.readInfo();
    final boardNodeId = info?.nodeId;
    if (boardNodeId == null || boardNodeId.isEmpty) {
      appLogger.d('local-store sync: board /she/info gave no node_id'); // F10
      return const [];
    }

    final cloudNodeId = nodeIdByBoard[boardNodeId];
    if (cloudNodeId == null) {
      appLogger.d('local-store sync: no cloud node for board $boardNodeId'); // F10
      return const [];
    }

    final synced = <String>[];
    if (schedules != null) {
      // Normalize to the MQTT report shape ({"count":N,"entries":[…]}) so
      // rows written by device reports and by this PUT are identical.
      final payload = <String, dynamic>{
        'count': schedules.length,
        'entries': [
          for (final s in schedules)
            {
              'i': s.index,
              'h': s.hour,
              'm': s.minute,
              'mask': s.daysMask,
              'relay': s.relay,
              'act': s.action,
            },
        ],
      };
      if (await LocalStoreApi.putStore(cloudNodeId, 'schedules', payload)) {
        synced.add('schedules');
      }
    }
    if (scenes != null) {
      // toJson() emits exactly the firmware's scene shape, so the mirror PUT
      // is byte-identical to forwarding the raw board response.
      final payload = <String, dynamic>{
        'scenes': [for (final s in scenes) s.toJson()],
      };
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

  // ---- MOB-11: authenticated transport --------------------------------------
  // This used to build a bare, UNAUTHENTICATED Dio — every call to the
  // local-store endpoints 401'd, was swallowed by the catch, and the cloud
  // mirror silently never converged (a dead feature disguised as best-effort).
  // localStoreSyncProvider now injects the app's dioProvider instance (JWT
  // interceptor, base-URL watching) and the Ref for the 401 refresh path.
  static Dio Function()? dioFactory;
  static Ref? ref;

  static Dio get dio {
    final factory = dioFactory;
    if (factory != null) return factory();
    // Fallback (tests / provider not yet created): bare client.
    return Dio(BaseOptions(
      baseUrl: SettingsStore.apiBaseUrl,
      connectTimeout: const Duration(seconds: 8),
      receiveTimeout: const Duration(seconds: 10),
    ));
  }

  /// One authenticated retry after a 401, using the shared refresh mutex.
  static Future<bool> _retryOn401(DioException e) async {
    final r = ref;
    if (r == null || e.response?.statusCode != 401) return false;
    return refreshAccessToken(r);
  }

  /// Fetch the home's node list ONCE and index it by the board's node_id
  /// (e.g. "SHE-R24-AABBCC") → cloud UUID. AUDIT v1 (F5): `reconcile` calls
  /// this once instead of calling findCloudNodeId per board (N+1 cloud calls).
  ///
  /// Uses the same endpoint the app's node lists use —
  /// GET /api/v3/homes/{homeId}/nodes (NodeController.listByHome) — because
  /// there is no global /api/v3/nodes search endpoint. Response envelope is
  /// {"data": [NodeResponse{id, node_id, …}]}. RLS on the backend scopes the
  /// list to the caller's tenant, so a foreign board's node_id simply does not
  /// match.
  static Future<Map<String, String>> fetchNodeIdMap(String homeId) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await dio.get<dynamic>('/api/v3/homes/$homeId/nodes');
        final data = res.data;
        if (data is! Map) return const {};
        final list = data['data'];
        if (list is! List) return const {};
        final map = <String, String>{};
        for (final n in list) {
          if (n is Map && n['node_id'] != null && n['id'] != null) {
            map[n['node_id'].toString()] = n['id'].toString();
          }
        }
        return map;
      } on DioException catch (e) {
        // MOB-11: 401 gets ONE authenticated retry (the token may just have
        // expired); a second failure is logged, not silently dropped.
        if (attempt == 0 && await _retryOn401(e)) continue;
        appLogger.w('local-store sync: node lookup failed (${e.response?.statusCode ?? e.type})');
        return const {};
      }
    }
    return const {};
  }

  /// Match a single cloud node by its node_id string. Kept for callers that
  /// only need one board; [reconcile] uses [fetchNodeIdMap] instead (F5).
  static Future<String?> findCloudNodeId(String homeId, String boardNodeId) async =>
      (await fetchNodeIdMap(homeId))[boardNodeId];

  static Future<bool> putStore(
      String cloudNodeId, String kind, Map<String, dynamic> payload) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final res = await dio.put<dynamic>(
          '/api/v3/nodes/$cloudNodeId/local-store/$kind',
          data: payload,
        );
        return res.statusCode == 200;
      } on DioException catch (e) {
        if (attempt == 0 && await _retryOn401(e)) continue;
        // MOB-11: a failed mirror PUT is a real failure — log it so the
        // "feature silently dead" class stays visible in bug reports.
        appLogger.w('local-store sync: PUT $kind for $cloudNodeId failed '
            '(${e.response?.statusCode ?? e.type})');
        return false;
      }
    }
    return false;
  }
}
