import 'package:auto_explore/core/theme/liquid_glass_settings.dart';
import 'package:flutter/material.dart';

/// Flutter chrome themes. Colors mirror the map palettes so the
/// splash + onboarding + glass overlays feel consistent when the
/// system flips theme.
///
/// Light: warm off-white background — matches `assets/map_style_light.json`
/// background (`#F2F1EF`). Trailblazer accent blue as seed.
///
/// Dark: deep navy background — matches `assets/map_style_dark.json`
/// background (`#0A1728`). Same seed for consistent action-color hue.
class AppTheme {
  AppTheme._();

  // Light — warm off-white, matches assets/map_style_light.json bg.
  static ThemeData get light => ThemeData(
    brightness: Brightness.light,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B7DD8), // Trailblazer accent blue
        ).copyWith(
          surface: const Color(0xFFF2F1EF),
        ),
    scaffoldBackgroundColor: const Color(0xFFF2F1EF),
    appBarTheme: _tintedAppBarTheme(
      tint: LiquidGlassSettings.instance.lightFrostedTint,
      border: LiquidGlassSettings.instance.lightGlassBorder,
    ),
    useMaterial3: true,
  );

  // Dark — deep navy, matches assets/map_style_dark.json bg.
  static ThemeData get dark => ThemeData(
    brightness: Brightness.dark,
    colorScheme:
        ColorScheme.fromSeed(
          seedColor: const Color(0xFF3B7DD8),
          brightness: Brightness.dark,
        ).copyWith(
          surface: const Color(0xFF0A1728),
        ),
    scaffoldBackgroundColor: const Color(0xFF0A1728),
    appBarTheme: _tintedAppBarTheme(
      tint: LiquidGlassSettings.instance.darkFrostedTint,
      border: LiquidGlassSettings.instance.darkGlassBorder,
    ),
    useMaterial3: true,
  );

  /// App bars use the frosted tint (same as list-tab chrome) with a hairline
  /// bottom border. Screens whose body scrolls under the bar add the blur via
  /// `FrostedAppBarBackground`.
  ///
  /// `scrolledUnderElevation: 0` + transparent `surfaceTintColor` disable
  /// Material 3's scrolled-under recolouring (the bar used to turn grey as
  /// soon as list content scrolled beneath it).
  static AppBarTheme _tintedAppBarTheme({
    required Color tint,
    required Color border,
  }) => AppBarTheme(
    backgroundColor: tint,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    shape: Border(bottom: BorderSide(color: border, width: 0.5)),
  );
}
