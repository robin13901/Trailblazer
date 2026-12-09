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
}
