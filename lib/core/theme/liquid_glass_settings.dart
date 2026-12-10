import 'dart:ui';

/// Shared visual tokens for the tinted "glass" chrome (pills, circles).
///
/// 2026-12-09: the shader-based `liquid_glass_renderer` path (and its G1 gate
/// flag) was removed — all chrome renders the tinted look (semi-transparent
/// tint + hairline border + soft shadow) on every platform and every tab.
/// The class name is kept so existing imports stay stable.
class LiquidGlassSettings {
  const LiquidGlassSettings._();

  static const LiquidGlassSettings instance = LiquidGlassSettings._();

  double get pillBorderRadius => 28;

  Color get lightGlassTint => const Color(0x38FFFFFF);
  Color get darkGlassTint => const Color(0x2A0A1728);
  Color get lightGlassBorder => const Color(0x59FFFFFF);
  Color get darkGlassBorder => const Color(0x40FFFFFF);

  // ── Frosted variant (chrome over scrolling Flutter content) ──────────────
  //
  // Over the Trips/Regions lists and under the Settings app bar, text scrolls
  // beneath the chrome, so the light tint above is not legible enough. There
  // we add a BackdropFilter blur (works over Flutter surfaces on every
  // platform — only the MapLibre PlatformView can't be sampled) and a much
  // stronger tint in the app's background colour. The Map tab keeps the
  // plain tinted look.

  /// Gaussian blur sigma behind frosted chrome.
  double get frostedBlurSigma => 16;

  /// ~70 % of the light scaffold background (#F2F1EF).
  Color get lightFrostedTint => const Color(0xB3F2F1EF);

  /// ~70 % of the dark scaffold background (#0A1728).
  Color get darkFrostedTint => const Color(0xB30A1728);
}
