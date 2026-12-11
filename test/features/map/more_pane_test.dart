import 'package:auto_explore/features/map/presentation/providers/more_pane_open_provider.dart';
import 'package:auto_explore/features/map/presentation/widgets/more_pane.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

/// Minimal stand-in for MapScreen's More wiring: the button bottom-left, and
/// the [MorePaneLayer] on top while [morePaneOpenProvider] is true.
class _MoreHost extends ConsumerWidget {
  const _MoreHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final morePaneOpen = ref.watch(morePaneOpenProvider);
    return Scaffold(
      body: Stack(
        children: [
          const Positioned(
            left: 12,
            bottom: 20,
            width: 64,
            height: 64,
            child: MoreButton(size: 64),
          ),
          if (morePaneOpen)
            const Positioned.fill(
              child: MorePaneLayer(bottomOffset: 20, leftOffset: 12),
            ),
        ],
      ),
    );
  }
}

void main() {
  late ProviderContainer container;
  late GoRouter router;

  Future<void> pumpHost(WidgetTester tester) async {
    container = ProviderContainer();
    addTearDown(container.dispose);
    router = GoRouter(
      routes: [
        GoRoute(path: '/', builder: (_, _) => const _MoreHost()),
        for (final destination in kMorePaneDestinations)
          GoRoute(
            path: destination.route,
            builder: (_, _) =>
                Scaffold(body: Text('screen ${destination.route}')),
          ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(routerConfig: router),
      ),
    );
  }

  Future<void> openPane(WidgetTester tester) async {
    await tester.tap(find.byKey(const Key('more-button')));
    await tester.pumpAndSettle();
  }

  testWidgets('offers Fahrzeuge, Tanken and Kilometer', (tester) async {
    expect(kMorePaneDestinations.map((destination) => destination.label), [
      'Fahrzeuge',
      'Tanken',
      'Kilometer',
    ]);
    await pumpHost(tester);
    await openPane(tester);

    expect(container.read(morePaneOpenProvider), isTrue);
    expect(find.byKey(const Key('more-pane')), findsOneWidget);
    for (final destination in kMorePaneDestinations) {
      expect(find.text(destination.label), findsOneWidget);
    }
  });

  testWidgets('pane opens flush in the More button slot', (tester) async {
    await pumpHost(tester);
    final buttonBottomLeft = tester.getBottomLeft(
      find.byKey(const Key('more-button')),
    );
    await openPane(tester);

    final paneBottomLeft = tester.getBottomLeft(
      find.byKey(const Key('more-pane')),
    );
    expect(paneBottomLeft.dx, moreOrLessEquals(buttonBottomLeft.dx));
    expect(paneBottomLeft.dy, moreOrLessEquals(buttonBottomLeft.dy));
  });

  testWidgets('tapping outside closes the pane', (tester) async {
    await pumpHost(tester);
    await openPane(tester);

    await tester.tapAt(const Offset(400, 50));
    await tester.pumpAndSettle();

    expect(container.read(morePaneOpenProvider), isFalse);
    expect(find.byKey(const Key('more-pane')), findsNothing);
  });

  testWidgets('tapping the pane background does not close it', (
    tester,
  ) async {
    await pumpHost(tester);
    await openPane(tester);

    // Bottom padding strip of the pane, outside every destination tile.
    final paneBottomCenter =
        tester.getBottomLeft(
          find.byKey(const Key('more-pane')),
        ) +
        const Offset(40, -3);
    await tester.tapAt(paneBottomCenter);
    await tester.pumpAndSettle();

    expect(container.read(morePaneOpenProvider), isTrue);
  });

  for (final destination in kMorePaneDestinations) {
    testWidgets(
      'tapping ${destination.label} navigates and keeps the pane open for '
      'the way back',
      (tester) async {
        await pumpHost(tester);
        await openPane(tester);

        await tester.tap(find.byKey(Key('more-pane-${destination.route}')));
        await tester.pumpAndSettle();

        expect(find.text('screen ${destination.route}'), findsOneWidget);
        expect(container.read(morePaneOpenProvider), isTrue);

        router.pop();
        await tester.pumpAndSettle();

        expect(find.text('screen ${destination.route}'), findsNothing);
        expect(find.byKey(const Key('more-pane')), findsOneWidget);
      },
    );
  }
}
