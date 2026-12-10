import 'dart:ui' show ImageFilter;

import 'package:auto_explore/core/theme/liquid_glass_settings.dart';
import 'package:flutter/material.dart';

/// Frosted-glass fill for an [AppBar] whose body scrolls beneath it
/// (`Scaffold.extendBodyBehindAppBar: true`).
///
/// Use as `AppBar(backgroundColor: Colors.transparent, flexibleSpace:
/// const FrostedAppBarBackground())`: blurs the content behind the bar and
/// lays the frosted tint on top. The hairline bottom border comes from the
/// theme's `AppBarTheme.shape`.
class FrostedAppBarBackground extends StatelessWidget {
  const FrostedAppBarBackground({super.key});

  @override
  Widget build(BuildContext context) {
    const settings = LiquidGlassSettings.instance;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sigma = settings.frostedBlurSigma;
    return ClipRect(
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
        child: ColoredBox(
          color: isDark ? settings.darkFrostedTint : settings.lightFrostedTint,
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}
