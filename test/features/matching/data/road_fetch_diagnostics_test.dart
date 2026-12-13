// Tests for [RoadFetchDiagnostics] — last road-fetch failure persisted in the
// exported `app_prefs` table.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/features/matching/data/road_fetch_diagnostics.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late AppDatabase database;

  setUp(() => database = AppDatabase(NativeDatabase.memory()));
  tearDown(() => database.close());

  test('no failure recorded → null', () async {
    expect(await RoadFetchDiagnostics(database).lastFailure(), isNull);
  });

  test('record then read round-trips; a newer failure replaces it', () async {
    var clock = DateTime(2026, 12, 13, 16, 39);
    final diagnostics = RoadFetchDiagnostics(database, now: () => clock);

    await diagnostics.record(118, 'maps.mail.ru: HTTP 504');
    clock = clock.add(const Duration(minutes: 1));
    await diagnostics.record(118, 'overpass-api.de: timeout after 90s');

    final failure = await diagnostics.lastFailure();
    expect(failure!.tripId, 118);
    expect(failure.failedAt, DateTime(2026, 12, 13, 16, 40));
    expect(failure.message, 'overpass-api.de: timeout after 90s');

    final rows = await database.customSelect('SELECT key FROM app_prefs').get();
    expect(rows, hasLength(1), reason: 'single key, overwritten in place');
  });

  test('corrupt stored value reads as null instead of throwing', () async {
    await database.customStatement(
      'INSERT INTO app_prefs (key, value) VALUES (?, ?)',
      [RoadFetchDiagnostics.storageKey, 'not json'],
    );
    expect(await RoadFetchDiagnostics(database).lastFailure(), isNull);
  });
}
