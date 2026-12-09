import 'package:auto_explore/core/theme/liquid_glass_settings.dart';
import 'package:flutter/material.dart';

/// Rounded tinted "glass" pill: a semi-transparent tint with a hairline border
/// and soft shadow ([GlassPillFallback]).
///
/// 2026-12-09: the shader-based `liquid_glass_renderer` look was removed app-
/// wide — every chrome element now uses this tinted style on all platforms so
/// the Map / Trips / Regions tabs look identical.
///
/// Shared primitive used by `BottomNavShell`, `FocusAreaPill`, the matching
/// queue pill, the sort menu and other chrome.
class GlassPill extends StatelessWidget {
  const GlassPill({
    required this.child,
    this.padding = const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
    this.borderRadius,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Override the pill corner radius. Defaults to
  /// [LiquidGlassSettings.pillBorderRadius].
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    const settings = LiquidGlassSettings.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return GlassPillFallback(
      padding: padding,
      borderRadius: borderRadius ?? settings.pillBorderRadius,
      tint: isDark ? settings.darkGlassTint : settings.lightGlassTint,
      borderColor: isDark
          ? settings.darkGlassBorder
          : settings.lightGlassBorder,
      child: child,
    );
  }
}

/// The tinted pill container rendered by [GlassPill].
///
/// Exposed as a public class so that widget tests can find it in the tree
/// without relying on private implementation types.
///
/// Deliberately does NOT use [BackdropFilter] — Flutter issue #185497 (OPEN)
/// means BackdropFilter produces no blur over MapLibre's PlatformView on
/// Android. Fallback uses a solid tint + border instead.
class GlassPillFallback extends StatelessWidget {
  const GlassPillFallback({
    required this.child,
    required this.padding,
    required this.borderRadius,
    required this.tint,
    required this.borderColor,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color tint;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: tint,
        border: Border.all(color: borderColor, width: 0.5),
        borderRadius: BorderRadius.circular(borderRadius),
        boxShadow: const [
          BoxShadow(
            color: Color(0x25000000),
            blurRadius: 12,
            offset: Offset(0, 4),
          ),
        ],
      ),
      child: child,
    );
  }
}
