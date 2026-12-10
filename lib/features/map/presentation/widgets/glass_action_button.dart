import 'package:auto_explore/features/map/presentation/widgets/glass_circle.dart';
import 'package:flutter/material.dart';

/// Diameter of every round floating chrome button (trip FAB, stats, more, add).
const double kGlassActionButtonSize = 64;

/// Icon size inside a [GlassActionButton].
const double kGlassActionIconSize = 28;

/// Round tinted-glass action button used for ALL floating buttons at the
/// bottom of the screen — the stats buttons on the Trips / Regions tabs and
/// the add buttons on the vehicle screens — so they share one size, icon size
/// and icon colour (full `onSurface`, i.e. white in dark mode; user decision
/// 2026-12-10: no greyed-out floating icons).
class GlassActionButton extends StatelessWidget {
  const GlassActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.frosted = true,
    super.key,
  });

  final IconData icon;

  /// Accessibility label.
  final String label;
  final VoidCallback? onTap;

  /// Blur + stronger tint over scrolling lists (default); false over the map.
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: GestureDetector(
        onTap: onTap,
        child: GlassCircle(
          size: kGlassActionButtonSize,
          frosted: frosted,
          child: Icon(
            icon,
            size: kGlassActionIconSize,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}
