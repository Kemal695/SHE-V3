// =============================================================================
// SHE V3 — Quota keeper sheet (V53)
// =============================================================================
// "Choose what stays active." When a customer is over their plan, the sweep
// pauses the excess after the grace window — this sheet is where they decide
// WHICH resources survive. Keepers are locked last; unchecked resources pause
// (nothing is deleted, and everything comes back the moment they conform
// again: upgrade, a bonus, or deleting other resources).
//
// The sheet is purely additive: it opens only from the plan card's over-limit
// banner, so a customer who is within their plan never sees it.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/entitlements/quota_service.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../l10n/app_localizations.dart';

/// Bottom sheet listing every actionable key with its resources as checkable
/// rows. Save writes one keeper set per key; a key is only submitted when the
/// selection actually changed.
Future<void> showQuotaKeeperSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    builder: (_) => const _QuotaKeeperSheet(),
  );
}

class _QuotaKeeperSheet extends ConsumerStatefulWidget {
  const _QuotaKeeperSheet();

  @override
  ConsumerState<_QuotaKeeperSheet> createState() => _QuotaKeeperSheetState();
}

class _QuotaKeeperSheetState extends ConsumerState<_QuotaKeeperSheet> {
  /// key -> selected resource ids. Initialised from the snapshot on first
  /// build: explicit keepers first, then unlocked resources up to the limit.
  final Map<String, Set<String>> _selected = {};
  bool _saving = false;

  void _initFrom(QuotaSnapshot quota) {
    for (final k in quota.actionable) {
      if (_selected.containsKey(k.key)) continue;
      final keepers =
          k.resources.where((r) => r.keeper).map((r) => r.id).toList();
      if (keepers.isNotEmpty) {
        _selected[k.key] = keepers.toSet();
        continue;
      }
      // No explicit choice yet: preselect the unlocked resources up to the
      // limit, oldest first (the sweep's own default is "oldest survive").
      final unlocked = k.resources.where((r) => !r.locked).map((r) => r.id);
      _selected[k.key] = unlocked.take(k.limit ?? 0).toSet();
    }
  }

  Future<void> _save(List<QuotaKeyStatus> keys) async {
    setState(() => _saving = true);
    var allOk = true;
    for (final k in keys) {
      final selection = _selected[k.key];
      if (selection == null) continue;
      final current = {
        for (final r in k.resources)
          if (r.keeper) r.id,
      };
      if (selection.length == current.length &&
          selection.containsAll(current)) {
        continue; // unchanged — nothing to write
      }
      final ok = await setQuotaKeepers(ref, k.key, selection.toList());
      if (!ok) allOk = false;
    }
    if (!mounted) return;
    setState(() => _saving = false);
    final l10n = AppLocalizations.of(context);
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(allOk
          ? (l10n?.quotaKeepersSaved ?? 'Saved — your choices apply immediately')
          : (l10n?.quotaKeepersFailed ?? 'Could not save — try again')),
    ));
    if (allOk && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final async = ref.watch(quotaProvider);

    return async.when(
      loading: () => const SizedBox(
        height: 280,
        child: Center(child: CircularProgressIndicator()),
      ),
      error: (e, _) => SizedBox(
        height: 280,
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(V3Spacing.lg),
            child: Text(
              l10n?.quotaKeepersFailed ?? 'Could not save — try again',
              style: TextStyle(color: V3Colors.text2),
            ),
          ),
        ),
      ),
      data: (quota) {
        _initFrom(quota);
        final keys = quota.actionable;

        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.of(context).size.height * 0.82,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                      V3Spacing.lg, V3Spacing.lg, V3Spacing.lg, 0),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        l10n?.quotaKeepersTitle ?? 'Choose what stays active',
                        style: TextStyle(
                          color: V3Colors.ink,
                          fontSize: V3Typography.titleSize,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        l10n?.quotaKeepersHint ??
                            'Unchecked resources pause when the grace window '
                                'ends. Nothing is deleted — upgrade, a bonus or '
                                'deleting others brings them back.',
                        style: TextStyle(
                          color: V3Colors.text2,
                          fontSize: V3Typography.body,
                        ),
                      ),
                    ],
                  ),
                ),
                if (keys.isEmpty)
                  Padding(
                    padding: const EdgeInsets.all(V3Spacing.lg),
                    child: Text(
                      l10n?.quotaAllWithin ??
                          "You're within your plan — nothing to choose.",
                      style: TextStyle(color: V3Colors.text2),
                    ),
                  )
                else
                  Flexible(
                    child: ListView.builder(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(
                          horizontal: V3Spacing.lg, vertical: V3Spacing.md),
                      itemCount: keys.length,
                      itemBuilder: (context, i) =>
                          _keySection(context, keys[i], l10n),
                    ),
                  ),
                if (keys.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(V3Spacing.lg, 0,
                        V3Spacing.lg, V3Spacing.md),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: _saving ? null : () => _save(keys),
                        child: Text(_saving
                            ? '…'
                            : (l10n?.quotaKeepersSave ?? 'Save choices')),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// One key: header (label, active/limit, grace date) + its resource rows.
  Widget _keySection(
      BuildContext context, QuotaKeyStatus k, AppLocalizations? l10n) {
    final selected = _selected[k.key] ?? <String>{};
    final limit = k.limit ?? 0;
    final overCount = selected.length > limit;

    return Padding(
      padding: const EdgeInsets.only(bottom: V3Spacing.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  quotaKeyLabel(k.key, l10n),
                  style: TextStyle(
                    color: V3Colors.ink,
                    fontSize: V3Typography.body,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              Text(
                l10n?.quotaKeepersSelected('${selected.length}', '$limit') ??
                    '${selected.length} / $limit',
                style: TextStyle(
                  color: overCount ? V3Colors.errorAlt : V3Colors.text2,
                  fontSize: V3Typography.badge,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
          if (k.graceDate case final String date when k.state == 'GRACE')
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(
                l10n?.planQuotaOverUntil(date) ??
                    'The excess pauses on $date.',
                style: TextStyle(
                  color: V3Colors.warningAlt,
                  fontSize: V3Typography.badge,
                ),
              ),
            ),
          const SizedBox(height: V3Spacing.xs),
          for (final r in k.resources)
            _resourceRow(context, k, r, l10n),
        ],
      ),
    );
  }

  Widget _resourceRow(
      BuildContext context, QuotaKeyStatus k, QuotaResource r, AppLocalizations? l10n) {
    final selected = _selected[k.key]?.contains(r.id) ?? false;
    final limit = k.limit ?? 0;
    final canToggle =
        selected || (k.limit == null || (( _selected[k.key]?.length ?? 0) < limit));

    return Opacity(
      opacity: r.locked && !selected ? 0.55 : 1.0,
      child: InkWell(
        borderRadius: BorderRadius.circular(V3Radius.md),
        onTap: canToggle
            ? () => setState(() {
                  final set = _selected.putIfAbsent(k.key, () => <String>{});
                  if (selected) {
                    set.remove(r.id);
                  } else {
                    set.add(r.id);
                  }
                })
            : null,
        child: Padding(
          padding:
              const EdgeInsets.symmetric(vertical: 6, horizontal: V3Spacing.xs),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                color: selected ? V3Colors.primary : V3Colors.dim,
                size: 22,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  r.name.isEmpty ? r.id.substring(0, 8) : r.name,
                  style: TextStyle(
                    color: V3Colors.ink,
                    fontSize: V3Typography.body,
                  ),
                ),
              ),
              if (r.locked && !selected)
                _chip(
                  l10n?.quotaPausedBadge ?? 'paused',
                  V3Colors.errorAlt,
                )
              else if (r.locked && selected)
                _chip(
                  l10n?.quotaKeeperBadge ?? 'keeping',
                  V3Colors.successAlt,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _chip(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(V3Radius.full),
          border: Border.all(color: color.withValues(alpha: 0.4)),
        ),
        child: Text(
          text,
          style: TextStyle(
            color: color,
            fontSize: V3Typography.badge,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
}
