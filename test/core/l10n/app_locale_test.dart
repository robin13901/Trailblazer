import 'package:auto_explore/core/l10n/app_locale.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('date picker is localized to German', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        locale: kAppLocale,
        supportedLocales: kAppSupportedLocales,
        localizationsDelegates: kAppLocalizationsDelegates,
        home: Builder(
          builder: (context) => Center(
            child: TextButton(
              onPressed: () => showDatePicker(
                context: context,
                initialDate: DateTime(2026, 3, 15),
                firstDate: DateTime(2020),
                lastDate: DateTime(2030),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    expect(find.text('Abbrechen'), findsOneWidget);
    expect(find.textContaining('März'), findsWidgets);
    expect(find.text('Cancel'), findsNothing);
  });
}
