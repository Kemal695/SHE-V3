// =============================================================================
// SHE V3 — Entitlements (client side of the entitlement system)
// =============================================================================
// The backend has answered "what may this customer do?" since V46:
//
//   GET /api/v3/me/entitlements
//     -> [{ key, value, used, unit, lockedReason, upsellHint }, ...]
//
// Nothing in the app consumed it, so a feature the customer had not paid for
// simply failed — usually as a generic error after a round-trip. This turns that
// into a sentence: "your plan doesn't include scheduled automations", with the
// upgrade the backend suggests.
//
// IMPORTANT — this is ADVISORY, not the gate.
// The backend enforces every key at its own enforcement point. This layer only
// exists to answer BEFORE the request goes out. That is why `allows()` returns
// true for a key it does not know: if the list failed to load, the right thing
// is to let the request proceed and let the server refuse it properly, not to
// silently disable a feature the customer may well have paid for.
// =============================================================================

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constants/api_constants.dart';
import '../logging/app_logger.dart';
import '../../l10n/app_localizations.dart';
import '../network/dio_client.dart';

/// One entitlement key, as the server sees it right now.
class Entitlement {
  const Entitlement({
    required this.key,
    this.value,
    this.used,
    this.unit,
    this.lockedReason,
    this.upsellHint,
  });

  final String key;

  /// num or bool. Numeric values use -1 for "unlimited".
  final Object? value;

  /// Current usage, when the key has a counter (devices, scenes, members...).
  final int? used;

  /// 'count' or 'boolean'.
  final String? unit;

  /// null when allowed; 'PLAN' | 'LIMIT_REACHED' | 'OVERRIDE' when locked.
  final String? lockedReason;

  /// e.g. {'plan': 'PREMIUM', 'feature': 'more_devices'}.
  final Map<String, dynamic>? upsellHint;

  bool get isAllowed => lockedReason == null;

  /// -1 means unlimited; null means the key is boolean or absent.
  int? get limit {
    final v = value;
    if (v is num) return v.toInt();
    return null;
  }

  bool get isUnlimited => limit == -1;

  factory Entitlement.fromJson(Map<String, dynamic> j) {
    return Entitlement(
      key: (j['key'] ?? '') as String,
      value: j['value'],
      used: j['used'] is num ? (j['used'] as num).toInt() : null,
      unit: j['unit'] as String?,
      lockedReason: j['lockedReason'] as String?,
      upsellHint: j['upsellHint'] is Map
          ? Map<String, dynamic>.from(j['upsellHint'] as Map)
          : null,
    );
  }
}

/// The customer's plan, as reported next to the entitlement list
/// (GET /api/v3/me/entitlements → body['plan']). Jackson serialises with
/// NON_NULL, so absent fields (status/periodEnd on the Free fallback) are
/// simply omitted on the wire — [fromJson] treats every field as optional
/// except the identity ones the backend always sends.
class PlanInfo {
  const PlanInfo({
    required this.id,
    required this.tier,
    required this.name,
    this.legacyPlan,
    this.source,
    this.status,
    this.periodEnd,
    this.graceUntil,
    this.priceEtb,
    this.priceEtbAnnual,
    required this.effectiveTier,
    this.isFree = false,
  });

  /// e.g. 'plan_free', 'plan_premium'.
  final String id;

  /// e.g. 'FREE' | 'STANDARD' | 'PREMIUM' — the paid tier the row names.
  final String tier;

  /// Display name, e.g. 'Free', 'Premium'.
  final String name;

  /// Pre-V46 plan code (B2C_FREE...), informational.
  final String? legacyPlan;

  /// 'SUBSCRIPTION' | 'TENANT' | 'FREE_FALLBACK'.
  final String? source;

  /// Subscription lifecycle: ACTIVE | TRIALING | PAST_DUE | CANCELED | EXPIRED
  /// | PAUSED. Null on the Free fallback (nothing was ever subscribed to).
  final String? status;

  /// When the current paid period ends / renewed. Null on Free.
  final DateTime? periodEnd;

  /// Dunning grace deadline while PAST_DUE, null otherwise.
  final DateTime? graceUntil;

  /// Monthly price in ETB (0 for Free).
  final double? priceEtb;

  /// Annual price in ETB (0 for Free).
  final double? priceEtbAnnual;

  /// What the engine actually applies right now — an EXPIRED/PAST_DUE-beyond-
  /// grace subscription reports 'FREE' here even though [tier] still names the
  /// plan the customer bought.
  final String effectiveTier;

  /// True for the Free fallback AND for paid plans that have lapsed to FREE
  /// (see [effectiveTier] — the backend sets this flag from that matrix).
  final bool isFree;

  /// Convenience: a live, paying subscription. Free fallback is never ACTIVE.
  bool get isActive => status == 'ACTIVE';

  factory PlanInfo.fromJson(Map<String, dynamic> j) {
    DateTime? parse(Object? v) =>
        v is String && v.isNotEmpty ? DateTime.tryParse(v) : null;

    return PlanInfo(
      id: (j['id'] ?? '') as String,
      tier: (j['tier'] ?? '') as String,
      name: (j['name'] ?? '') as String,
      legacyPlan: j['legacyPlan'] as String?,
      source: j['source'] as String?,
      status: j['status'] as String?,
      periodEnd: parse(j['periodEnd']),
      graceUntil: parse(j['graceUntil']),
      priceEtb: j['priceEtb'] is num ? (j['priceEtb'] as num).toDouble() : null,
      priceEtbAnnual:
          j['priceEtbAnnual'] is num ? (j['priceEtbAnnual'] as num).toDouble() : null,
      effectiveTier: (j['effectiveTier'] ?? '') as String,
      isFree: j['isFree'] == true,
    );
  }
}

/// One benefit currently granted beyond the plan — a support boost or a
/// campaign giveaway ("Holiday bundle"). Mirrors the backend's GrantView.
class EntitlementGrant {
  const EntitlementGrant({
    required this.source,
    required this.key,
    this.operation,
    this.value,
    this.grantedAt,
    this.expiresAt,
    this.reason,
    this.name,
  });

  /// `OVERRIDE` (a support grant/restriction) or `CAMPAIGN` (a giveaway).
  final String source;
  final String key;
  final String? operation;

  /// `int` for numeric keys, `bool` for booleans.
  final Object? value;
  final String? grantedAt;
  final String? expiresAt;
  final String? reason;

  /// Campaign name when [source] is `CAMPAIGN`.
  final String? name;

  bool get isCampaign => source == 'CAMPAIGN';

  factory EntitlementGrant.fromJson(Map<String, dynamic> j) {
    return EntitlementGrant(
      source: (j['source'] ?? '') as String,
      key: (j['key'] ?? '') as String,
      operation: j['operation'] as String?,
      value: j['value'],
      grantedAt: j['grantedAt'] as String?,
      expiresAt: j['expiresAt'] as String?,
      reason: j['reason'] as String?,
      name: j['name'] as String?,
    );
  }
}

/// The customer's whole entitlement set, keyed for lookup.
class Entitlements {
  /// [plan] and [grants] are optional so pre-plan callers (and tests) keep
  /// compiling; they are empty/null when the response carried no plan block
  /// or no grants, or the fetch failed.
  const Entitlements(this.byKey, [this.plan, this.grants = const []]);

  final Map<String, Entitlement> byKey;

  /// The plan block, when the endpoint supplied one.
  final PlanInfo? plan;

  /// Active grants beyond the plan (support overrides + campaign giveaways).
  final List<EntitlementGrant> grants;

  Entitlement? operator [](String key) => byKey[key];

  bool get isEmpty => byKey.isEmpty;

  /// Advisory check. The rule depends on whether the server published a
  /// complete catalog:
  ///
  /// * **Plan block present** (backend 2026-12-10+): the key list is complete,
  ///   so an absent key means "the plan does not include this". Denied — this
  ///   is what stops a Free customer from switching on Robi's wake word, which
  ///   the Free plan has no row for.
  /// * **No plan block** (older backend): keys are only present when the plan
  ///   defines them, so absence is ambiguous. Unknown keys stay allowed and the
  ///   backend stays the authority — silently disabling a paid feature would be
  ///   worse than a doomed request.
  bool allows(String key) {
    final e = byKey[key];
    if (e == null) return plan == null;
    return e.isAllowed;
  }

  /// Convenience for numeric quotas: true when `used` still fits under `limit`.
  bool hasRoom(String key) {
    final e = byKey[key];
    if (e == null) return plan == null;
    if (!e.isAllowed) return false;
    if (e.isUnlimited) return true;
    final limit = e.limit;
    final used = e.used;
    if (limit == null || used == null) return true;
    return used < limit;
  }
}

// ---- Provider ----------------------------------------------------------------

/// AUDIT v1 (F9): one fetch with a 5 s cap and a single retry on failure.
/// Dio's default connect (8 s) / receive (15 s) could leave a cold start
/// waiting on the socket; callers treat a total failure as "no entitlements"
/// (advisory gate), so bounding it keeps the UI responsive.
Future<Response<dynamic>> _fetchEntitlements(Dio dio, String url) async {
  const timeout = Duration(seconds: 5);
  for (var attempt = 0; attempt < 2; attempt++) {
    try {
      return await dio.get<dynamic>(url).timeout(timeout);
    } catch (e) {
      if (attempt == 0) continue;
      rethrow;
    }
  }
  throw StateError('unreachable');
}

/// Fetched once per session and cached by Riverpod; call
/// `ref.invalidate(entitlementsProvider)` after anything that could change a
/// plan (a purchase, an admin grant).
final entitlementsProvider = FutureProvider<Entitlements>((ref) async {
  final dio = ref.watch(dioProvider);
  // AUDIT v1 (F9): bound a cold-start fetch with a 5 s timeout and one retry
  // instead of waiting on Dio's default 8 s connect / 15 s receive on a cold
  // socket. `readEntitlementsOrNull` turns a total failure into null (the
  // advisory "cachedOrFree" behavior — device control is never gated on it).
  final url = '${ApiConstants.apiPrefix}/me/entitlements';
  final res = await _fetchEntitlements(dio, url);

  final body = res.data;
  final list = (body is Map && body['data'] is List) ? body['data'] as List : const [];

  final map = <String, Entitlement>{};
  for (final raw in list) {
    if (raw is Map) {
      final e = Entitlement.fromJson(Map<String, dynamic>.from(raw));
      if (e.key.isNotEmpty) map[e.key] = e;
    }
  }

  // The plan block (SEC-06) sits next to `data`. Older backends omit it —
  // a null plan simply means "no card to show", never an error.
  PlanInfo? plan;
  if (body is Map && body['plan'] is Map) {
    plan = PlanInfo.fromJson(Map<String, dynamic>.from(body['plan'] as Map));
  }

  // Grants beyond the plan (dynamic entitlements): each active support
  // override or campaign giveaway, per key. Older backends omit the array.
  var grants = const <EntitlementGrant>[];
  if (body is Map && body['grants'] is List) {
    grants = (body['grants'] as List)
        .whereType<Map>()
        .map((g) => EntitlementGrant.fromJson(Map<String, dynamic>.from(g)))
        .where((g) => g.key.isNotEmpty)
        .toList();
  }

  return Entitlements(map, plan, grants);
});

/// Read the entitlements without letting a network failure block the caller.
/// Returns null when the list could not be loaded at all.
Future<Entitlements?> readEntitlementsOrNull(WidgetRef ref) async {
  try {
    return await ref.read(entitlementsProvider.future);
  } catch (e) {
    // Expected offline / transient failure: the backend stays the gate.
    appLogger.d('entitlements read failed, treating as none: $e');
    return null;
  }
}

// ---- Upsell sheet ------------------------------------------------------------

/// Explain a lock instead of failing. Shows what is missing and, when the backend
/// supplied an `upsellHint`, which plan would unlock it.
Future<void> showEntitlementLock(
  BuildContext context,
  Entitlement? entitlement, {
  String? featureLabel,
}) async {
  final theme = Theme.of(context);
  final name = featureLabel ?? entitlement?.key ?? 'This feature';

  final limit = entitlement?.limit;
  final used = entitlement?.used;

  final reason = switch (entitlement?.lockedReason) {
    'PLAN' => "Your current plan doesn't include $name.",
    'LIMIT_REACHED' => (limit != null && limit >= 0 && used != null)
        ? "You've reached your plan's limit for $name ($used of $limit)."
        : "You've reached your plan's limit for $name.",
    'OVERRIDE' => '$name is currently restricted on your account. '
        'Contact support if that looks wrong.',
    _ => "$name isn't available right now.",
  };

  final upgrade = entitlement?.upsellHint?['plan'];

  await showModalBottomSheet<void>(
    context: context,
    backgroundColor: theme.colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(24, 24, 24, 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.lock_outline, color: theme.colorScheme.primary),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Not included in your plan',
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(reason, style: theme.textTheme.bodyMedium),
          if (upgrade != null) ...[
            const SizedBox(height: 8),
            Text(
              AppLocalizations.of(ctx)?.availableOnPlan(upgrade) ??
                  'Available on the $upgrade plan.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.primary,
              ),
            ),
          ],
          const SizedBox(height: 20),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(AppLocalizations.of(ctx)?.gotIt ?? 'Got it'),
            ),
          ),
        ],
      ),
    ),
  );
}
