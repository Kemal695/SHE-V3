// =============================================================================
// SHE V3 — Dashboard energy mini card & weather card
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart. The energy
// mini card (links to the home energy tab, reuses EnergySummaryCard's provider)
// and the Addis Ababa weather card with its keyless Open-Meteo provider.
// Endpoints, placeholders and fallbacks unchanged.
// =============================================================================

import 'package:dio/dio.dart' show Dio, BaseOptions;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/theme/v3_design_tokens.dart';
import '../../../core/widgets/she_kit.dart';
import '../../../l10n/app_localizations.dart';
import 'energy_summary_card.dart' show homeEnergySummaryProvider;

// -----------------------------------------------------------------------------
// Weather — current conditions for the home's city, for the dashboard's weather
// block. Sourced from Open-Meteo (keyless) via a DEDICATED Dio with no
// interceptors, so the app's JWT is never sent to a third party. Returns null
// (and the card shows a neutral placeholder) whenever it is unreachable.
// -----------------------------------------------------------------------------
typedef _WeatherNow = ({double? tempC, double? humidity, int code});

/// Addis Ababa — the app is Ethiopia-only (ADR-010).
const double _weatherLat = 9.03;
const double _weatherLon = 38.74;

final _weatherProvider = FutureProvider<_WeatherNow?>((ref) async {
  try {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 6),
      receiveTimeout: const Duration(seconds: 6),
    ));
    final r = await dio.get(
      'https://api.open-meteo.com/v1/forecast',
      queryParameters: {
        'latitude': _weatherLat,
        'longitude': _weatherLon,
        'current': 'temperature_2m,relative_humidity_2m,weather_code',
        'timezone': 'Africa/Addis_Ababa',
      },
    );
    final data = r.data;
    if (data is! Map) return null;
    final cur = data['current'];
    if (cur is! Map) return null;
    return (
      tempC: (cur['temperature_2m'] as num?)?.toDouble(),
      humidity: (cur['relative_humidity_2m'] as num?)?.toDouble(),
      code: (cur['weather_code'] as num?)?.toInt() ?? 0,
    );
  } catch (e) {
    // Expected offline — the card shows a neutral placeholder.
    appLogger.d('weather provider: open-meteo fetch failed: $e');
    return null;
  }
});

/// WMO weather code → (icon, short label). https://open-meteo.com/en/docs
(IconData, String) _weatherVisual(int code) {
  if (code == 0) return (Icons.wb_sunny_outlined, 'Clear');
  if (code <= 3) return (Icons.wb_cloudy_outlined, 'Partly cloudy');
  if (code == 45 || code == 48) return (Icons.foggy, 'Fog');
  if (code >= 51 && code <= 57) return (Icons.grain, 'Drizzle');
  if (code >= 61 && code <= 67) return (Icons.water_drop_outlined, 'Rain');
  if (code >= 71 && code <= 77) return (Icons.ac_unit, 'Snow');
  if (code >= 80 && code <= 82) return (Icons.water_drop, 'Showers');
  if (code >= 95) return (Icons.thunderstorm_outlined, 'Thunderstorm');
  return (Icons.wb_cloudy_outlined, 'Cloudy');
}

// -----------------------------------------------------------------------------
// Energy mini card — links to the home energy tab. Reuses the existing
// EnergySummaryCard's provider so the Phase 4 note stays honest.
// -----------------------------------------------------------------------------
class EnergyMiniCard extends ConsumerWidget {
  const EnergyMiniCard({super.key, required this.homeId});

  final String homeId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(homeEnergySummaryProvider(homeId));

    return SHECard(
      onTap: () => context.push('/energy?homeId=$homeId'),
      padding: const EdgeInsets.all(V3Spacing.md),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                const SHEOverline('Energy'),
                const SizedBox(height: 5),
                async.when(
                  loading: () => const SizedBox(
                    height: 20,
                    child: SHESkeleton(width: 90, height: 18),
                  ),
                  error: (_, __) =>  Text(
                    'Unavailable',
                    style: TextStyle(
                      color: V3Colors.dim,
                      fontSize: V3Typography.body,
                    ),
                  ),
                  data: (s) => Text(
                    s.isReal ? 'Live metrics' : 'Phase 4',
                    style:  TextStyle(
                      color: V3Colors.ink,
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                 Text(
                  'Consumption & cost',
                  style: TextStyle(
                    color: V3Colors.dim,
                    fontSize: V3Typography.meta,
                  ),
                ),
              ],
            ),
          ),
           Icon(Icons.chevron_right, size: 20, color: V3Colors.dim),
        ],
      ),
    );
  }
}

// -----------------------------------------------------------------------------
// Weather card — current conditions for Addis Ababa. Placeholder-safe: shows
// "—" while loading and when the source is unreachable.
// -----------------------------------------------------------------------------
class WeatherCard extends ConsumerWidget {
  const WeatherCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(_weatherProvider);
    final w = async.valueOrNull;
    final (icon, label) = _weatherVisual(w?.code ?? 3);

    final temp = w?.tempC;
    final headline = temp == null ? '—' : '${temp.toStringAsFixed(0)}°C · $label';
    final humidity = w?.humidity;

    return Container(
      padding: const EdgeInsets.all(V3Spacing.md),
      decoration: BoxDecoration(
        color: V3Colors.surface,
        borderRadius: BorderRadius.circular(V3Radius.xl),
        border: Border.all(color: V3Colors.border),
      ),
      child: Row(
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: V3Colors.primary.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(V3Radius.md),
            ),
            child: Icon(icon, size: 22, color: V3Colors.primary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children:  [
                    Icon(Icons.location_on_outlined,
                        size: 12, color: V3Colors.text2),
                    const SizedBox(width: 3),
                    Text(AppLocalizations.of(context)?.addisAbaba ??
                        'Addis Ababa',
                        style: TextStyle(
                            color: V3Colors.text2, fontSize: V3Typography.meta)),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  headline,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(
                    color: V3Colors.ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
          ),
          if (humidity != null)
            Row(
              children: [
                 Icon(Icons.water_drop_outlined,
                    size: 14, color: V3Colors.text2),
                const SizedBox(width: 4),
                Text(
                  '${humidity.toStringAsFixed(0)}%',
                  style:  TextStyle(
                      color: V3Colors.text2, fontSize: V3Typography.meta),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
