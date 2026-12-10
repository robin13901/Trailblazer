import 'package:auto_explore/core/theme/liquid_glass_settings.dart';
import 'package:auto_explore/features/map/presentation/widgets/glass_circle.dart';
import 'package:auto_explore/features/map/presentation/widgets/glass_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// Pumps [widget] inside a [MaterialApp] with the given [brightness].
Future<void> pumpGlass(
  WidgetTester tester,
  Widget widget, {
  Brightness brightness = Brightness.light,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      home: Scaffold(body: Center(child: widget)),
    ),
  );
}

void main() {
  group('GlassPill — always tinted', () {
    testWidgets('renders GlassPillFallback', (tester) async {
      await pumpGlass(tester, const GlassPill(child: Text('X')));

      expect(find.byType(GlassPillFallback), findsOneWidget);
    });

    testWidgets('does not use BackdropFilter', (tester) async {
      await pumpGlass(tester, const GlassPill(child: Text('X')));

      expect(find.byType(BackdropFilter), findsNothing);
    });

    testWidgets('uses lightGlassTint in light theme', (tester) async {
      await pumpGlass(tester, const GlassPill(child: Text('X')));

      final fallback = tester.widget<GlassPillFallback>(
        find.byType(GlassPillFallback),
      );
      expect(fallback.tint, LiquidGlassSettings.instance.lightGlassTint);
    });

    testWidgets('uses darkGlassTint in dark theme', (tester) async {
      await pumpGlass(
        tester,
        const GlassPill(child: Text('X')),
        brightness: Brightness.dark,
      );

      final fallback = tester.widget<GlassPillFallback>(
        find.byType(GlassPillFallback),
      );
      expect(fallback.tint, LiquidGlassSettings.instance.darkGlassTint);
    });

    testWidgets('honours a custom borderRadius', (tester) async {
      await pumpGlass(
        tester,
        const GlassPill(borderRadius: 999, child: Text('X')),
      );

      final fallback = tester.widget<GlassPillFallback>(
        find.byType(GlassPillFallback),
      );
      expect(fallback.borderRadius, 999);
    });
  });

  group('GlassPill — frosted variant (over scrolling lists)', () {
    testWidgets('blurs the backdrop and uses the frosted tint', (
      tester,
    ) async {
      await pumpGlass(
        tester,
        const GlassPill(frosted: true, child: Text('X')),
        brightness: Brightness.dark,
      );

      expect(find.byType(BackdropFilter), findsOneWidget);
      final fallback = tester.widget<GlassPillFallback>(
        find.byType(GlassPillFallback),
      );
      expect(fallback.tint, LiquidGlassSettings.instance.darkFrostedTint);
      expect(
        fallback.blurSigma,
        LiquidGlassSettings.instance.frostedBlurSigma,
      );
    });
  });

  group('GlassCircle — always tinted', () {
    testWidgets('renders GlassCircleFallback', (tester) async {
      await pumpGlass(
        tester,
        const GlassCircle(size: 44, child: Icon(Icons.settings_outlined)),
      );

      expect(find.byType(GlassCircleFallback), findsOneWidget);
    });

    testWidgets('does not use BackdropFilter', (tester) async {
      await pumpGlass(
        tester,
        const GlassCircle(size: 44, child: Icon(Icons.settings_outlined)),
      );

      expect(find.byType(BackdropFilter), findsNothing);
    });
  });

  group('GlassCircle — frosted variant', () {
    testWidgets('blurs the backdrop and uses the frosted tint', (
      tester,
    ) async {
      await pumpGlass(
        tester,
        const GlassCircle(
          size: 64,
          frosted: true,
          child: Icon(Icons.bar_chart),
        ),
      );

      expect(find.byType(BackdropFilter), findsOneWidget);
      final fallback = tester.widget<GlassCircleFallback>(
        find.byType(GlassCircleFallback),
      );
      expect(fallback.tint, LiquidGlassSettings.instance.lightFrostedTint);
    });
  });
}
