// =============================================================================
// SHE V3 — Dashboard Bento device card
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart. The
// node-level Bento card (reads the node's first device for state, with its
// `_write` toggle), its per-node devices provider and kind mapper, plus the
// [QuickAction] tile used by the quick-actions bottom sheet.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/logging/app_logger.dart';
import '../../../core/theme/v3_design_tokens.dart';
import '../../../core/widgets/she_kit.dart';
import '../../../core/widgets/she_toggle.dart';
import '../dashboard_screen.dart' show homeNodesProvider;
import '../../device_detail/node_models.dart';
import '../../device_detail/node_service.dart';

// -----------------------------------------------------------------------------
// Bento device card — node-level. Reads the node's first device for state.
// -----------------------------------------------------------------------------
class BentoCard extends ConsumerWidget {
  const BentoCard({
    super.key,
    required this.node,
    required this.onOpen,
    required this.onLongPress,
  });

  final NodeSummary node;
  final VoidCallback onOpen;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final nodeId = node.id ?? '';
    final isOnline = node.isOnline;
    // V53 — the board's home is paused by quota conformance. The tile still
    // opens the board, but the switch must not look operable: the server
    // answers 403 RESOURCE_LOCKED to every command.
    final isLocked = node.isLocked;
    final canOperate = isOnline && !isLocked;
    final name = node.name ?? node.nodeId ?? 'Device';
    final sku = node.sku ?? '';

    // Pull the node's devices so the tile can show a real switch + kind icon.
    final devicesAsync = ref.watch(_nodeDevicesProvider(nodeId));
    final first = devicesAsync.valueOrNull?.firstOrNull;

    final deviceType = first?.deviceType ?? '';
    // The device NAME disambiguates relay channels, which all share one type.
    final deviceName = first?.displayName ?? first?.deviceName ?? '';
    final kind = _kindFromType(deviceType, name: deviceName);
    final power = first?.params.firstByName('Power');
    final isOn = power?.lastValue == true;
    final deviceId = first?.id;

    return GestureDetector(
      onLongPress: onLongPress,
      child: SHECard(
        onTap: onOpen,
        raised: isOn && canOperate,
        glow: isOn && canOperate,
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                DeviceIcon(
                  kind: kind,
                  on: isOn && canOperate,
                  size: 40,
                ),
                const Spacer(),
                if (deviceId != null)
                  SHEToggle(
                    value: isOn,
                    enabled: canOperate,
                    onChanged: (v) => _write(ref, nodeId, deviceId, v),
                  )
                else
                  Container(
                    width: 8,
                    height: 8,
                    margin: const EdgeInsets.only(top: 6, right: 4),
                    decoration: BoxDecoration(
                      color: isOnline
                          ? V3Colors.successAlt
                          : V3Colors.errorAlt,
                      shape: BoxShape.circle,
                    ),
                  ),
              ],
            ),
            const Spacer(),
            Text(
              name,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style:  TextStyle(
                color: V3Colors.ink,
                fontSize: V3Typography.cardTitle,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
            ),
            const SizedBox(height: 3),
            Row(
              children: [
                Expanded(
                  child: Text(
                    isLocked
                        ? 'Paused — plan limit'
                        : (sku.isNotEmpty ? sku : (isOnline ? 'Online' : 'Offline')),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isLocked
                          ? V3Colors.warningAlt
                          : (!isOnline
                              ? V3Colors.warningAlt
                              : (isOn ? V3Colors.primary : V3Colors.dim)),
                      fontSize: V3Typography.meta,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _write(
      WidgetRef ref, String nodeId, String deviceId, bool value) async {
    try {
      await ref
          .read(nodeServiceProvider)
          .writeParams(nodeId, deviceId, {'Power': value});
      // Invalidate the SHARED provider so the Devices tab and this grid agree.
      ref.invalidate(homeNodesProvider);
      ref.invalidate(_nodeDevicesProvider(nodeId));
    } catch (e) {
      // The toggle simply reverts on the next refetch; no silent state change.
      appLogger.w('dashboard card: toggle write failed: $e');
    }
  }
}

/// Devices of a single node, cached per node id.
final _nodeDevicesProvider =
    FutureProvider.family<List<NodeDevice>, String>((ref, nodeId) {
  if (nodeId.isEmpty) return Future.value(const []);
  return ref.read(nodeServiceProvider).listDevices(nodeId);
});

/// Firmware `esp.device.*` → prototype kind vocabulary.
///
/// Every relay channel reports `esp.device.switch` regardless of whether it
/// drives a light or a socket, so [name] is consulted as a tie-breaker. Keep
/// this in step with `_kindFromDeviceType` in features/devices/devices_screen.dart
/// — the two screens must agree or the same device changes icon between them.
String _kindFromType(String type, {String name = ''}) {
  if (type.contains('lightbulb')) return 'light';
  if (type.contains('fan')) return 'appliance';
  if (type.contains('temp_sensor')) return 'climate';
  if (type.contains('energy_meter')) return 'meter';

  final n = name.toLowerCase();
  if (n.contains('socket') || n.contains('outlet') || n.contains('plug')) {
    return 'outlet';
  }
  if (n.contains('light') || n.contains('lamp')) return 'light';
  if (n.contains('fan')) return 'appliance';
  if (n.contains('gate') || n.contains('door')) return 'gate';
  if (n.contains('pump') || n.contains('irrigation') || n.contains('water')) {
    return 'irrigation';
  }
  if (n.contains('camera')) return 'camera';
  if (n.contains('tv')) return 'tv';
  if (n.contains('meter')) return 'meter';

  if (type.contains('switch') || type.contains('relay')) return 'outlet';
  if (type.contains('sensor')) return 'sensor';
  return 'generic';
}

class QuickAction extends StatelessWidget {
  const QuickAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        behavior: HitTestBehavior.opaque,
        child: Column(
          children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: V3Colors.fill,
                borderRadius: BorderRadius.circular(V3Radius.lg),
              ),
              child: Icon(icon, size: 22, color: V3Colors.text2),
            ),
            const SizedBox(height: V3Spacing.sm),
            Text(
              label,
              style:  TextStyle(
                color: V3Colors.text2,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
