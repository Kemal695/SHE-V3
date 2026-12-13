// =============================================================================
// SHE V3 — Energy Dashboard Screen
// =============================================================================
// V3-MOBILE-APP §9. V3-ENERGY-MONITORING §7.
// Real-time gauge + 7/14/30-day chart + cost in ETB.
// No overflow — uses CustomScrollView with slivers.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:go_router/go_router.dart';

import '../../core/entitlements/entitlement_service.dart';
import '../../core/theme/v3_design_tokens.dart';
import '../../core/utils/etb_formatter.dart';
import '../../core/widgets/she_kit.dart';
import '../device_detail/node_models.dart';
import '../device_detail/node_service.dart';
import '../../l10n/app_localizations.dart';

final energyProvider = FutureProvider.family<NodeEnergySummary, String>(
  (ref, nodeId) => ref.read(nodeServiceProvider).getEnergy(nodeId),
);

class EnergyScreen extends ConsumerStatefulWidget {
  final String nodeId;

  const EnergyScreen({super.key, required this.nodeId});

  @override
  ConsumerState<EnergyScreen> createState() => _EnergyScreenState();
}

class _EnergyScreenState extends ConsumerState<EnergyScreen> {
  int _selectedDays = 7; // 7, 14, or 30

  /// SEC-06 energy gate (energy.basic_monitoring) — same pattern as the Energy
  /// tab: while the advisory check is unresolved the spinner shows (no energy
  /// read goes out), and when the key is locked a placeholder with the upsell
  /// surface shows instead of a failed load. Advisory only — a failed
  /// entitlement load opens the gate and the backend decides.
  bool _gateChecked = false;
  bool _gateOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // See more_screen.dart: the shell can be torn down before this runs.
      if (!mounted) return;
      _checkEntitlement();
    });
  }

  Future<void> _checkEntitlement() async {
    final ents = await readEntitlementsOrNull(ref);
    if (!mounted) return;
    setState(() {
      _gateChecked = true;
      _gateOpen = ents == null || ents.allows('energy.basic_monitoring');
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_gateChecked) {
      return Scaffold(
        appBar: _appBar(context),
        body: SafeArea(
          child: Center(
            child: CircularProgressIndicator(
                color: V3Colors.primary, strokeWidth: 3),
          ),
        ),
      );
    }
    if (!_gateOpen) {
      return Scaffold(
        appBar: _appBar(context),
        body: SafeArea(
          child: ListView(
            children: [
              SHEEmptyState(
                icon: Icons.lock_outline,
                tone: V3Colors.warningAlt,
                title: AppLocalizations.of(context)?.energyLockedTitle ??
                    'Energy monitoring',
                body: AppLocalizations.of(context)?.energyLockedBody ??
                    "Your current plan doesn't include energy monitoring.",
                actionLabel:
                    AppLocalizations.of(context)?.viewPlans ?? 'View plans',
                onAction: () => context.push('/plans'),
              ),
            ],
          ),
        ),
      );
    }

    final energyAsync = ref.watch(energyProvider(widget.nodeId));

    return Scaffold(
      appBar: _appBar(context),
      body: SafeArea(
        child: energyAsync.when(
          loading: () => Center(
            child: CircularProgressIndicator(
                color: V3Colors.primary, strokeWidth: 3),
          ),
          error: (err, _) => Center(
            child: Padding(
              padding: const EdgeInsets.all(V3Spacing.xl),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.error_outline, size: 48, color: V3Colors.error),
                  const SizedBox(height: V3Spacing.md),
                  Text(
                      AppLocalizations.of(context)?.failedToLoadEnergy ??
                          'Failed to load energy data',
                      style: Theme.of(context).textTheme.headlineMedium),
                  const SizedBox(height: V3Spacing.sm),
                  Text(
                      AppLocalizations.of(context)?.pzemSensorHint ??
                          'Make sure your device has a PZEM-004T sensor (SHE-R8/R16).',
                      style: Theme.of(context).textTheme.bodyMedium,
                      textAlign: TextAlign.center),
                ],
              ),
            ),
          ),
          data: (data) => _buildContent(context, data),
        ),
      ),
    );
  }

  /// Shared by every branch of [build]: the plain Energy app bar, popping back
  /// to wherever this was opened from (dashboard long-press, or the Energy
  /// tab) and falling back to /devices when there is nothing to pop.
  PreferredSizeWidget _appBar(BuildContext context) {
    return AppBar(
      leading: IconButton(
        icon: Icon(Icons.arrow_back, color: V3Colors.textPrimary),
        onPressed: () {
          final nav = Navigator.of(context);
          if (nav.canPop()) {
            nav.pop();
          } else {
            context.go('/devices');
          }
        },
      ),
      title: Text(AppLocalizations.of(context)?.energy ?? 'Energy'),
    );
  }

  Widget _buildContent(BuildContext context, NodeEnergySummary data) {
    final avgPower = data.avgPowerW ?? 0;
    final energyWh = data.energyWhConsumed ?? 0;
    final costEtb = data.totalCostEtb ?? 0;
    final energyKwh = energyWh / 1000;

    return ListView(
      padding: const EdgeInsets.all(V3Spacing.lg),
      children: [
        // ---- Real-time power gauge ----
        Card(
          child: Container(
            padding: const EdgeInsets.all(V3Spacing.lg),
            child: Column(
              children: [
                Text(
                    AppLocalizations.of(context)?.currentPower ??
                        'Current Power',
                    style: TextStyle(
                      color: V3Colors.textSecondary,
                      fontSize: V3Typography.labelSize,
                      fontWeight: FontWeight.w500,
                    )),
                const SizedBox(height: V3Spacing.sm),
                // Animated number
                TweenAnimationBuilder<double>(
                  tween: Tween(begin: 0, end: avgPower),
                  duration: V3Duration.medium,
                  curve: Curves.easeOut,
                  builder: (context, value, _) {
                    return Text(
                      '${value.toStringAsFixed(1)} W',
                      style: TextStyle(
                        color: V3Colors.primary,
                        fontSize: V3Typography.displaySize,
                        fontWeight: FontWeight.w700,
                        height: 1.2,
                      ),
                    );
                  },
                ),
                const SizedBox(height: V3Spacing.md),
                // Progress bar
                ClipRRect(
                  borderRadius: BorderRadius.circular(V3Radius.full),
                  child: LinearProgressIndicator(
                    value: (avgPower / 3000).clamp(0.0, 1.0),
                    minHeight: 8,
                    backgroundColor: V3Colors.surface,
                    color: V3Colors.warning,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: V3Spacing.md),

        // ---- Today's summary cards (side by side, no overflow) ----
        IntrinsicHeight(
          child: Row(
            children: [
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(V3Spacing.md),
                    child: Column(
                      children: [
                        Icon(Icons.bolt, color: V3Colors.warning, size: 24),
                        const SizedBox(height: V3Spacing.sm),
                        Text(AppLocalizations.of(context)?.energy ?? 'Energy',
                            style: TextStyle(
                              color: V3Colors.textSecondary,
                              fontSize: V3Typography.captionSize,
                            )),
                        Text('${energyKwh.toStringAsFixed(2)} kWh',
                            style: Theme.of(context).textTheme.titleLarge),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: V3Spacing.sm),
              Expanded(
                child: Card(
                  child: Padding(
                    padding: const EdgeInsets.all(V3Spacing.md),
                    child: Column(
                      children: [
                        Icon(Icons.payments_outlined,
                            color: V3Colors.success, size: 24),
                        const SizedBox(height: V3Spacing.sm),
                        Text(AppLocalizations.of(context)?.cost ?? 'Cost',
                            style: TextStyle(
                              color: V3Colors.textSecondary,
                              fontSize: V3Typography.captionSize,
                            )),
                        Text(EtbFormatter.format(costEtb, 'am'),
                            style: TextStyle(
                              color: V3Colors.success,
                              fontSize: V3Typography.titleSize,
                              fontWeight: FontWeight.w700,
                            )),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: V3Spacing.lg),

        // ---- Period selector ----
        Row(
          children: [7, 14, 30].map((days) {
            final isSelected = days == _selectedDays;
            return Expanded(
              child: Padding(
                padding: EdgeInsets.only(
                  right: days != 30 ? V3Spacing.sm : 0,
                ),
                child: GestureDetector(
                  onTap: () => setState(() => _selectedDays = days),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: V3Spacing.sm),
                    decoration: BoxDecoration(
                      color: isSelected ? V3Colors.primary : V3Colors.surface,
                      borderRadius: BorderRadius.circular(V3Radius.md),
                    ),
                    child: Text(
                      '$days days',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color:
                            isSelected ? Colors.white : V3Colors.textSecondary,
                        fontSize: V3Typography.labelSize,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ),
              ),
            );
          }).toList(),
        ),
        const SizedBox(height: V3Spacing.md),

        // ---- Historical chart ----
        Card(
          child: Padding(
            padding: const EdgeInsets.all(V3Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                    AppLocalizations.of(context)
                            ?.energyHistoryDays(_selectedDays) ??
                        'Energy History ($_selectedDays days)',
                    style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: V3Spacing.md),
                SizedBox(
                  height: 200,
                  child: _buildChart(),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: V3Spacing.md),

        // ---- Anomaly detection card ----
        Card(
          child: ListTile(
            contentPadding: const EdgeInsets.all(V3Spacing.md),
            leading:
                Icon(Icons.warning_amber, color: V3Colors.warning, size: 28),
            title: Text(
                AppLocalizations.of(context)?.anomalyDetection ??
                    'Anomaly Detection',
                style: Theme.of(context).textTheme.titleMedium),
            subtitle: Text(
                AppLocalizations.of(context)?.anomalySubtitle ??
                    'Alerts when consumption is 3x above 7-day baseline',
                style: Theme.of(context).textTheme.bodySmall),
          ),
        ),
        const SizedBox(height: V3Spacing.md),

        // ---- Monthly projection ----
        Card(
          child: Padding(
            padding: const EdgeInsets.all(V3Spacing.md),
            child: Row(
              children: [
                Icon(Icons.trending_up, color: V3Colors.primary, size: 28),
                const SizedBox(width: V3Spacing.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                          AppLocalizations.of(context)?.monthlyProjection ??
                              'Monthly Projection',
                          style: Theme.of(context).textTheme.titleMedium),
                      Text(
                        AppLocalizations.of(context)?.atCurrentRateKwh(
                                (energyKwh * 30).toStringAsFixed(1)) ??
                            'At current rate, ~${(energyKwh * 30).toStringAsFixed(1)} kWh this month',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Text(
                  EtbFormatter.format(costEtb * 30, 'am'),
                  style: TextStyle(
                    color: V3Colors.primary,
                    fontSize: V3Typography.bodySize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildChart() {
    // Generate placeholder data based on selected period
    final spots = List.generate(_selectedDays, (i) {
      // Simulated energy data with some variation
      return FlSpot(
          i.toDouble(), 1.2 + (i % 5) * 0.3 + (i / _selectedDays) * 0.8);
    });

    return LineChart(
      LineChartData(
        gridData: FlGridData(
          show: true,
          drawVerticalLine: false,
          horizontalInterval: 1,
          getDrawingHorizontalLine: (value) => FlLine(
            color: V3Colors.textSecondary.withValues(alpha: 0.1),
            strokeWidth: 1,
          ),
        ),
        titlesData: FlTitlesData(
          leftTitles: AxisTitles(
            axisNameWidget: Text('kWh',
                style: TextStyle(
                  color: V3Colors.textSecondary,
                  fontSize: V3Typography.captionSize,
                )),
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 30,
              getTitlesWidget: (value, meta) => Text(
                value.toStringAsFixed(0),
                style: TextStyle(
                  color: V3Colors.textSecondary,
                  fontSize: V3Typography.captionSize,
                ),
              ),
            ),
          ),
          bottomTitles: AxisTitles(
            sideTitles: SideTitles(
              showTitles: true,
              reservedSize: 24,
              interval: (_selectedDays / 4).ceil().toDouble(),
              getTitlesWidget: (value, meta) => Text(
                'Day ${value.toInt() + 1}',
                style: TextStyle(
                  color: V3Colors.textSecondary,
                  fontSize: V3Typography.captionSize,
                ),
              ),
            ),
          ),
          rightTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles:
              const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        borderData: FlBorderData(show: false),
        lineBarsData: [
          LineChartBarData(
            spots: spots,
            isCurved: true,
            color: V3Colors.primary,
            barWidth: 3,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(
              show: true,
              color: V3Colors.primary.withValues(alpha: 0.1),
            ),
          ),
        ],
        lineTouchData: LineTouchData(
          touchTooltipData: LineTouchTooltipData(
            getTooltipItems: (touchedSpots) {
              return touchedSpots.map((spot) {
                return LineTooltipItem(
                  '${spot.y.toStringAsFixed(2)} kWh',
                  TextStyle(
                    color: V3Colors.textPrimary,
                    fontSize: V3Typography.labelSize,
                    fontWeight: FontWeight.w600,
                  ),
                );
              }).toList();
            },
          ),
        ),
      ),
    );
  }
}
