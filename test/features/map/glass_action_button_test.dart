// The floating buttons at the bottom share one look (user request
// 2026-12-10): same glass button, same icon + icon size on the Trips and
// Regions stats buttons, and a full-onSurface (white in dark mode) icon.

import 'package:auto_explore/features/map/presentation/widgets/glass_action_button.dart';
import 'package:auto_explore/features/map/presentation/widgets/more_pane.dart';
import 'package:auto_explore/features/regions/presentation/widgets/region_stats_fab.dart';
import 'package:auto_explore/features/trips/presentation/widgets/trip_stats_fab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<Icon> pumpAndReadIcon(
    WidgetTester tester,
    Widget button, {
    Brightness brightness = Brightness.dark,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(body: Center(child: button)),
        ),
      ),
    );
    return tester.widget<Icon>(find.byType(Icon));
  }

  testWidgets('Trips and Regions stats buttons use the same icon and size', (
    tester,
  ) async {
    final tripIcon = await pumpAndReadIcon(tester, const TripStatsFab());
    final regionIcon = await pumpAndReadIcon(tester, const RegionStatsFab());

    expect(tripIcon.icon, regionIcon.icon);
    expect(tripIcon.size, regionIcon.size);
    expect(tripIcon.size, kGlassActionIconSize);
  });

  testWidgets('floating button icons are white in dark mode (not grey)', (
    tester,
  ) async {
    for (final button in const <Widget>[
      TripStatsFab(),
      RegionStatsFab(),
      MoreButton(size: 64, paneBottomOffset: 90, paneLeftOffset: 12),
    ]) {
      final icon = await pumpAndReadIcon(tester, button);
      final colorScheme = Theme.of(
        tester.element(find.byType(Icon)),
      ).colorScheme;
      expect(icon.color, colorScheme.onSurface, reason: '$button');
      expect(icon.color!.a, 1, reason: 'no alpha-dimmed grey');
    }
  });
}
