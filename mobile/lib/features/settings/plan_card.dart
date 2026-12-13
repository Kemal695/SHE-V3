// =============================================================================
// SHE V3 — Plan card (SEC-06)
// =============================================================================
// "Which plan am I on?" answered from the same endpoint the app already calls
// for limits: GET /api/v3/me/entitlements now carries a `plan` block next to
// the key list, and this card renders it at the top of Settings.
//
// Failure policy: the card is purely informational, so if the entitlements
// fetch fails (or an older backend sends no plan block) it simply does not
// build — Settings must never be blocked by a monetisation read.
//
// The quota rows are ADVISORY display, not enforcement: the backend decides
// what a request may do; this only shows the customer where they stand.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/entitlements/entitlement_service.dart';
import '../../core/entitlements/quota_service.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/widgets/she_kit.dart';
import '../../l10n/app_localizations.dart';
import 'quota_keeper_sheet.dart';

/// Current plan: name + tier, renewal/expiry line, usage vs limits, upgrade CTA.
class PlanCard extends ConsumerWidget {
  const PlanCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(entitlementsProvider);

    // Hidden while loading and hidden on failure — never a spinner, never an
    // error, never in the way of the rest of Settings.
    final ents = async.valueOrNull;
    final plan = ents?.plan;
    if (ents == null || plan == null) return const SizedBox.shrink();

    final l10n = AppLocalizations.of(context);

    // Quota conformance (V53): same failure policy — no fetch, no banner. The
    // banner only exists to offer the keeper choice, so a customer who is
    // within their plan never sees it.
    final quota = ref.watch(quotaProvider).valueOrNull;
    final overKey = quota == null || !quota.overLimit
        ? null
        : (quota.actionable.isNotEmpty ? quota.actionable.first : null);

    // The counted quotas the plan defines, in card order. Keys the plan does
    // not list are skipped — the card shows what the customer's plan measures,
    // not a fixed template.
    final quotas = <(String, String)>[
      ('devices.total', l10n?.devices ?? 'Devices'),
      ('scenes.max_scenes', l10n?.scenes ?? 'Scenes'),
      ('automations.max_rules', l10n?.automations ?? 'Automations'),
      ('members.max_members', l10n?.members ?? 'Members'),
      ('homes.max_homes', l10n?.homes ?? 'Homes'),
    ];
    final rows = <Widget>[
      for (final (key, label) in quotas)
        if (ents[key] != null) _quotaRow(context, ents[key]!, label),
    ];

    // Always offer a route to the plan picker. It used to be gated to Free /
    // inactive plans, so a paying customer had no way to change or compare
    // plans — the only button they saw was "Choose what stays active".
    final showPlansButton = true;

    return SHECard(
      padding: const EdgeInsets.all(V3Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n?.yourPlan ?? 'Your plan',
                      style: TextStyle(
                        color: V3Colors.dim,
                        fontSize: V3Typography.overlineSize,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 1.2,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      plan.name,
                      style: TextStyle(
                        color: V3Colors.ink,
                        fontSize: V3Typography.titleSize,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: V3Spacing.sm),
              _tierBadge(context, plan.tier),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _statusLine(plan, l10n),
            style: TextStyle(
              color: _statusColor(plan),
              fontSize: V3Typography.body,
            ),
          ),
          if (rows.isNotEmpty) ...[
            const SizedBox(height: V3Spacing.md),
            Text(
              l10n?.planUsage ?? 'Usage',
              style: TextStyle(
                color: V3Colors.dim,
                fontSize: V3Typography.overlineSize,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: V3Spacing.sm),
            ...rows,
          ],
          if (ents.grants.isNotEmpty) ...[
            const SizedBox(height: V3Spacing.md),
            Text(
              l10n?.planGrants ?? 'Active bonuses',
              style: TextStyle(
                color: V3Colors.dim,
                fontSize: V3Typography.overlineSize,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: V3Spacing.sm),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [for (final g in ents.grants) _grantChip(context, g, l10n)],
            ),
          ],
          if (overKey != null) ...[
            const SizedBox(height: V3Spacing.md),
            _overQuotaBanner(context, overKey, l10n),
          ],
          if (showPlansButton) ...[
            const SizedBox(height: V3Spacing.md),
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: () => context.push('/plans'),
                child: Text(
                  // Free (no subscription row) upgrades; every named plan —
                  // including an ACTIVE paid one — opens the picker to change
                  // or compare plans.
                  plan.status == null
                      ? (l10n?.upgrade ?? 'Upgrade')
                      : (l10n?.viewPlans ?? 'View plans'),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// The V53 conformance banner: "$label · active/limit — the excess pauses on
  /// <date> / n paused", with the keeper picker behind the CTA. Paused is a
  /// soft state — nothing was deleted — so the tone is a warning, not an
  /// error.
  Widget _overQuotaBanner(
      BuildContext context, QuotaKeyStatus k, AppLocalizations? l10n) {
    final label = quotaKeyLabel(k.key, l10n);
    final detail = k.state == 'ENFORCED'
        ? (l10n?.quotaPausedCount('${k.locked}') ?? '${k.locked} paused')
        : (k.graceDate != null
            ? (l10n?.planQuotaOverUntil(k.graceDate!) ??
                'The excess pauses on ${k.graceDate}.')
            : (l10n?.planQuotaOverTitle ?? 'Over your plan limit'));

    return Container(
      padding: const EdgeInsets.all(V3Spacing.md),
      decoration: BoxDecoration(
        color: V3Colors.warning.withValues(alpha: 0.10),
        borderRadius: BorderRadius.circular(V3Radius.md),
        border: Border.all(color: V3Colors.warningAlt.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(
                Icons.pause_circle_outline_rounded,
                color: V3Colors.warningAlt,
                size: 20,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n?.planQuotaOverTitle ?? 'Over your plan limit',
                      style: TextStyle(
                        color: V3Colors.warningAlt,
                        fontSize: V3Typography.body,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '$label · ${k.active}/${k.limit} · $detail',
                      style: TextStyle(
                        color: V3Colors.text2,
                        fontSize: V3Typography.body,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: V3Spacing.sm),
          SizedBox(
            width: double.infinity,
            child: FilledButton.tonal(
              onPressed: () => showQuotaKeeperSheet(context),
              child: Text(
                l10n?.planQuotaChooseCta ?? 'Choose what stays active',
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Small pill with the tier code (FREE / STANDARD / PREMIUM...). The tier is
  /// a stable catalog code, not prose, so it is shown verbatim.
  Widget _tierBadge(BuildContext context, String tier) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: V3Colors.primary.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(V3Radius.full),
        border: Border.all(color: V3Colors.primary.withValues(alpha: 0.4)),
      ),
      child: Text(
        tier,
        style: TextStyle(
          color: V3Colors.primary,
          fontSize: V3Typography.badge,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.8,
        ),
      ),
    );
  }

  /// "Renews 2027-01-04" / "Expires ..." / the lapsed status / "Free plan".
  String _statusLine(PlanInfo plan, AppLocalizations? l10n) {
    if (plan.isFree && plan.status == null) {
      return l10n?.planStatusFree ?? 'Free plan';
    }
    final end = plan.periodEnd;
    final date = end == null ? null : _formatDate(end.toLocal());
    switch (plan.status) {
      case 'ACTIVE':
        // CANCELED keeps entitlements until periodEnd, so "renews" would be a
        // lie — that case is handled below.
        if (date != null) {
          return l10n?.planRenewsOn(date) ?? 'Renews $date';
        }
        return l10n?.planStatusActive ?? 'Active';
      case 'TRIALING':
        return date != null
            ? (l10n?.planRenewsOn(date) ?? 'Renews $date')
            : (l10n?.planStatusTrialing ?? 'Trial');
      case 'CANCELED':
        // Cancellation requested but the paid period still runs.
        return date != null
            ? (l10n?.planExpiresOn(date) ?? 'Expires $date')
            : (l10n?.planStatusCanceled ?? 'Cancelled');
      case 'PAST_DUE':
        return l10n?.planStatusPastDue ?? 'Payment past due';
      case 'EXPIRED':
        return l10n?.planStatusExpired ?? 'Expired';
      case 'PAUSED':
        return l10n?.planStatusPaused ?? 'Paused';
      default:
        return plan.status ?? (l10n?.planStatusFree ?? 'Free plan');
    }
  }

  Color _statusColor(PlanInfo plan) {
    if (plan.isFree && plan.status == null) return V3Colors.text2;
    return switch (plan.status) {
      'ACTIVE' || 'TRIALING' => V3Colors.successAlt,
      'CANCELED' => V3Colors.warningAlt,
      'PAST_DUE' => V3Colors.warningAlt,
      'EXPIRED' || 'PAUSED' => V3Colors.errorAlt,
      _ => V3Colors.text2,
    };
  }

  /// A chip for one grant beyond the plan: "Bonus · Devices · 10 · until
  /// 2027-01-04". Customers should be able to SEE what they were given — a
  /// gift nobody notices is a gift support has to re-explain on every call.
  Widget _grantChip(
      BuildContext context, EntitlementGrant g, AppLocalizations? l10n) {
    final parts = <String>[
      g.isCampaign ? (g.name ?? (l10n?.planGift ?? 'Gift')) : (l10n?.planBonus ?? 'Bonus'),
      _grantFeatureLabel(g),
      if (_grantValueLabel(g, l10n) case final v?) v,
      if (g.expiresAt case final at?)
        (l10n?.planGrantUntil(_plainDate(at)) ?? 'until ${_plainDate(at)}'),
    ];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: V3Colors.success.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(V3Radius.full),
        border: Border.all(color: V3Colors.success.withValues(alpha: 0.4)),
      ),
      child: Text(
        parts.join(' · '),
        style: TextStyle(
          color: V3Colors.success,
          fontSize: V3Typography.badge,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  String _grantFeatureLabel(EntitlementGrant g) {
    const labels = {
      'devices.total': 'Devices',
      'scenes.max_scenes': 'Scenes',
      'automations.max_rules': 'Automations',
      'automations.schedules': 'Schedules',
      'members.max_members': 'Members',
      'homes.max_homes': 'Homes',
      'energy.basic_monitoring': 'Energy monitoring',
      'energy.history_days': 'Energy history (days)',
      'voice.wake_word': 'Wake word',
      'voice.background_listening': 'Background listening',
      'voice.custom_commands': 'Custom commands',
      'voice.max_custom_commands': 'Custom commands',
    };
    return labels[g.key] ??
        g.key.split('.').last.replaceAll('_', ' ');
  }

  /// Numeric grants show the value; booleans are carried by the label itself
  /// ("Energy monitoring" says on; "off" would be a restriction, shown as such).
  String? _grantValueLabel(EntitlementGrant g, AppLocalizations? l10n) {
    final v = g.value;
    if (v is bool) return v ? null : 'off';
    if (v is num) return v == -1 ? (l10n?.planQuotaUnlimited ?? 'Unlimited') : '$v';
    return null;
  }

  /// Dates stay plain yyyy-MM-dd, like every other date on this card (intl's
  /// date symbols are never initialised — DateFormat would throw).
  String _plainDate(String iso) => iso.split('T').first;

  /// "Label   used / limit" plus a thin bar. Unlimited (-1) shows no bar —
  /// there is nothing to fill; a missing `used` shows the limit only.
  Widget _quotaRow(BuildContext context, Entitlement e, String label) {
    final l10n = AppLocalizations.of(context);
    final limit = e.limit;
    if (limit == null) return const SizedBox.shrink();

    final String value;
    double? progress;
    if (limit < 0) {
      value = l10n?.planQuotaUnlimited ?? 'Unlimited';
    } else if (e.used == null) {
      value = '$limit';
    } else {
      value = l10n?.planQuotaUsedOfLimit('${e.used}', '$limit') ??
          '${e.used} / $limit';
      progress = limit > 0 ? (e.used! / limit).clamp(0.0, 1.0) : 1.0;
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: V3Spacing.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: V3Colors.text2,
                    fontSize: V3Typography.body,
                  ),
                ),
              ),
              Text(
                value,
                style: TextStyle(
                  color: progress != null && progress >= 1.0
                      ? V3Colors.warningAlt
                      : V3Colors.ink,
                  fontSize: V3Typography.body,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (progress != null) ...[
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(V3Radius.full),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 3,
                backgroundColor: V3Colors.fill,
                color: progress >= 1.0 ? V3Colors.warningAlt : V3Colors.primary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Manual yyyy-MM-dd (ISO 8601 calendar date). The app depends on intl but
  /// never initialises its date-symbol data, so DateFormat with a non-default
  /// locale would throw; a plain calendar date needs none of that.
  static String _formatDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-'
      '${d.month.toString().padLeft(2, '0')}-'
      '${d.day.toString().padLeft(2, '0')}';
}
