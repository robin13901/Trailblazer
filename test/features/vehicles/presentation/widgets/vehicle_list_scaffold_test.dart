import 'package:auto_explore/features/vehicles/presentation/widgets/vehicle_list_scaffold.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('title and subtitle are horizontally centred in the app bar', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: VehicleListScaffold(
          title: 'Kilometer',
          subtitle: 'Opel Astra',
          body: SizedBox.shrink(),
        ),
      ),
    );

    final screenCenterX = tester.getSize(find.byType(Scaffold)).width / 2;
    expect(
      tester.getCenter(find.text('Kilometer')).dx,
      moreOrLessEquals(screenCenterX, epsilon: 1),
    );
    expect(
      tester.getCenter(find.text('Opel Astra')).dx,
      moreOrLessEquals(screenCenterX, epsilon: 1),
    );
  });
}
