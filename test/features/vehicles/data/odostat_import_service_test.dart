// OdoStatImportService — imports an OdoStat backup (a plain SQLite file) into
// the Trailblazer database. The fixture is a synthetic file built with the
// EXACT OdoStat v2 schema (read back from a real OdoStat backup), including
// the two identical same-day refuels real data contains.

import 'dart:io';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/errors/result.dart';
import 'package:auto_explore/features/vehicles/data/odostat_import_service.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../helpers/test_database.dart';

const _createVehiclesSql =
    'CREATE TABLE "vehicles" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
    '"name" TEXT NOT NULL UNIQUE, "propulsion_type" TEXT NOT NULL, '
    '"acquisition_date" INTEGER NOT NULL, "initial_mileage" INTEGER NOT NULL '
    'DEFAULT 0, "is_archived" INTEGER NOT NULL DEFAULT 0 CHECK '
    '("is_archived" IN (0, 1)), "sort_order" INTEGER NULL)';
const _createRefuelsSql =
    'CREATE TABLE "refuels" ("id" INTEGER NOT NULL PRIMARY KEY AUTOINCREMENT, '
    '"date" INTEGER NOT NULL, "vehicle_id" INTEGER NOT NULL REFERENCES '
    'vehicles (id) ON DELETE CASCADE, "cost" REAL NOT NULL, "amount" REAL '
    'NOT NULL, "fuel_type" TEXT NOT NULL)';
const _createOdometerReadingsSql =
    'CREATE TABLE "odometer_readings" ("id" INTEGER NOT NULL PRIMARY KEY '
    'AUTOINCREMENT, "date" INTEGER NOT NULL, "vehicle_id" INTEGER NOT NULL '
    'REFERENCES vehicles (id) ON DELETE CASCADE, "value" INTEGER NOT NULL)';
const List<String> _odoStatV2Schema = [
  _createVehiclesSql,
  _createRefuelsSql,
  _createOdometerReadingsSql,
];

/// Writes a synthetic OdoStat v2 backup: 2 vehicles, 4 refuels (incl. one
/// identical pair), 3 odometer readings.
String _writeOdoStatFixture(Directory directory, {int userVersion = 2}) {
  final path = p.join(directory.path, 'fixture.odostat');
  final database = sqlite3.open(path);
  try {
    _odoStatV2Schema.forEach(database.execute);
    database
      ..execute('PRAGMA user_version = $userVersion')
      ..execute(
        'INSERT INTO vehicles VALUES '
        "(1, 'Opel Astra', 'petrol', 20210204, 123100, 0, NULL), "
        "(2, 'Mercedes CLA 250+', 'electric', 20260826, 0, 0, 1)",
      )
      ..execute(
        'INSERT INTO refuels VALUES '
        "(266, 20260905, 1, 38.97, 17.1, 'superE10'), "
        "(267, 20260905, 1, 38.97, 17.1, 'superE10'), "
        "(268, 20261001, 1, 60.5, 35.2, 'superE5'), "
        "(269, 20261002, 2, 12.0, 30.0, 'electric')",
      )
      ..execute(
        'INSERT INTO odometer_readings VALUES '
        '(1, 20210204, 1, 123100), (2, 20261001, 1, 168000), '
        '(3, 20261002, 2, 50)',
      );
  } finally {
    database.close();
  }
  return path;
}

void main() {
  late AppDatabase db;
  late OdoStatImportService service;
  late Directory tempDirectory;

  setUp(() async {
    db = createInMemoryDatabase();
    await db.customSelect('SELECT 1').getSingle();
    service = OdoStatImportService(db);
    tempDirectory = Directory.systemTemp.createTempSync('odostat_import_');
  });

  tearDown(() async {
    await db.close();
    tempDirectory.deleteSync(recursive: true);
  });

  OdoStatImportSummary expectOk(Result<OdoStatImportSummary> result) {
    return result.when(
      ok: (summary) => summary,
      err: (error) => fail('import failed: $error'),
    );
  }

  test('imports every vehicle, refuel and odometer reading 1:1', () async {
    final path = _writeOdoStatFixture(tempDirectory);

    final summary = expectOk(await service.importFile(path));

    expect(summary.vehiclesCreated, 2);
    expect(summary.refuelsImported, 4);
    expect(summary.odometerReadingsImported, 3);

    final vehicles = await VehiclesDao(db).getAll();
    final opel = vehicles.firstWhere((v) => v.name == 'Opel Astra');
    final mercedes = vehicles.firstWhere((v) => v.name == 'Mercedes CLA 250+');
    expect(opel.propulsionType, PropulsionType.petrol);
    expect(opel.acquisitionDate, 20210204);
    expect(opel.initialMileage, 123100);
    expect(opel.odostatSourceId, 1);
    expect(mercedes.propulsionType, PropulsionType.electric);
    expect(mercedes.sortOrder, 1);
    expect(
      vehicles.where((v) => v.isActive),
      hasLength(1),
      reason: 'exactly one vehicle is active after the import',
    );

    final refuels = await db.select(db.refuels).get();
    expect(refuels.where((r) => r.vehicleId == opel.id), hasLength(3));
    expect(
      refuels.where((r) => r.vehicleId == mercedes.id).single.fuelType,
      FuelType.electric,
    );
    final readings = await db.select(db.odometerReadings).get();
    expect(readings.where((r) => r.vehicleId == opel.id), hasLength(2));
  });

  test('identical refuels are BOTH imported (no content dedupe)', () async {
    final path = _writeOdoStatFixture(tempDirectory);
    expectOk(await service.importFile(path));

    final pair = await (db.select(
      db.refuels,
    )..where((r) => r.date.equals(20260905))).get();
    expect(pair, hasLength(2));
    expect(pair.map((r) => r.odostatSourceId).toSet(), {266, 267});
  });

  test('a second import of the same file adds nothing', () async {
    final path = _writeOdoStatFixture(tempDirectory);
    expectOk(await service.importFile(path));

    final second = expectOk(await service.importFile(path));

    expect(second.nothingNew, isTrue);
    expect(second.vehiclesSkipped, 2);
    expect(second.refuelsSkipped, 4);
    expect(second.odometerReadingsSkipped, 3);
    expect(await db.select(db.vehicles).get(), hasLength(2));
    expect(await db.select(db.refuels).get(), hasLength(4));
    expect(await db.select(db.odometerReadings).get(), hasLength(3));
  });

  test(
    'merges into an existing Trailblazer vehicle with the same name',
    () async {
      final existingId = await seedVehicle(db, name: 'Opel Astra');
      final path = _writeOdoStatFixture(tempDirectory);

      final summary = expectOk(await service.importFile(path));

      expect(summary.vehiclesMerged, 1);
      expect(summary.vehiclesCreated, 1);
      final refuels = await db.select(db.refuels).get();
      expect(refuels.where((r) => r.vehicleId == existingId), hasLength(3));
      final existing = await VehiclesDao(db).getById(existingId);
      expect(existing!.odostatSourceId, 1);
    },
  );

  test('a name taken by a DIFFERENT imported vehicle gets a suffix', () async {
    await db
        .into(db.vehicles)
        .insert(
          VehiclesCompanion.insert(
            name: 'Opel Astra',
            propulsionType: PropulsionType.petrol,
            acquisitionDate: const Value(20200101),
          ).copyWith(odostatSourceId: const Value(99)),
        );
    final path = _writeOdoStatFixture(tempDirectory);

    expectOk(await service.importFile(path));

    final names = (await VehiclesDao(db).getAll()).map((v) => v.name);
    expect(names, contains('Opel Astra (OdoStat)'));
  });

  test('older OdoStat v1 files (extra columns) are accepted', () async {
    final path = p.join(tempDirectory.path, 'v1.odostat');
    sqlite3.open(path)
      ..execute(_odoStatV2Schema[0])
      ..execute(
        'CREATE TABLE refuels (id INTEGER PRIMARY KEY, date INTEGER, '
        'vehicle_id INTEGER, cost REAL, amount REAL, fuel_type TEXT, '
        'is_full INTEGER, odometer INTEGER, note TEXT)',
      )
      ..execute(
        'CREATE TABLE odometer_readings (id INTEGER PRIMARY KEY, date INTEGER, '
        'vehicle_id INTEGER, value INTEGER, note TEXT)',
      )
      ..execute('PRAGMA user_version = 1')
      ..execute(
        "INSERT INTO vehicles VALUES (1, 'Golf', 'diesel', 20150101, 0, 1, NULL)",
      )
      ..execute(
        "INSERT INTO refuels VALUES (1, 20150201, 1, 50, 40, 'diesel', 1, "
        "1000, 'voll')",
      )
      ..execute(
        "INSERT INTO odometer_readings VALUES (1, 20150201, 1, 1000, '')",
      )
      ..close();

    final summary = expectOk(await service.importFile(path));

    expect(summary.vehiclesCreated, 1);
    expect(summary.refuelsImported, 1);
    expect(summary.odometerReadingsImported, 1);
    expect((await VehiclesDao(db).getAll()).single.isArchived, isTrue);
  });

  group('invalid files are rejected and nothing is written', () {
    Future<void> expectRejected(String path) async {
      final result = await service.importFile(path);
      expect(result.isErr, isTrue);
      expect(await db.select(db.vehicles).get(), isEmpty);
      expect(await db.select(db.refuels).get(), isEmpty);
    }

    test('not a SQLite file', () async {
      final path = p.join(tempDirectory.path, 'garbage.odostat');
      File(path).writeAsStringSync('definitely not sqlite');
      await expectRejected(path);
    });

    test(
      'a SQLite file without OdoStat tables (e.g. a Trailblazer backup)',
      () async {
        final path = p.join(tempDirectory.path, 'other.sqlite');
        sqlite3.open(path)
          ..execute('CREATE TABLE trips (id INTEGER PRIMARY KEY)')
          ..close();
        await expectRejected(path);
      },
    );

    test('a backup from a newer OdoStat schema', () async {
      await expectRejected(
        _writeOdoStatFixture(tempDirectory, userVersion: 3),
      );
    });

    test('an unknown fuel type aborts the whole import (rollback)', () async {
      final path = _writeOdoStatFixture(tempDirectory);
      sqlite3.open(path)
        ..execute(
          "INSERT INTO refuels VALUES (999, 20261201, 1, 10, 5, 'kerosene')",
        )
        ..close();
      await expectRejected(path);
    });

    test(
      'an entry pointing at a missing vehicle rolls back everything',
      () async {
        final path = _writeOdoStatFixture(tempDirectory);
        sqlite3.open(path)
          ..execute('PRAGMA foreign_keys = OFF')
          ..execute(
            "INSERT INTO refuels VALUES (998, 20261201, 42, 10, 5, 'superE5')",
          )
          ..close();
        await expectRejected(path);
      },
    );
  });
}
