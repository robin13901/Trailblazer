import 'dart:async';

import 'package:auto_explore/core/routing/app_router.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  Future<GoRouter> pumpRouter(WidgetTester tester) async {
    final router = GoRouter(
      routes: [
        GoRoute(
          path: '/',
          builder: (context, state) => const Scaffold(body: Text('origin')),
        ),
        GoRoute(
          path: '/detail',
          pageBuilder: (context, state) => swipeBackPage(
            state,
            const Scaffold(body: Center(child: Text('detail'))),
          ),
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    return router;
  }

  Page<Object?> pageOf(WidgetTester tester, String text) =>
      ModalRoute.of(tester.element(find.text(text)))!.settings as Page<Object?>;

  testWidgets('iOS: CupertinoPage and the edge swipe pops back', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      final router = await pumpRouter(tester);
      unawaited(router.push('/detail'));
      await tester.pumpAndSettle();

      expect(pageOf(tester, 'detail'), isA<CupertinoPage<void>>());

      // Interactive swipe from the left screen edge.
      await tester.dragFrom(const Offset(4, 300), const Offset(500, 0));
      await tester.pumpAndSettle();

      expect(find.text('detail'), findsNothing);
      expect(find.text('origin'), findsOneWidget);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  testWidgets('Android: instant NoTransitionPage', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    try {
      final router = await pumpRouter(tester);
      unawaited(router.push('/detail'));
      await tester.pump();

      expect(pageOf(tester, 'detail'), isA<NoTransitionPage<void>>());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
