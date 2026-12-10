// Trailblazer: one-time safety copy of the database before a schema upgrade.
//
// The v11 → v12 upgrade (vehicles / OdoStat merge, 2026-12-10) runs on a
// database the user has used productively for months. Before Drift opens (and
// migrates) it, `main()` writes a full copy next to it. The migration itself
// is additive, but this guarantees a byte-for-byte way back if anything goes
// wrong on a real device.
//
// Pure dart:io + sqlite3 (no Flutter, no Riverpod) so it is unit-testable with
// a plain temp directory and runs safely in `main()` before `runApp` — the
// same constraints as `restore_staging.dart`.

import 'dart:io';

import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

final _log = Logger('pre_migration_snapshot');

/// Writes `pre_v<targetVersion>_backup.sqlite` into [documentsDir] when the
/// live database [databaseFileName] exists and its `user_version` is below
/// [targetSchemaVersion]. Never overwrites an existing snapshot (the FIRST
/// pre-upgrade state is the valuable one).
///
/// Uses `VACUUM INTO` on a direct sqlite3 connection, so content still sitting
/// in the `-wal` sidecar is included (a plain file copy would lose it). Must
/// run before Drift opens the database.
///
/// Returns the snapshot path when one was written, otherwise null. Never
/// throws — a failed snapshot is logged and the app starts normally.
String? snapshotDatabaseBeforeUpgrade({
  required String documentsDir,
  required String databaseFileName,
  required int targetSchemaVersion,
}) {
  final databasePath = p.join(documentsDir, databaseFileName);
  final snapshotPath = p.join(
    documentsDir,
    'pre_v${targetSchemaVersion}_backup.sqlite',
  );
  if (!File(databasePath).existsSync()) return null; // fresh install
  if (File(snapshotPath).existsSync()) return null; // already taken

  Database? database;
  try {
    database = sqlite3.open(databasePath);
    final storedVersion =
        database.select('PRAGMA user_version').first.values.first! as int;
    if (storedVersion >= targetSchemaVersion) return null;
    database.execute('VACUUM INTO ?', [snapshotPath]);
    _log.info(
      'Pre-upgrade snapshot written (v$storedVersion → '
      'v$targetSchemaVersion): $snapshotPath',
    );
    return snapshotPath;
  } on Object catch (error, stackTrace) {
    _log.severe('Pre-upgrade snapshot failed', error, stackTrace);
    return null;
  } finally {
    database?.close();
  }
}
