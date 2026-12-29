// =============================================================================
// SHE V3 — LAN board registry (multi-board support, kit pass 6)
// =============================================================================
// WHY THIS EXISTS
// ---------------
// GAP-ANALYSIS G-1.2: local control targeted ONE board. `LocalControlService`
// holds a single `_host` scalar and `discoverHost()` returns the FIRST mDNS
// responder — in a home with two boards, the second was invisible (and with
// both advertising the same mDNS instance name, the resolver collapsed them
// into one anyway; firmware P11 fixes that side).
//
// The good news the audit found: the boards ALREADY self-identify.
// `/she/info` returns `node_id` (the same unique id the board uses for MQTT
// and, after P11, in its mDNS TXT record), so no name-based guesswork is
// needed to tell them apart — a board that answers TELLS you who it is.
// This registry is built on exactly that:
//
//   * every discovered board is keyed by its self-reported node_id
//   * each board gets its OWN `LocalControlService` instance (M15's
//     `forBoard`), so the R24 one-at-a-time request discipline stays PER
//     BOARD — two boards can be driven in parallel without sharing a socket
//     pool or a failure domain
//   * the board→host map is persisted in the same Hive `she_cache` box the
//     pass-5 snapshots use, so launch warm-up is still one cheap TCP probe
//     per board — no mDNS, no sweep
//   * presence becomes EXACT: a board answering means ITS node id is alive
//     (fed straight into `lanAliveProvider`; the pass-5 name-based mapping
//     stays only as the fallback for a board that reports no node_id)
//
// WHAT STAYS TRUE FROM PASS 5
// ---------------------------
// Zero-UI-Change: a single-board home must look and behave EXACTLY as it did
// after pass 5. The registry degrades to "one board" and every consumer
// (`svcForNode`) falls back to the default service. Nothing about the
// seamless local-first UX moves.
//
// WHAT IT IS NOT
// --------------
// It is NOT cloud state: the registry is the PHONE's view of THIS Wi-Fi. A
// board absent from it is not "deleted" — the cloud still lists the node; it
// is simply not locally controllable right now (away from home, powered off).
// =============================================================================

import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive/hive.dart';

import 'local_control_service.dart';
import 'local_first_presence.dart';
import 'local_models.dart';
import '../logging/app_logger.dart';
import '../storage/settings_store.dart'; // MOB-06: global PoP fallback (SecureStorage-backed)

/// Same box the pass-5 snapshots use (`she_cache`, opened in main()).
/// Keys are namespaces, not tables — see scene_snapshot.dart.
const String _kBox = 'she_cache';
const String _kKey = 'lan_boards';

/// One board discovered on this Wi-Fi, keyed by its self-reported node_id.
class LanBoard {
  const LanBoard({
    required this.nodeId,
    required this.host,
    this.sku = '',
    this.pop,
    this.deviceNames = const <String>{},
    this.lastSeenMs = 0,
  });

  /// The board's own identity — the `node_id` from `/she/info`, the same
  /// string it uses in its MQTT topics and (after P11) its mDNS TXT record.
  /// Unique per board by construction; empty only for an unprovisioned board.
  final String nodeId;

  /// "192.168.1.42" — how to reach it. Always a resolved IP so launch
  /// warm-up needs no mDNS (same discipline as SettingsStore.localHost).
  final String host;

  final String sku;

  /// This board's PoP (9 digits from its label). Null = use the store's
  /// shared `SettingsStore.localPop` — correct for the single-board homes
  /// the product ships to today, and for any board provisioned with it.
  final String? pop;

  /// Firmware device names this board owns (from its last `/she/info`) —
  /// the scene runner's fallback when a cloud row carries no node id.
  final Set<String> deviceNames;

  /// Milliseconds since epoch of the last successful contact (0 = never).
  final int lastSeenMs;

  LanBoard copyWith({
    String? host,
    String? sku,
    String? pop,
    Set<String>? deviceNames,
    int? lastSeenMs,
  }) =>
      LanBoard(
        nodeId: nodeId,
        host: host ?? this.host,
        sku: sku ?? this.sku,
        pop: pop ?? this.pop,
        deviceNames: deviceNames ?? this.deviceNames,
        lastSeenMs: lastSeenMs ?? this.lastSeenMs,
      );

  Map<String, dynamic> toJson() => {
        'nodeId': nodeId,
        'host': host,
        'sku': sku,
        // MOB-06: the PoP is NEVER persisted — this JSON goes into a plaintext
        // Hive box. It lives only in SecureStorage (the global PoP); after a
        // restart, LanBoard.pop is null and svcForNode falls back to it.
        'names': deviceNames.toList(),
        'seen': lastSeenMs,
      };

  static LanBoard? fromJson(Map<String, dynamic> j) {
    final nodeId = j['nodeId']?.toString() ?? '';
    final host = j['host']?.toString() ?? '';
    if (nodeId.isEmpty || host.isEmpty) return null;
    final names = j['names'];
    return LanBoard(
      nodeId: nodeId,
      host: host,
      sku: j['sku']?.toString() ?? '',
      pop: j['pop']?.toString(),
      deviceNames: names is List
          ? {for (final n in names) n.toString()}
          : const <String>{},
      lastSeenMs: (j['seen'] as num?)?.toInt() ?? 0,
    );
  }
}

/// node_id → board, for every board that answered on this Wi-Fi.
final lanBoardRegistryProvider =
    NotifierProvider<LanBoardRegistry, Map<String, LanBoard>>(
        LanBoardRegistry.new);

class LanBoardRegistry extends Notifier<Map<String, LanBoard>> {
  /// One `LocalControlService` per board (M15 `forBoard`): its own host
  /// binding, its own PoP, its own serialized request queue. The R24 serial
  /// discipline is per board by design — parallel boards must not share a
  /// socket pool or a back-off.
  final Map<String, LocalControlService> _svcByNodeId = {};

  // AUDIT v1 (F2): lastSeen is telemetry, not UI state. It is kept OUT of
  // [state] on purpose — assigning state in `_probeBoard` rebuilt every
  // watcher of the registry (the Devices grid included) on each 20 s poll
  // tick, even though the comment promised it would not.
  final Map<String, int> _lastSeenMs = <String, int>{};

  /// When a board was last heard from (0 = never). Non-reactive: reading it
  /// never rebuilds a widget.
  int lastSeenOf(String nodeId) => _lastSeenMs[nodeId] ?? 0;

  @override
  Map<String, LanBoard> build() {
    // Sync restore from the same Hive box the pass-5 snapshots use. If the
    // box is not open yet (first watch before main() finishes), start empty:
    // M17's launch warm-up runs after main() and refills via discovery.
    final map = <String, LanBoard>{};
    if (!Hive.isBoxOpen(_kBox)) return map;
    try {
      final raw = Hive.box(_kBox).get(_kKey);
      if (raw is String && raw.isNotEmpty) {
        final list = jsonDecode(raw);
        if (list is List) {
          for (final e in list) {
            if (e is Map) {
              final b = LanBoard.fromJson(e.cast<String, dynamic>());
              if (b != null) map[b.nodeId] = b;
            }
          }
        }
      }
    } catch (e) {
      // A corrupt cache entry is expected after a schema change — start empty,
      // discovery refills it.
      appLogger.d('lan board registry restore: cache unreadable: $e');
    }
    return map;
  }

  // ---- Lookups (what consumers actually call) -----------------------------

  /// The service that can drive [nodeId]'s devices RIGHT NOW: that board's
  /// own instance when it is registered, the default service otherwise
  /// (single-board homes and unregistered nodes keep pass-5 behavior).
  ///
  /// When the DEFAULT service is already pointed at this board (single-board
  /// home: its saved host IS the board; or Local Mode just drove it), it is
  /// returned instead of a fresh instance — its warm reachability and cached
  /// host survive, which is exactly the pass-5 behavior a one-board home
  /// must keep.
  LocalControlService svcForNode(String? nodeId) {
    if (nodeId == null || nodeId.isEmpty) return _default;
    final board = state[nodeId];
    if (board == null) return _default;
    if (_default.currentHost == board.host) return _default; // M15: getter
    // MOB-06: board.pop is null after a restart (never persisted); fall back
    // to the SecureStorage-backed global PoP.
    final pop = board.pop ?? SettingsStore.localPop;
    return _svcByNodeId[nodeId] ??=
        LocalControlService.forBoard(ref, host: board.host, pop: pop); // M15
  }

  /// The board owning a firmware device name — the scene runner's fallback
  /// when a cloud row carries no node id. Null when the name is unknown to
  /// every registered board (the caller then uses the default service).
  /// Ambiguous names ("Light 1" on two boards) resolve to whichever board
  /// registered first; the nodeId path in the runner is the exact one.
  LanBoard? boardForDeviceName(String name) {
    for (final b in state.values) {
      if (b.deviceNames.contains(name)) return b;
    }
    return null;
  }

  LocalControlService get _default => ref.read(localControlServiceProvider);

  // ---- Discovery ------------------------------------------------------------

  /// Cheap launch warm-up: one TCP probe + reachability mark per SAVED board
  /// (no mDNS, no sweep), in parallel — M13's economics, per board. Also
  /// warms the DEFAULT service (Local Mode + the queue's fallback path stay
  /// instant in single-board homes).
  Future<void> warmAll() async {
    final boards = state.values.toList();
    await Future.wait([
      // The default's own warm-up (M13): saved host only. In a multi-board
      // home this is one redundant probe at worst — cheap, and it keeps the
      // Local Mode screen's first command LAN-first exactly as in pass 5.
      _default.warmFromSavedHost(),
      for (final b in boards) _probeBoard(b),
    ]);
    _reconcilePresence();
  }

  /// Full discovery: saved hosts + the default service's mDNS hit, each
  /// probed for identity. [sweep] additionally scans the /24 for boards the
  /// other paths missed (M15d `sweepHosts`) — the true multi-board
  /// enumerator, since the mDNS lookup returns only the first responder.
  /// SLOW (~254 probes), so it belongs behind an explicit user action
  /// ("Add board" — M18b), never behind launch or a poll tick.
  Future<int> discoverAll({bool sweep = false}) async {
    final hosts = <String>{for (final b in state.values) b.host};

    // The default service's own discovery (mDNS → saved IP): known API, one
    // responder — still worth folding in (it refreshes the default's cache).
    try {
      final h = await _default.discoverHost();
      if (h != null && h.isNotEmpty) hosts.add(h);
    } catch (e) {
      // No mDNS on this router is common — saved hosts still work.
      appLogger.d('lan board discoverAll: mDNS lookup failed: $e');
    }

    if (sweep) {
      try {
        hosts.addAll(await _default.sweepHosts()); // M15d
      } catch (e) {
        // The sweep is best-effort — failures are expected and ignored.
        appLogger.d('lan board discoverAll: /24 sweep failed: $e');
      }
    }

    final results =
        await Future.wait([for (final h in hosts) _registerHost(h)]);
    _reconcilePresence();
    return results.where((r) => r != null && r.isNotEmpty).length;
  }

  /// Probe one host, learn its identity, register it. Returns the node_id on
  /// success (null when nothing answered / the PoP was wrong). Used by
  /// discovery and by Local Mode's connect (M18) — the screen that has just
  /// driven a board successfully is the best place to teach the registry.
  Future<String?> registerHost(String host, {String? pop}) async {
    final nodeId = await _registerHost(host, pop: pop);
    _reconcilePresence();
    return nodeId;
  }

  Future<String?> _registerHost(String host, {String? pop}) async {
    final svc = LocalControlService.forBoard(ref, host: host, pop: pop); // M15
    final nodeId = await svc.bindTo(host, pop: pop); // M15: probe + /she/info

    // A KNOWN board at a NEW address (DHCP renew) updates in place:
    if (nodeId != null && nodeId.isNotEmpty && state[nodeId]?.host != host) {
      _upsert(state[nodeId]!.copyWith(host: host, lastSeenMs: _nowMs));
    }
    if (nodeId == null || nodeId.isEmpty) return null;

    _svcByNodeId[nodeId] = svc;
    _upsert(LanBoard(
      nodeId: nodeId,
      host: host,
      sku: svc.lastSku ?? '',
      pop: pop ?? state[nodeId]?.pop,
      deviceNames: _namesFromInfo(await svc.readInfo()),
      lastSeenMs: _nowMs,
    ));
    return nodeId;
  }

  Future<void> _probeBoard(LanBoard b) async {
    final svc = svcForNode(b.nodeId);
    // AUDIT v1 (F3): register the service even when svcForNode returned the
    // DEFAULT instance (single-board home, or a board at the default host).
    // Without this, _reconcilePresence saw no service for that node and marked
    // it unreachable on every launch warm-up — presence flickered off for the
    // one board that had just answered.
    _svcByNodeId[b.nodeId] = svc;
    final ok = await svc.reprobe(); // M15: cheap liveness + reachability mark
    // AUDIT v1 (F2): lastSeen is telemetry in a non-reactive map — assigning
    // state here rebuilt every watcher (the Devices grid) on each 20 s poll.
    if (ok) _lastSeenMs[b.nodeId] = _nowMs;
  }

  // ---- Presence (exact, identity-based) --------------------------------------

  /// A board answering means ITS node id is alive — no name mapping. Feeds
  /// the same `lanAliveProvider` the pass-5 name-based path uses, so every
  /// consumer (M8's toggle gate, M9's card repair, M14's banner) benefits
  /// unchanged.
  void _reconcilePresence() {
    final presence = ref.read(lanAliveProvider.notifier);
    for (final b in state.values) {
      final svc = _svcByNodeId[b.nodeId];
      presence.reconcileBoard(b.nodeId,
          reachable: svc?.reachableRecently ?? false);
    }
  }

  // ---- Persistence (same box as the pass-5 snapshots) ------------------------

  void _upsert(LanBoard b) {
    final next = Map<String, LanBoard>.from(state)..[b.nodeId] = b;
    state = next;
    _persist();
  }

  void _persist() {
    if (!Hive.isBoxOpen(_kBox)) return; // build() ran before main() opened it
    try {
      Hive.box(_kBox).put(
          _kKey, jsonEncode([for (final b in state.values) b.toJson()]));
    } catch (e) {
      // Storage error: the registry stays in-memory for this session.
      appLogger.w('lan board registry persist failed: $e');
    }
  }

  static Set<String> _namesFromInfo(LocalBoardInfo? info) {
    if (info == null) return const <String>{};
    return {
      for (final d in info.devices)
        if (d.name != null) d.name!,
    };
  }

  static int get _nowMs => DateTime.now().millisecondsSinceEpoch;
}
