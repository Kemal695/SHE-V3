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

/// Read without letting a failure block the caller (same contract as
/// [readEntitlementsOrNull]).
Future<QuotaSnapshot?> readQuotaOrNull(WidgetRef ref) async {
  try {
    return await ref.read(quotaProvider.future);
  } catch (e) {
    appLogger.d('quota read failed, treating as none: $e');
    return null;
  }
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
