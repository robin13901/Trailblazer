import 'package:auto_explore/core/theme/liquid_glass_settings.dart';
import 'package:flutter/material.dart';

/// Circular tinted "glass" container: a semi-transparent tint with a hairline
/// border and soft shadow ([GlassCircleFallback]).
///
/// 2026-12-09: the shader-based `liquid_glass_renderer` look was removed app-
/// wide — every chrome element now uses this tinted style on all platforms so
/// the Map / Trips / Regions tabs look identical.
///
/// Used for the `TripFab`, stats FABs and the map's circular buttons.
class GlassCircle extends StatelessWidget {
  const GlassCircle({
    required this.size,
    required this.child,
    super.key,
  });

  /// Diameter of the circle in logical pixels.
  final double size;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    const settings = LiquidGlassSettings.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GlassCircleFallback(
      size: size,
      tint: isDark ? settings.darkGlassTint : settings.lightGlassTint,
      borderColor: isDark
          ? settings.darkGlassBorder
          : settings.lightGlassBorder,
      child: child,
    );
  }
}

/// The tinted circular container rendered by [GlassCircle].
///
/// Exposed as a public class so widget tests can locate it without relying on
/// private implementation types.
class GlassCircleFallback extends StatelessWidget {
  const GlassCircleFallback({
    required this.size,
    required this.tint,
    required this.borderColor,
    required this.child,
    super.key,
  });

  final double size;
  final Color tint;
  final Color borderColor;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint,
        border: Border.all(color: borderColor, width: 0.5),
        shape: BoxShape.circle,
        boxShadow: const [
          BoxShadow(
            color: Color(0x25000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: Center(child: child),
    );
  }
}
