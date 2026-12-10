// Trailblazer Phase 9, Plan 09-07:
// Integration widget test for the assembled SettingsScreen.
//
// Verifies that all sections are wired together in a single screen:
//   - Section headers: Data & Backup, Coverage, Permissions, About
//   - The "Full settings arrive in Phase 10" placeholder is GONE
//   - DataBackupSection tiles are present (09-05)
//   - Removed entries (2026-12-09) stay gone: OSS licenses, diagnostics HUD,
//     raw-GPS retention picker
//   - The app bar uses the tinted glass theme (no scrolled-under recolour)
//
// Strategy: InMemorySharedPreferencesAsync for appPrefsProvider (covers
// CoverageColorSection). Platform-channel services are overridden with fakes.

import 'package:auto_explore/core/theme/app_theme.dart';
import 'package:auto_explore/features/onboarding/data/permission_service_provider.dart';
import 'package:auto_explore/features/settings/data/backup_service_provider.dart';
import 'package:auto_explore/features/settings/data/file_platform_provider.dart';
import 'package:auto_explore/features/settings/presentation/settings_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../onboarding/fakes/fake_permission_service.dart';
import '../fakes/fake_backup_service.dart';
import '../fakes/fake_file_platform.dart';

void main() {
  setUp(() {
    SharedPreferencesAsyncPlatform.instance =
        InMemorySharedPreferencesAsync.empty();
  });

  Future<void> pumpScreen(WidgetTester tester) async {
    // Tall surface so all sections mount eagerly (not lazy-off-viewport).
    await tester.binding.setSurfaceSize(const Size(800, 4000));
    addTearDown(() => tester.binding.setSurfaceSize(const Size(800, 600)));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          backupServiceProvider.overrideWithValue(FakeBackupService()),
          filePlatformProvider.overrideWithValue(FakeFilePlatform()),
          permissionServiceProvider.overrideWithValue(FakePermissionService()),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          darkTheme: AppTheme.dark,
          home: const SettingsScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  group('SettingsScreen', () {
    // ── Section headers ───────────────────────────────────────────────────────

    testWidgets('renders Data & Backup section header', (tester) async {
      await pumpScreen(tester);
      // _SectionHeader uppercases the title text.
      expect(find.text('DATEN & BACKUP'), findsOneWidget);
    });

    testWidgets('renders Coverage section header', (tester) async {
      await pumpScreen(tester);
      expect(find.text('ABDECKUNG'), findsOneWidget);
    });

    testWidgets('renders Permissions section header', (tester) async {
      await pumpScreen(tester);
      expect(find.text('BERECHTIGUNGEN'), findsOneWidget);
    });

    testWidgets('renders About section header', (tester) async {
      await pumpScreen(tester);
      expect(find.text('ÜBER'), findsOneWidget);
    });

    // ── Placeholder removed ───────────────────────────────────────────────────

    testWidgets('placeholder tile is absent', (tester) async {
      await pumpScreen(tester);
      expect(
        find.text('Full settings arrive in Phase 10'),
        findsNothing,
      );
    });

    // ── DataBackupSection tiles (09-05) ───────────────────────────────────────

    testWidgets('Back up my data tile is present', (tester) async {
      await pumpScreen(tester);
      expect(find.text('Meine Daten sichern'), findsOneWidget);
    });

    testWidgets('Restore from backup tile is present', (tester) async {
      await pumpScreen(tester);
      expect(find.text('Aus Backup wiederherstellen'), findsOneWidget);
    });

    // ── Removed entries (2026-12-09) ─────────────────────────────────────────

    testWidgets('Open-source licenses entry is gone', (tester) async {
      await pumpScreen(tester);
      expect(find.text('Open-Source-Lizenzen'), findsNothing);
    });

    testWidgets('diagnostics HUD toggle is gone', (tester) async {
      await pumpScreen(tester);
      expect(find.text('DIAGNOSE'), findsNothing);
      expect(find.text('Diagnose-HUD anzeigen'), findsNothing);
      expect(find.text('Tracking-Diagnose'), findsNothing);
    });

    testWidgets('raw-GPS retention picker is gone', (tester) async {
      await pumpScreen(tester);
      expect(find.text('GPS-Rohdaten-Aufbewahrung'), findsNothing);
    });

    // ── About section ─────────────────────────────────────────────────────────

    testWidgets('About shows the development version label', (tester) async {
      await pumpScreen(tester);
      // Tests run without --dart-define=APP_COMMIT_COUNT.
      expect(find.text('Entwicklungsversion'), findsOneWidget);
    });

    // ── Tinted app bar ────────────────────────────────────────────────────────

    testWidgets('app bar uses the tinted theme without scroll recolour', (
      tester,
    ) async {
      await pumpScreen(tester);
      final appBarTheme = Theme.of(
        tester.element(find.byType(AppBar)),
      ).appBarTheme;
      expect(appBarTheme.scrolledUnderElevation, 0);
      expect(appBarTheme.surfaceTintColor, Colors.transparent);
      expect(appBarTheme.shape, isA<Border>());
    });

    testWidgets('app bar is frosted (blurs the list scrolling beneath)', (
      tester,
    ) async {
      await pumpScreen(tester);
      expect(
        find.descendant(
          of: find.byType(AppBar),
          matching: find.byType(BackdropFilter),
        ),
        findsOneWidget,
      );
    });
  });
}
