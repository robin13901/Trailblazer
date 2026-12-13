// 2026-12-13: remembers WHY the last road fetch failed, so a trip stuck at
// "wird abgeglichen" can be diagnosed from the Settings dialog and from a DB
// export (the row lives in the exported `app_prefs` table).

import 'dart:convert';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:drift/drift.dart' show Variable;
import 'package:logging/logging.dart';

/// The most recent failed road fetch.
class RoadFetchFailure {
  const RoadFetchFailure({
    required this.tripId,
    required this.failedAt,
    required this.message,
  });

  final int tripId;
  final DateTime failedAt;
  final String message;
}

/// Persists the last road-fetch failure in the database's `app_prefs`
/// key/value table.
class RoadFetchDiagnostics {
  RoadFetchDiagnostics(this._database, {DateTime Function()? now})
    : _now = now ?? DateTime.now;

  static const String storageKey = 'last_road_fetch_error';

  final AppDatabase _database;
  final DateTime Function() _now;
  final _log = Logger('road_fetch_diagnostics');

  Future<void> record(int tripId, String message) async {
    final value = jsonEncode({
      'tripId': tripId,
      'failedAt': _now().toIso8601String(),
      'message': message,
    });
    try {
      await _database.customStatement(
        'INSERT OR REPLACE INTO app_prefs (key, value) VALUES (?, ?)',
        [storageKey, value],
      );
    } on Object catch (error) {
      _log.fine('could not persist road-fetch failure: $error');
    }
  }

  Future<RoadFetchFailure?> lastFailure() async {
    final rows = await _database
        .customSelect(
          'SELECT value FROM app_prefs WHERE key = ?',
          variables: [Variable.withString(storageKey)],
        )
        .get();
    if (rows.isEmpty) return null;
    final raw = rows.first.read<String?>('value');
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return RoadFetchFailure(
        tripId: decoded['tripId'] as int,
        failedAt: DateTime.parse(decoded['failedAt'] as String),
        message: decoded['message'] as String,
      );
    } on Object {
      return null;
    }
  }
}
