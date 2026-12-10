import 'dart:io' show Platform;

import 'package:auto_explore/app.dart';
import 'package:auto_explore/core/db/pre_migration_snapshot.dart';
import 'package:auto_explore/core/errors/domain_error.dart';
import 'package:auto_explore/core/logging/app_logger.dart';
import 'package:auto_explore/features/map/data/last_known_location.dart';
import 'package:auto_explore/features/map/data/tile_provider_config.dart';
import 'package:auto_explore/features/map/presentation/providers/map_style_provider.dart';
import 'package:auto_explore/features/settings/data/drift_backup_service.dart'
    show kCurrentSchemaVersion;
import 'package:auto_explore/features/settings/data/restore_staging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _log = Logger('main');

/// MapTiler API key, injected at build time via one of:
///   flutter run --dart-define=MAPTILER_KEY=`your-key`
///   flutter run --dart-define-from-file=env/dev.json
///
/// Empty string when the flag is missing (CI without secret, fork PRs). The
/// map renders blank tiles in that case; a warning is logged in `main()` and
/// the diagnostics HUD surfaces the resulting HTTP 401 chain.
///
/// The key never appears in source, git history, or logs — this constant
/// is the only path from the toolchain to `TileProviderConfig`.
const kMaptilerKey = String.fromEnvironment('MAPTILER_KEY');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  setupLogging();

  // Framework errors — build/layout/paint.
  FlutterError.onError = (details) {
    FlutterError.presentError(details);
    final wrapped = DomainError.wrap(details.exception, details.stack);
    _log.severe('FlutterError', wrapped, details.stack);
  };

  // Async errors outside Flutter's callback zone.
  PlatformDispatcher.instance.onError = (error, stack) {
    final wrapped = DomainError.wrap(error, stack);
    _log.severe('PlatformDispatcher.onError', wrapped, stack);
    return true; // Prevent OS-level crash.
  };

  // Apply a pending backup restore (if one was staged in Settings) BEFORE the
  // database is ever opened. The DB opens lazily on the first
  // appDatabaseProvider read; doing the file swap here — with no open Drift
  // connections — avoids the live-close deadlock that an in-place restore hits.
  // Best-effort: any failure keeps the current DB and the app still boots.
  try {
    final docsDir = await getApplicationDocumentsDirectory();
    final applied = await applyPendingRestoreIfAny(docsDir.path);
    if (applied) {
      _log.info('Pending backup restore applied on launch.');
    }
    // Safety copy before Drift migrates an older database (schema v12 = the
    // vehicles / OdoStat merge). Runs AFTER a pending restore is swapped in, so
    // a restored older backup is snapshotted too. Never throws.
    snapshotDatabaseBeforeUpgrade(
      documentsDir: docsDir.path,
      databaseFileName: kAppDbFileName,
      targetSchemaVersion: kCurrentSchemaVersion,
    );
  } on Object catch (e, st) {
    _log.severe('Pending restore swap failed (keeping current DB)', e, st);
  }

  // Initialise the Riverpod container before the first frame.
  // The container is passed to UncontrolledProviderScope so the same instance
  // powers the entire widget tree.
  //
  // NOTE: facade.ready() is intentionally NOT called here. It is deferred to
  // TrackingService.startManual() / _openAutoTrip() / init()-when-resuming so
  // that the FGB "LICENSE VALIDATION FAILURE" nag toast only appears the first
  // time the user actually engages tracking, not on every cold start.

  // MapTiler tile-provider configuration.
  // Defaults chosen from 04-11-STYLE-SPIKE.md (dataviz / dataviz-dark).
  // The key is empty when --dart-define=MAPTILER_KEY is not set — we log a
  // warning but keep booting so the diagnostics HUD stays reachable.
  //
  // Plan 04-16-1 (2026-07-08 UX polish): map labels localized to the
  // system locale (falls back to 'de' when the locale is not a MapTiler-
  // supported code). See tile_provider_config.dart / resolveMapLanguage.
  if (kMaptilerKey.isEmpty) {
    _log.warning(
      'MAPTILER_KEY not set — map will render blank tiles. '
      'Pass --dart-define=MAPTILER_KEY=<key> or '
      '--dart-define-from-file=env/dev.json at run/build time.',
    );
  }
  final mapLanguage = resolveMapLanguage(Platform.localeName);
  _log.info(
    'Map labels language: $mapLanguage '
    '(from platform locale ${Platform.localeName})',
  );
  final tileProviderConfig = TileProviderConfig(
    lightStyle: MapTilerStyle.dataviz,
    darkStyle: MapTilerStyle.datavizDark,
    apiKey: kMaptilerKey,
    language: mapLanguage,
  );

  // Preload the persisted last-known map location so the map's initial camera
  // opens where the user last was instead of flashing the Berlin fallback on a
  // cold start (issue #5b). Read once here, before runApp, then injected via
  // an override so MapWidget has it synchronously at first build. Best-effort:
  // any failure falls back to null (Berlin default).
  LatLng? initialSeed;
  try {
    initialSeed = await LastKnownLocationStore(SharedPreferencesAsync()).read();
  } on Object catch (e) {
    _log.warning('Last-known location preload failed (using Berlin): $e');
  }

  final container = ProviderContainer(
    overrides: [
      tileProviderConfigProvider.overrideWithValue(tileProviderConfig),
      initialMapSeedProvider.overrideWithValue(initialSeed),
    ],
  );

  runApp(UncontrolledProviderScope(container: container, child: const App()));
}
