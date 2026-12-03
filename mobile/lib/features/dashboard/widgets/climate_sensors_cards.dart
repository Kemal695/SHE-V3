// =============================================================================
// SHE V3 — Dashboard climate & sensors cards
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart. The indoor
// climate card (HVAC gauges), the full environmental sensors readout, their
// tiles/gauges, and the `homeClimateProvider` that feeds them (scans the
// home's devices for DHT22 / soil / MQ-135 readings). Presentation + provider
// only; endpoints and placeholders unchanged.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/theme/v3_design_tokens.dart';
import '../../../l10n/app_localizations.dart';
import '../dashboard_screen.dart' show homeNodesProvider;
import '../../device_detail/node_models.dart';
import '../../device_detail/node_service.dart';

/// Best-effort home sensor reading for the status card's HVAC gauges AND the
/// "Sensors" panel.
///
/// Scans the home's devices for the environmental params the firmware publishes
/// (Temperature / Humidity from the DHT22, Soil_Moisture from the soil probe,
/// and CO / Alcohol / CO2 from the MQ-135) and returns the first of each found.
/// Nulls when a sensor is absent — the widgets then render "—" placeholders,
/// which is the honest state until that sensor is connected.
final homeClimateProvider = FutureProvider.family<
    ({
      double? temp,
      double? humidity,
      double? soil,
      double? co,
      double? alcohol,
      double? co2,
    }), String>(
  (ref, homeId) async {
    final nodes = await ref.watch(homeNodesProvider(homeId).future);
    final service = ref.read(nodeServiceProvider);
    double? temp;
    double? humidity;
    double? soil;
    double? co;
    double? alcohol;
    double? co2;
    for (final node in nodes) {
      final nodeId = node.id;
      if (nodeId == null) continue;
      List<NodeDevice> devices;
      try {
        devices = await service.listDevices(nodeId);
      } catch (e) {
        // Expected when one board is down — it must not blank the gauges.
        appLogger.d('climate scan: device list for node $nodeId failed: $e');
        continue;
      }

      // All environmental readings live on ONE device — the firmware's
      // "Sensors" device (device_type `esp.device.sensor`) — and its params are
      // reported via the board's `params/local` publish into `node_params`.
      //
      // The device LIST (DeviceResponse) carries NO params field, so reading
      // the device's params here would always be empty and the Climate /
      // Sensors cards would render "—" forever. We must fetch the params for
      // that device explicitly through the params endpoint.
      String? sensorDeviceId;
      for (final d in devices) {
        final type = d.deviceType ?? '';
        final name = d.deviceName ?? '';
        if (type == 'esp.device.sensor' || name == 'Sensors') {
          sensorDeviceId = d.id;
          break;
        }
      }
      if (sensorDeviceId == null) continue;

      List<NodeDeviceParam> params;
      try {
        params = await service.listParams(nodeId, sensorDeviceId);
      } catch (e) {
        // Expected when the board is down — skip to the next node.
        appLogger.d('climate scan: params read for node $nodeId failed: $e');
        continue;
      }

      for (final p in params) {
        final name = p.paramName;
        final v = p.lastValue;
        if (v is! num) continue;
        if (name == 'Temperature') {
          temp ??= v.toDouble();
        } else if (name == 'Humidity') {
          humidity ??= v.toDouble();
        } else if (name == 'Soil_Moisture') {
          soil ??= v.toDouble();
        } else if (name == 'CO') {
          co ??= v.toDouble();
        } else if (name == 'Alcohol') {
          alcohol ??= v.toDouble();
        } else if (name == 'CO2') {
          co2 ??= v.toDouble();
        }
      }

      // Everything this node can report is on that single Sensors device, so
      // once we have the primary climate pair we are done with this node.
      if (temp != null && humidity != null) break;
    }
    return (
      temp: temp,
      humidity: humidity,
      soil: soil,
      co: co,
      alcohol: alcohol,
      co2: co2,
    );
  },
);

/// Dashboard card: the home's temperature + humidity (HVAC). This replaces the
/// old per-board tile. Shows "—" placeholders until a climate sensor reports.
class ClimateCard extends ConsumerWidget {
  const ClimateCard({super.key, required this.homeId});

  final String homeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final climate = ref.watch(homeClimateProvider(homeId)).valueOrNull;
    final temp = climate?.temp;
    final humidity = climate?.humidity;
    return Container(
      padding: const EdgeInsets.all(V3Spacing.md),
      decoration: BoxDecoration(
        color: V3Colors.surface,
        borderRadius: BorderRadius.circular(V3Radius.xl),
        border: Border.all(color: V3Colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
               Icon(Icons.thermostat, size: 18, color: V3Colors.primary),
              const SizedBox(width: 8),
               Text(AppLocalizations.of(context)?.climate ?? 'Climate',
                  style: TextStyle(
                      color: V3Colors.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: V3Spacing.md),
          Row(
            children: [
              ClimateGauge(
                icon: Icons.thermostat,
                label: 'Temperature',
                value: temp == null ? '—' : '${temp.toStringAsFixed(1)}°C',
                fraction: temp == null
                    ? null
                    : (temp / 40).clamp(0.0, 1.0).toDouble(),
                tint: V3Colors.warningAlt,
              ),
              const SizedBox(width: V3Spacing.sm),
              ClimateGauge(
                icon: Icons.water_drop_outlined,
                label: 'Humidity',
                value:
                    humidity == null ? '—' : '${humidity.toStringAsFixed(0)}%',
                fraction: humidity == null
                    ? null
                    : (humidity / 100).clamp(0.0, 1.0).toDouble(),
                tint: V3Colors.primary,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Environmental sensor readout — DHT22 (temperature/humidity), soil moisture
/// and the MQ-135 gases (CO / Alcohol / CO2). Every tile shows "—" until that
/// sensor reports, so they can be connected and tested one at a time.
class SensorsCard extends ConsumerWidget {
  const SensorsCard({super.key, required this.homeId});

  final String homeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(homeClimateProvider(homeId)).valueOrNull;
    if (s == null) return const SizedBox.shrink();
    final any = s.temp != null ||
        s.humidity != null ||
        s.soil != null ||
        s.co != null ||
        s.alcohol != null ||
        s.co2 != null;
    if (!any) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.all(V3Spacing.md),
      decoration: BoxDecoration(
        color: V3Colors.surface,
        borderRadius: BorderRadius.circular(V3Radius.xl),
        border: Border.all(color: V3Colors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.sensors, size: 18, color: V3Colors.primary),
              const SizedBox(width: 8),
              Text(AppLocalizations.of(context)?.sensors ?? 'Sensors',
                  style: TextStyle(
                      color: V3Colors.ink,
                      fontSize: 14,
                      fontWeight: FontWeight.w700)),
            ],
          ),
          const SizedBox(height: V3Spacing.md),
          Row(
            children: [
              SensorTile(
                icon: Icons.thermostat,
                label: 'Temperature',
                value:
                    s.temp == null ? '—' : '${s.temp!.toStringAsFixed(1)} °C',
                tint: V3Colors.warningAlt,
              ),
              const SizedBox(width: V3Spacing.sm),
              SensorTile(
                icon: Icons.water_drop_outlined,
                label: 'Humidity',
                value: s.humidity == null
                    ? '—'
                    : '${s.humidity!.toStringAsFixed(0)} %',
                tint: V3Colors.primary,
              ),
            ],
          ),
          const SizedBox(height: V3Spacing.sm),
          Row(
            children: [
              SensorTile(
                icon: Icons.grass,
                label: 'Soil moisture',
                value: s.soil == null ? '—' : '${s.soil!.toStringAsFixed(0)} %',
                tint: V3Colors.success,
              ),
              const SizedBox(width: V3Spacing.sm),
              SensorTile(
                icon: Icons.cloud_outlined,
                label: 'CO₂',
                value:
                    s.co2 == null ? '—' : '${s.co2!.toStringAsFixed(0)} ppm',
                tint: V3Colors.textSecondary,
              ),
            ],
          ),
          const SizedBox(height: V3Spacing.sm),
          Row(
            children: [
              SensorTile(
                icon: Icons.local_fire_department_outlined,
                label: 'CO',
                value: s.co == null ? '—' : '${s.co!.toStringAsFixed(1)} ppm',
                tint: V3Colors.warning,
              ),
              const SizedBox(width: V3Spacing.sm),
              SensorTile(
                icon: Icons.science_outlined,
                label: 'Alcohol',
                value: s.alcohol == null
                    ? '—'
                    : '${s.alcohol!.toStringAsFixed(1)} ppm',
                tint: V3Colors.error,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// One read-only sensor reading: icon + label + value. Null-safe ("—").
class SensorTile extends StatelessWidget {
  const SensorTile({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.tint,
  });

  final IconData icon;
  final String label;
  final String value;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: V3Spacing.sm, vertical: V3Spacing.sm),
        decoration: BoxDecoration(
          color: V3Colors.surface.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(V3Radius.lg),
          border: Border.all(color: V3Colors.border),
        ),
        child: Row(
          children: [
            Icon(icon, size: 20, color: tint),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: V3Colors.textSecondary, fontSize: 11)),
                  Text(value,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: V3Colors.ink,
                          fontSize: 15,
                          fontWeight: FontWeight.w700)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A compact HVAC ring gauge: a value + label beside a ring that fills with the
/// reading. Placeholder-safe (null → empty ring).
class ClimateGauge extends StatelessWidget {
  const ClimateGauge({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.fraction,
    required this.tint,
  });

  final IconData icon;
  final String label;
  final String value;
  final double? fraction;
  final Color tint;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: V3Spacing.sm, vertical: V3Spacing.sm),
        decoration: BoxDecoration(
          color: V3Colors.surface.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(V3Radius.lg),
          border: Border.all(color: V3Colors.border),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 42,
              height: 42,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  SizedBox(
                    width: 42,
                    height: 42,
                    child: CircularProgressIndicator(
                      value: fraction ?? 0,
                      strokeWidth: 3.5,
                      backgroundColor: V3Colors.border,
                      valueColor: AlwaysStoppedAnimation<Color>(tint),
                    ),
                  ),
                  Icon(icon, size: 18, color: tint),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:  TextStyle(
                      color: V3Colors.ink,
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:  TextStyle(
                      color: V3Colors.text2,
                      fontSize: 11,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
