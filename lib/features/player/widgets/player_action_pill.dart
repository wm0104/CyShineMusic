import 'package:flutter/material.dart';

import '../../../theme/app_motion.dart';
import 'player_palette.dart';

class PlayerActionPill extends StatelessWidget {
  const PlayerActionPill({
    super.key,
    required this.tooltip,
    required this.onTap,
    required this.child,
    this.highlighted = true,
  });

  final String tooltip;
  final VoidCallback onTap;
  final Widget child;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : AppMotion.medium;
    return Tooltip(
      message: tooltip,
      child: AnimatedContainer(
        duration: duration,
        curve: AppMotion.emphasized,
        decoration: BoxDecoration(
          color: playerInk(context).withValues(alpha: highlighted ? 0.11 : 0.06),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(999),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}
