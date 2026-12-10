import 'dart:ui' show ImageFilter;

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
///
/// Set [frosted] over scrolling Flutter content (Trips / Regions lists) for a
/// backdrop blur + stronger tint. Never set it over the map.
class GlassCircle extends StatelessWidget {
  const GlassCircle({
    required this.size,
    required this.child,
    this.frosted = false,
    super.key,
  });

  /// Diameter of the circle in logical pixels.
  final double size;
  final Widget child;

  /// Blur + stronger tint for chrome over scrolling lists.
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    const settings = LiquidGlassSettings.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final Color tint;
    if (frosted) {
      tint = isDark ? settings.darkFrostedTint : settings.lightFrostedTint;
    } else {
      tint = isDark ? settings.darkGlassTint : settings.lightGlassTint;
    }
    return GlassCircleFallback(
      size: size,
      blurSigma: frosted ? settings.frostedBlurSigma : null,
      tint: tint,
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
    this.blurSigma,
    super.key,
  });

  final double size;
  final Color tint;
  final Color borderColor;
  final Widget child;

  /// When non-null, the content behind the circle is blurred with this sigma
  /// (frosted variant). Must only be used over Flutter-rendered content.
  final double? blurSigma;

  static const _shadow = [
    BoxShadow(color: Color(0x25000000), blurRadius: 12, offset: Offset(0, 4)),
  ];

  @override
  Widget build(BuildContext context) {
    final sigma = blurSigma;
    if (sigma == null) return _buildCircle(withShadow: true);
    // Shadow outside the clip; blur + tint + border inside it.
    return DecoratedBox(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        boxShadow: _shadow,
      ),
      child: ClipOval(
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: _buildCircle(withShadow: false),
        ),
      ),
    );
  }

  Widget _buildCircle({required bool withShadow}) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: tint,
        border: Border.all(color: borderColor, width: 0.5),
        shape: BoxShape.circle,
        boxShadow: withShadow ? _shadow : null,
      ),
      child: Center(child: child),
    );
  }
}
