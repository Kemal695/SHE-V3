// =============================================================================
// SHE V3 — Dashboard header (avatar, greeting, home name, bell)
// =============================================================================
// MOB-15 (batch A): extracted verbatim from dashboard_screen.dart. The
// dashboard's greeting header — [ProfileOrb] (avatar), [DashboardHeader] and
// [BellButton]. Presentation only; providers, l10n fallbacks and gestures are
// unchanged.
// =============================================================================

import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/providers/profile_provider.dart';
import '../../../core/theme/v3_design_tokens.dart';
import '../../../core/widgets/she_kit.dart';

// -----------------------------------------------------------------------------
// Header — avatar, greeting, home name, bell.
// -----------------------------------------------------------------------------

/// Circular avatar that shows the uploaded profile picture when set, otherwise
/// falls back to the SHE monogram.
class ProfileOrb extends StatelessWidget {
  final Uint8List? image;
  final double size;
  final String fallbackName;

  const ProfileOrb({
    super.key,
    required this.image,
    required this.size,
    this.fallbackName = 'SHE',
  });

  @override
  Widget build(BuildContext context) {
    if (image != null) {
      return ClipOval(
        child: Image.memory(
          image!,
          width: size,
          height: size,
          fit: BoxFit.cover,
        ),
      );
    }
    return SHEAvatar(name: fallbackName, size: size);
  }
}

class DashboardHeader extends ConsumerWidget {
  const DashboardHeader({
    super.key,
    required this.online,
    required this.total,
    required this.onNotifications,
    required this.onProfile,
    this.hasUnread = false,
  });

  final int online;
  final int total;
  final VoidCallback onNotifications;
  final VoidCallback onProfile;

  /// Drives the bell's dot. Was hardcoded false before the Notifications screen
  /// existed; now fed by `unreadNotificationCountProvider`.
  final bool hasUnread;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hour = DateTime.now().hour;
    final greeting = hour < 12 ? 'Good morning' : 'Good evening';

    return Padding(
      padding: const EdgeInsets.fromLTRB(
          V3Spacing.md, V3Spacing.md, V3Spacing.md, 12),
      child: Row(
        children: [
          ProfileOrb(image: ref.watch(profileImageProvider), size: 42),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  greeting,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:  TextStyle(
                    color: V3Colors.ink,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 1),
                Row(
                  children: [
                     Icon(Icons.home_outlined,
                        size: 13, color: V3Colors.text2),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(
                        'My Home · Addis Ababa',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style:  TextStyle(
                          color: V3Colors.text2,
                          fontSize: V3Typography.meta,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          BellButton(onTap: onNotifications, hasUnread: hasUnread),
        ],
      ),
    );
  }
}

class BellButton extends StatelessWidget {
  const BellButton({super.key, required this.onTap, required this.hasUnread});

  final VoidCallback onTap;
  final bool hasUnread;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        SHEIconButton(
          icon: Icons.notifications_none,
          semanticLabel: 'Notifications',
          onPressed: onTap,
        ),
        if (hasUnread)
          Positioned(
            right: 8,
            top: 8,
            child: Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: V3Colors.errorAlt,
                shape: BoxShape.circle,
                border: Border.all(color: V3Colors.background, width: 2),
              ),
            ),
          ),
      ],
    );
  }
}
