import 'dart:ui' show ImageFilter;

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
///
/// Set [frosted] for chrome layered over scrolling Flutter content (Trips /
/// Regions lists): adds a backdrop blur and a stronger tint so text beneath
/// doesn't compete with the pill's own text. Never set it over the map.
class GlassPill extends StatelessWidget {
  const GlassPill({
    required this.child,
    this.padding = const EdgeInsets.symmetric(vertical: 12, horizontal: 20),
    this.borderRadius,
    this.frosted = false,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Override the pill corner radius. Defaults to
  /// [LiquidGlassSettings.pillBorderRadius].
  final double? borderRadius;

  /// Blur + stronger tint for chrome over scrolling lists. See class docs.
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
    return GlassPillFallback(
      padding: padding,
      borderRadius: borderRadius ?? settings.pillBorderRadius,
      blurSigma: frosted ? settings.frostedBlurSigma : null,
      tint: tint,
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
    this.blurSigma,
    super.key,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final Color tint;
  final Color borderColor;

  static const _shadow = [
    BoxShadow(color: Color(0x25000000), blurRadius: 12, offset: Offset(0, 4)),
  ];

  /// When non-null, the content behind the pill is blurred with this sigma
  /// (frosted variant). Must only be used over Flutter-rendered content.
  final double? blurSigma;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    final sigma = blurSigma;
    if (sigma == null) return _buildPill(radius, withShadow: true);
    // Shadow outside the clip; blur + tint + border inside it.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: _shadow,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
          child: _buildPill(radius, withShadow: false),
        ),
      ),
    );
  }

  Widget _buildPill(BorderRadius radius, {required bool withShadow}) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: tint,
        border: Border.all(color: borderColor, width: 0.5),
        borderRadius: radius,
        boxShadow: withShadow ? _shadow : null,
      ),
      child: child,
    );
  }
}
