// =============================================================================
// SHE V3 — Plan picker
// =============================================================================
// The app used to have no such screen: one "Upgrade" button that always opened
// /payments/B2C_PREMIUM, on a screen that hardcoded "150 ETB" while checkout
// charged 900. There was no way to see, let alone choose, Free / Basic / Standard.
//
// Everything here comes from GET /api/v3/plans:
//   · the tier list, so a new plan appears without an app release
//   · the prices, monthly and annual (annual is 30% off = ten months)
//   · the highlights, DERIVED from each plan's entitlements — so a card cannot
//     claim "5 devices" for a tier that grants 100
//
// Business tiers come back with customPricing = true and no prices; they render
// as "Contact sales" rather than a buy button, because there is nothing to charge.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'payment_service.dart';

class PlanPickerScreen extends ConsumerStatefulWidget {
  const PlanPickerScreen({super.key});

  @override
  ConsumerState<PlanPickerScreen> createState() => _PlanPickerScreenState();
}

class _PlanPickerScreenState extends ConsumerState<PlanPickerScreen> {
  late Future<List<Map<String, dynamic>>> _future;
  String _cycle = 'MONTHLY';

  @override
  void initState() {
    super.initState();
    _future = ref.read(paymentServiceProvider).listPlans();
  }

  String _money(Object? raw) {
    if (raw == null) return 'Custom';
    final n = raw is num ? raw : num.tryParse(raw.toString());
    if (n == null) return 'Custom';
    return '${n.toStringAsFixed(0)} ETB';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final annual = _cycle == 'ANNUAL';

    return Scaffold(
      appBar: AppBar(
        title: const Text('Choose a plan'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: TextButton(
              onPressed: () => setState(() => _cycle = annual ? 'MONTHLY' : 'ANNUAL'),
              child: Text(annual ? 'Annual · 30% off' : 'Monthly'),
            ),
          ),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _future,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not load plans.\n${snap.error}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            );
          }

          final plans = snap.data ?? const <Map<String, dynamic>>[];
          if (plans.isEmpty) {
            return const Center(child: Text('No plans are available right now'));
          }

          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: plans.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              final p = plans[i];
              final code = (p['code'] ?? '') as String;
              final name = (p['name'] ?? code) as String;
              final custom = p['customPricing'] == true;
              // A zero-priced tier cannot be "bought" — checkout rejects it, so
              // the button must not offer it. Free is where you already are.
              final isFree = !custom && (p['monthly'] == null || p['monthly'] == 0);
              final price = annual ? p['annual'] : p['monthly'];
              final highlights = p['highlights'] is List
                  ? (p['highlights'] as List)
                  : const [];

              return Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(name, style: theme.textTheme.titleMedium),
                          ),
                          Text(
                            custom ? 'Custom' : _money(price),
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.primary,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                      if (!custom && annual)
                        Text(
                          'per year',
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      const SizedBox(height: 10),
                      ...highlights.take(5).map(
                            (h) => Padding(
                              padding: const EdgeInsets.only(bottom: 3),
                              child: Text('• $h', style: theme.textTheme.bodySmall),
                            ),
                          ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          onPressed: custom || isFree || code.isEmpty
                              ? null
                              : () => context.push('/payments/$code?cycle=$_cycle'),
                          child: Text(
                            custom
                                ? 'Contact sales'
                                : isFree
                                    ? 'Included'
                                    : 'Choose $name',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          );
        },
      ),
    );
  }
}
