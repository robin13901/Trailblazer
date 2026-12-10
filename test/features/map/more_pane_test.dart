import 'package:auto_explore/features/map/presentation/widgets/more_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  Future<GoRouter> pumpWithMoreButton(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (_, _) => const Scaffold(
            body: Align(
              alignment: Alignment.bottomLeft,
              child: MoreButton(
                size: 64,
                paneBottomOffset: 90,
                paneLeftOffset: 12,
              ),
            ),
          ),
        ),
        for (final destination in kMorePaneDestinations)
          GoRoute(
            path: destination.route,
            builder: (_, _) => Text('screen ${destination.route}'),
          ),
      ],
    );
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    return router;
  }

  testWidgets('offers Fahrzeuge, Tanken and Kilometer', (tester) async {
    expect(kMorePaneDestinations.map((d) => d.label), [
      'Fahrzeuge',
      'Tanken',
      'Kilometer',
    ]);
    await pumpWithMoreButton(tester);

    await tester.tap(find.byKey(const Key('more-button')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('more-pane')), findsOneWidget);
    for (final destination in kMorePaneDestinations) {
      expect(find.text(destination.label), findsOneWidget);
    }
  });

  for (final destination in kMorePaneDestinations) {
    testWidgets('tapping ${destination.label} closes the pane and navigates', (
      tester,
    ) async {
      await pumpWithMoreButton(tester);
      await tester.tap(find.byKey(const Key('more-button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(Key('more-pane-${destination.route}')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('more-pane')), findsNothing);
      expect(find.text('screen ${destination.route}'), findsOneWidget);
    });
  }

  testWidgets('tapping outside closes the pane', (tester) async {
    await pumpWithMoreButton(tester);
    await tester.tap(find.byKey(const Key('more-button')));
    await tester.pumpAndSettle();

    await tester.tapAt(const Offset(400, 50));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('more-pane')), findsNothing);
  });
}
