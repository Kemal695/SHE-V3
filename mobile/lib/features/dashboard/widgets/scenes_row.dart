// =============================================================================
// SHE V3 — Dashboard scenes row
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart. The
// horizontal scenes row — compact [SceneTile]s plus a dashed [CreateSceneTile]
// affordance. Presentation only.
// =============================================================================

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/v3_design_tokens.dart';
import '../../../core/widgets/she_icon_or_image.dart';
import '../../scenes/scene_icons.dart';

// -----------------------------------------------------------------------------
// Scenes row — compact tiles + a dashed "create" affordance.
// -----------------------------------------------------------------------------
class ScenesRow extends StatelessWidget {
  const ScenesRow({
    super.key,
    required this.scenes,
    required this.onActivate,
    required this.onManage,
  });

  final List<Map<String, dynamic>> scenes;
  final ValueChanged<String> onActivate;
  final VoidCallback onManage;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: V3Spacing.md),
        children: [
          for (final s in scenes)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: SceneTile(
                name: s['name']?.toString() ?? 'Scene',
                icon: s['icon']?.toString() ?? 'scene',
                onTap: () => onActivate(s['id'].toString()),
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(right: 10),
            child: CreateSceneTile(onTap: onManage),
          ),
        ],
      ),
    );
  }
}

class SceneTile extends StatelessWidget {
  const SceneTile({
    super.key,
    required this.name,
    required this.icon,
    required this.onTap,
  });

  final String name;
  final String icon;
  final VoidCallback onTap;

  static IconData _iconFor(String key) => sceneIconFor(key);

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
      child: Container(
        width: 86,
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
        decoration: BoxDecoration(
          color: V3Colors.surface,
          borderRadius: BorderRadius.circular(V3Radius.lg),
          border: Border.all(color: V3Colors.border, width: 1),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: V3Colors.primary.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(V3Radius.md),
              ),
              child: Center(
                child: SheIconOrImage(
                  value: icon,
                  fallbackIcon: _iconFor(icon),
                  size: 18,
                  color: V3Colors.primary,
                ),
              ),
            ),
            const SizedBox(height: V3Spacing.sm),
            Text(
              name,
              maxLines: 2,
              textAlign: TextAlign.center,
              overflow: TextOverflow.ellipsis,
              style:  TextStyle(
                color: V3Colors.text2,
                fontSize: 10.5,
                fontWeight: FontWeight.w500,
                height: 1.15,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class CreateSceneTile extends StatelessWidget {
  const CreateSceneTile({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 72,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(V3Radius.lg),
          border: Border.all(
            color: V3Colors.borderStrong,
            width: 1,
            style: BorderStyle.solid,
          ),
        ),
        child:  Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.add, size: 20, color: V3Colors.dim),
            SizedBox(height: 6),
            Text(
              'Create',
              style: TextStyle(
                color: V3Colors.dim,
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
