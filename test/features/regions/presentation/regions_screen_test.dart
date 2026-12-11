// Trailblazer Phase 8, Plan 08-05 (Wave 2):
// regions_screen_test.dart — widget smoke test for RegionsScreen.
//
// Validates:
//   - Region cards render (names + % labels visible).
//   - Search field exists.
//   - Typing in the search field filters the visible cards.
//   - Empty-state messages appear correctly.
//
// Modal sheet is NOT opened (sheet coverage is separate; keep smoke test minimal).
//
// ProviderScope overrides: regionBrowserProvider returns a fixed list.

import 'package:auto_explore/core/theme/frosted_app_bar_background.dart';
import 'package:auto_explore/features/regions/domain/region_coverage.dart';
import 'package:auto_explore/features/regions/presentation/providers/region_browser_provider.dart';
import 'package:auto_explore/features/regions/presentation/regions_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// ---------------------------------------------------------------------------
// Test data
// ---------------------------------------------------------------------------

const _kRegions = [
  RegionCoverage(
    osmId: 1001,
    adminLevel: 8,
    name: 'Kleinheubach',
    drivenLengthM: 600,
    totalLengthM: 1000,
    areaKm2: 0,
  ),
  RegionCoverage(
    osmId: 1002,
    adminLevel: 10,
    name: 'Ortsteil Süd',
    drivenLengthM: 200,
    totalLengthM: 1000,
    areaKm2: 0,
  ),
  RegionCoverage(
    osmId: 1003,
    adminLevel: 4,
    name: 'Bayern',
    drivenLengthM: 50,
    totalLengthM: 1000,
    areaKm2: 0,
  ),
];

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

Widget _buildApp({required List<RegionCoverage> regions}) {
  return ProviderScope(
    overrides: [
      regionBrowserProvider.overrideWith(
        (_) => Stream.value(List<RegionCoverage>.from(regions)),
      ),
    ],
    child: const MaterialApp(home: RegionsScreen()),
  );
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

void main() {
  testWidgets('renders region cards with name and percent label', (
    tester,
  ) async {
    await tester.pumpWidget(_buildApp(regions: _kRegions));
    await tester.pumpAndSettle();

    // All three region names visible.
    expect(find.text('Kleinheubach'), findsOneWidget);
    expect(find.text('Ortsteil Süd'), findsOneWidget);
    expect(find.text('Bayern'), findsOneWidget);

    // % labels visible (one decimal, with % suffix).
    expect(find.text('60,0 %'), findsOneWidget);
    expect(find.text('20,0 %'), findsOneWidget);
    expect(find.text('5,0 %'), findsOneWidget);

    // Search field present.
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets('typing in search field filters cards', (tester) async {
    await tester.pumpWidget(_buildApp(regions: _kRegions));
    await tester.pumpAndSettle();

    // All three visible before typing.
    expect(find.text('Kleinheubach'), findsOneWidget);
    expect(find.text('Bayern'), findsOneWidget);

    // 'klein' only matches 'Kleinheubach'.
    await tester.enterText(find.byType(TextField), 'klein');
    await tester.pumpAndSettle();

    expect(find.text('Kleinheubach'), findsOneWidget);
    expect(find.text('Bayern'), findsNothing);
    expect(find.text('Ortsteil Süd'), findsNothing);

    // Clear → all three visible again.
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();

    expect(find.text('Kleinheubach'), findsOneWidget);
    expect(find.text('Bayern'), findsOneWidget);
    expect(find.text('Ortsteil Süd'), findsOneWidget);
  });

  testWidgets('empty state shows message when no regions', (tester) async {
    await tester.pumpWidget(_buildApp(regions: const []));
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Noch keine befahrenen Regionen'),
      findsOneWidget,
    );
  });

  testWidgets('no-match empty state when query returns nothing', (
    tester,
  ) async {
    await tester.pumpWidget(_buildApp(regions: _kRegions));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'xyzxyz');
    await tester.pumpAndSettle();

    expect(find.textContaining('Keine Treffer'), findsOneWidget);
  });

  group('sort controls (user spec 2026-10-18)', () {
    testWidgets('sort icon + descending arrow render by default', (
      tester,
    ) async {
      await tester.pumpWidget(_buildApp(regions: _kRegions));
      await tester.pumpAndSettle();

      expect(find.byIcon(Icons.sort), findsOneWidget);
      // Default direction is descending (highest first).
      expect(find.byIcon(Icons.arrow_downward), findsOneWidget);
      expect(find.byIcon(Icons.arrow_upward), findsNothing);
    });

    testWidgets('tapping the direction button flips the arrow + reorders', (
      tester,
    ) async {
      await tester.pumpWidget(_buildApp(regions: _kRegions));
      await tester.pumpAndSettle();

      // Default % descending: Kleinheubach (60) above Bayern (5).
      expect(
        tester.getTopLeft(find.text('Kleinheubach')).dy,
        lessThan(tester.getTopLeft(find.text('Bayern')).dy),
      );

      await tester.tap(find.byIcon(Icons.arrow_downward));
      await tester.pumpAndSettle();

      // Now ascending: arrow flips and Bayern rises above Kleinheubach.
      expect(find.byIcon(Icons.arrow_upward), findsOneWidget);
      expect(
        tester.getTopLeft(find.text('Bayern')).dy,
        lessThan(tester.getTopLeft(find.text('Kleinheubach')).dy),
      );
    });

    testWidgets('sort menu lists all four German criteria', (tester) async {
      await tester.pumpWidget(_buildApp(regions: _kRegions));
      await tester.pumpAndSettle();

      await tester.tap(find.byIcon(Icons.sort));
      await tester.pumpAndSettle();

      expect(find.text('Abdeckung'), findsOneWidget);
      expect(find.text('Gesamtkilometer'), findsOneWidget);
      expect(find.text('Gefahrene Kilometer'), findsOneWidget);
      expect(find.text('Score'), findsOneWidget);
    });

    testWidgets('selecting Score shows the score value instead of percent', (
      tester,
    ) async {
      await tester.pumpWidget(_buildApp(regions: _kRegions));
      await tester.pumpAndSettle();

      // Percent is shown by default.
      expect(find.text('60,0 %'), findsOneWidget);

      // Open the menu and pick Score.
      await tester.tap(find.byIcon(Icons.sort));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Score'));
      await tester.pumpAndSettle();

      // Percent labels are gone; the score (one decimal) is shown instead.
      // Kleinheubach: 60 % of 0.6 km → 0.6 × 0.6 = 0.36 → "0,4".
      expect(find.text('60,0 %'), findsNothing);
      expect(find.text('0,4'), findsOneWidget);
    });
  });

  testWidgets('search header is frosted and the list scrolls beneath it', (
    tester,
  ) async {
    await tester.pumpWidget(_buildApp(regions: _kRegions));
    await tester.pumpAndSettle();

    final headerBackground = find.byType(FrostedAppBarBackground);
    expect(headerBackground, findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);

    // The search field sits inside the frosted header.
    final headerRect = tester.getRect(headerBackground);
    final fieldRect = tester.getRect(find.byType(TextField));
    expect(headerRect.contains(fieldRect.center), isTrue);

    // The list fills the screen (scrolls under the header) but its first card
    // starts below the header.
    final listRect = tester.getRect(find.byType(ListView));
    expect(listRect.top, 0);
    expect(
      tester.getTopLeft(find.text('Kleinheubach')).dy,
      greaterThan(headerRect.bottom),
    );
  });
}
