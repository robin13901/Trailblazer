import 'dart:io';

import 'package:auto_explore/core/db/pre_migration_snapshot.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory documentsDirectory;

  setUp(() {
    documentsDirectory = Directory.systemTemp.createTempSync('snapshot_');
  });

  tearDown(() => documentsDirectory.deleteSync(recursive: true));

  /// Creates `app_db.sqlite` at [userVersion] with [rowCount] rows, leaving
  /// the last rows in the WAL (the connection is kept in WAL mode).
  void createDatabase({required int userVersion, int rowCount = 3}) {
    sqlite3.open(p.join(documentsDirectory.path, 'app_db.sqlite'))
      ..execute('PRAGMA journal_mode = WAL')
      ..execute('CREATE TABLE trips (id INTEGER PRIMARY KEY)')
      ..execute('PRAGMA user_version = $userVersion')
      ..execute(
        'INSERT INTO trips (id) VALUES '
        '${List.generate(rowCount, (i) => '(${i + 1})').join(', ')}',
      )
      ..close();
  }

  String? snapshot() => snapshotDatabaseBeforeUpgrade(
    documentsDir: documentsDirectory.path,
    databaseFileName: 'app_db.sqlite',
    targetSchemaVersion: 12,
  );

  test('writes a complete copy of an older database', () {
    createDatabase(userVersion: 11);

    final path = snapshot();

    expect(path, p.join(documentsDirectory.path, 'pre_v12_backup.sqlite'));
    final copy = sqlite3.open(path!, mode: OpenMode.readOnly);
    addTearDown(copy.close);
    expect(copy.select('SELECT COUNT(*) AS c FROM trips').first['c'], 3);
    expect(copy.select('PRAGMA user_version').first.values.first, 11);
  });

  test('never overwrites an existing snapshot', () {
    createDatabase(userVersion: 11);
    final first = snapshot()!;
    final firstBytes = File(first).readAsBytesSync();

    expect(snapshot(), isNull);
    expect(File(first).readAsBytesSync(), firstBytes);
  });

  test('skips a database that is already current', () {
    createDatabase(userVersion: 12);
    expect(snapshot(), isNull);
    expect(
      File(
        p.join(documentsDirectory.path, 'pre_v12_backup.sqlite'),
      ).existsSync(),
      isFalse,
    );
  });

  test('skips a fresh install (no database yet)', () {
    expect(snapshot(), isNull);
  });

  test('never throws on an unreadable database', () {
    File(
      p.join(documentsDirectory.path, 'app_db.sqlite'),
    ).writeAsStringSync('not a database');
    expect(snapshot(), isNull);
  });
}
