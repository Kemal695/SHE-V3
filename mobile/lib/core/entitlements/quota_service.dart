// =============================================================================
// SHE V3 — Quota conformance (V53, client side)
// =============================================================================
// GET /api/v3/me/quota answers the question the plan card cannot: "do my
// EXISTING resources match my plan?" SEC-06 blocks new over-quota creates;
// the sweep pauses existing excess after a grace window. This model is what
// the banner ("23 devices will pause on 2026-12-20 — choose what stays
// active") and the keeper picker are built on.
//
// Same failure policy as the entitlements client: this is ADVISORY. The
// backend is the gate; a failed fetch here means "no banner", never "the
// customer's devices stop responding in the UI".
// =============================================================================

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';
import '../constants/api_constants.dart';
import '../logging/app_logger.dart';
import '../network/dio_client.dart';
import 'entitlement_service.dart';

/// One concrete resource with its conformance flags.
class QuotaResource {
  const QuotaResource({
    required this.id,
    required this.name,
    required this.locked,
    required this.keeper,
  });

  final String id;
  final String name;
  final bool locked;
  final bool keeper;

  factory QuotaResource.fromJson(Map<String, dynamic> j) => QuotaResource(
        id: '${j['id'] ?? ''}',
        name: '${j['name'] ?? ''}',
        locked: j['locked'] == true,
        keeper: j['keeper'] == true,
      );
}

/// Per-key conformance status: what the plan allows vs what exists.
class QuotaKeyStatus {
  const QuotaKeyStatus({
    required this.key,
    required this.limit,
    required this.total,
    required this.active,
    required this.locked,
    required this.state,
    required this.overSince,
    required this.graceUntil,
    required this.overBy,
    required this.resources,
  });

  final String key;

  /// null = unlimited / not capped by this plan.
  final int? limit;
  final int total;
  final int active;
  final int locked;

  /// WITHIN | GRACE | ENFORCED.
  final String state;
  final DateTime? overSince;
  final DateTime? graceUntil;
  final int overBy;
  final List<QuotaResource> resources;

  bool get isOver => state != 'WITHIN';

  /// Grace date as yyyy-MM-dd (the card's date convention — see plan_card).
  String? get graceDate =>
      graceUntil == null ? null : _plainDate(graceUntil!.toLocal());

  static String _plainDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';

  factory QuotaKeyStatus.fromJson(Map<String, dynamic> j) => QuotaKeyStatus(
        key: '${j['key'] ?? ''}',
        limit: j['limit'] is int ? j['limit'] as int : null,
        total: (j['total'] as num?)?.toInt() ?? 0,
        active: (j['active'] as num?)?.toInt() ?? 0,
        locked: (j['locked'] as num?)?.toInt() ?? 0,
        state: '${j['state'] ?? 'WITHIN'}',
        overSince: j['overSince'] is String
            ? DateTime.tryParse(j['overSince'] as String)
            : null,
        graceUntil: j['graceUntil'] is String
            ? DateTime.tryParse(j['graceUntil'] as String)
            : null,
        overBy: (j['overBy'] as num?)?.toInt() ?? 0,
        resources: (j['resources'] as List? ?? const [])
            .whereType<Map>()
            .map((r) => QuotaResource.fromJson(Map<String, dynamic>.from(r)))
            .toList(),
      );
}

/// The whole snapshot: sweep mode, grace policy and the five countable keys.
class QuotaSnapshot {
  const QuotaSnapshot({
    required this.mode,
    required this.graceDays,
    required this.overLimit,
    required this.keys,
  });

  final String mode;
  final int graceDays;
  final bool overLimit;
  final List<QuotaKeyStatus> keys;

  /// Keys the customer should act on (over quota or already paused).
  List<QuotaKeyStatus> get actionable =>
      keys.where((k) => k.isOver && k.limit != null).toList();

  factory QuotaSnapshot.fromJson(Map<String, dynamic> j) => QuotaSnapshot(
        mode: '${j['mode'] ?? 'off'}',
        graceDays: (j['graceDays'] as num?)?.toInt() ?? 14,
        overLimit: j['overLimit'] == true,
        keys: (j['keys'] as List? ?? const [])
            .whereType<Map>()
            .map((k) => QuotaKeyStatus.fromJson(Map<String, dynamic>.from(k)))
            .toList(),
      );
}

// ---- Provider ----------------------------------------------------------------

/// Fetched alongside the entitlements; invalidate both after a plan change,
/// a purchase, a keeper change or a sweep.
final quotaProvider = FutureProvider<QuotaSnapshot>((ref) async {
  final dio = ref.watch(dioProvider);
  final res = await dio.get<dynamic>('${ApiConstants.apiPrefix}/me/quota');
  final body = res.data;
  if (body is! Map) {
    throw const FormatException('quota response was not an object');
  }
  return QuotaSnapshot.fromJson(Map<String, dynamic>.from(body));
});

/// Bumped whenever the set of paused resources can have changed (keeper save,
/// plan change, sweep). Resource-list providers — [homeNodesProvider] and the
/// flat device list built on it — watch this so a keeper choice shows up on the
/// Devices tab immediately instead of after the next manual refresh.
///
/// The quota snapshot alone is not enough: the device rows carry their own
/// `is_locked` flag from `/nodes/{id}/devices`, a different request. Invalidating
/// only [quotaProvider] refreshed the banner but left the device list stale,
/// which is exactly the "saved my choices, nothing changed" report.
final quotaEpochProvider = StateProvider<int>((ref) => 0);

/// Read without letting a failure block the caller (same contract as
/// [readEntitlementsOrNull]).
Future<QuotaSnapshot?> _readQuotaSafely(
    Future<QuotaSnapshot> Function() read) async {
  try {
    return await read();
  } catch (e) {
    appLogger.d('quota read failed, treating as none: $e');
    return null;
  }
}

Future<QuotaSnapshot?> readQuotaOrNull(WidgetRef ref) =>
    _readQuotaSafely(() => ref.read(quotaProvider.future));

/// Same read for notifier/provider contexts, where `ref` is a [Ref] rather
/// than a [WidgetRef]. Riverpod's Ref and WidgetRef are separate interfaces.
Future<QuotaSnapshot?> readQuotaOrNullFromRef(Ref ref) =>
    _readQuotaSafely(() => ref.read(quotaProvider.future));

/// Raised when a command targets a device the current plan has paused.
///
/// The cloud write path already rejects these with `RESOURCE_LOCKED`, but the
/// app's local-first path talks straight to the board and would otherwise be
/// a side door around the plan limit. Local command senders must check
/// [isDevicePausedByQuota] before calling `LocalControlService.sendCommand`.
class QuotaPausedDevice implements Exception {
  const QuotaPausedDevice(this.deviceLabel);

  final String deviceLabel;

  @override
  String toString() => 'This device is paused — your plan limit was exceeded.';
}

bool _devicePaused(
  QuotaSnapshot? snapshot, {
  String? deviceId,
  String? deviceName,
}) {
  if (snapshot == null) return false;

  for (final key in snapshot.keys) {
    if (key.key != 'devices.total') continue;
    for (final resource in key.resources) {
      if (!resource.locked) continue;
      if (deviceId != null && resource.id == deviceId) return true;
      if (deviceName != null &&
          resource.name.toLowerCase() == deviceName.toLowerCase()) {
        return true;
      }
    }
  }
  return false;
}

/// True when the live quota snapshot marks this device as soft-paused.
///
/// Fail open when the snapshot cannot be read: local-first control is meant to
/// keep working offline, and a transient quota fetch failure must not turn the
/// whole house into a dead UI. The cloud path remains the enforcement authority.
Future<bool> isDevicePausedByQuota(
  Ref ref, {
  String? deviceId,
  String? deviceName,
}) async {
  return _devicePaused(
    await readQuotaOrNullFromRef(ref),
    deviceId: deviceId,
    deviceName: deviceName,
  );
}

/// Widget-side variant of [isDevicePausedByQuota].
Future<bool> isDevicePausedByQuotaFromWidget(
  WidgetRef ref, {
  String? deviceId,
  String? deviceName,
}) async {
  return _devicePaused(
    await readQuotaOrNull(ref),
    deviceId: deviceId,
    deviceName: deviceName,
  );
}

/// The customer's "keep these" choice for one key. Returns true on success;
/// on failure the caller shows a retry (the sweep keeps the previous choice).
Future<bool> setQuotaKeepers(
    WidgetRef ref, String key, List<String> keepIds) async {
  try {
    final dio = ref.read(dioProvider);
    await dio.put<dynamic>(
      '${ApiConstants.apiPrefix}/me/quota/keepers',
      data: {'key': key, 'keepIds': keepIds},
    );
    // Both views change: the quota flags AND the plan-card usage numbers
    // (a lock stops counting as "used").
    ref.invalidate(quotaProvider);
    ref.invalidate(entitlementsProvider);
    // The device/node lists carry their own `is_locked` flags from a different
    // endpoint, so they must be told to refetch too — otherwise the keeper
    // choice silently applies in the DB while the Devices tab looks untouched.
    ref.read(quotaEpochProvider.notifier).state++;
    return true;
  } catch (e) {
    appLogger.w('keeper save failed for $key: $e');
    return false;
  }
}

/// Label for a countable key, shared by the banner and the keeper sheet.
String quotaKeyLabel(String key, AppLocalizations? l10n) => switch (key) {
      'devices.total' => l10n?.devices ?? 'Devices',
      'scenes.max_scenes' => l10n?.scenes ?? 'Scenes',
      'automations.max_rules' => l10n?.automations ?? 'Automations',
      'members.max_members' => l10n?.members ?? 'Members',
      'homes.max_homes' => l10n?.homes ?? 'Homes',
      _ => key,
    };
