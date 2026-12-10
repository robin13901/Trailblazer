// OdoStat import (2026-12-10): moves vehicles, refuels/charges and odometer
// readings from an OdoStat backup file (`.odostat`, a plain SQLite file made
// with `VACUUM INTO`) into Trailblazer, so OdoStat can be retired.
//
// Data-safety rules (the user's productive data — nothing may be lost):
//   * The source file is opened READ-ONLY and validated (quick_check,
//     user_version, required tables) before anything is written.
//   * Everything is written in ONE Drift transaction — a failure rolls back
//     completely, there are never partial imports.
//   * Idempotent via the `odostat_source_id` columns: a row already imported
//     from the same OdoStat id is skipped. Rows are NEVER deduplicated by
//     content — two identical same-day refuels are legitimate and real data
//     contains such pairs.

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/errors/domain_error.dart';
import 'package:auto_explore/core/errors/result.dart';
import 'package:auto_explore/features/vehicles/data/vehicles_dao.dart';
import 'package:auto_explore/features/vehicles/domain/fuel_type.dart';
import 'package:auto_explore/features/vehicles/domain/propulsion_type.dart';
import 'package:drift/drift.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

/// Newest OdoStat schema version this importer understands.
const int kMaxSupportedOdoStatSchemaVersion = 2;

/// Tables an OdoStat backup must contain.
const Set<String> kRequiredOdoStatTables = {
  'vehicles',
  'refuels',
  'odometer_readings',
};

/// What one import run did, per table.
@immutable
class OdoStatImportSummary {
  const OdoStatImportSummary({
    required this.vehiclesCreated,
    required this.vehiclesMerged,
    required this.vehiclesSkipped,
    required this.refuelsImported,
    required this.refuelsSkipped,
    required this.odometerReadingsImported,
    required this.odometerReadingsSkipped,
  });

  /// New Trailblazer vehicles created from OdoStat vehicles.
  final int vehiclesCreated;

  /// OdoStat vehicles matched (by name) to an existing Trailblazer vehicle.
  final int vehiclesMerged;

  /// OdoStat vehicles already imported by an earlier run.
  final int vehiclesSkipped;

  final int refuelsImported;

  /// Refuels already imported by an earlier run.
  final int refuelsSkipped;

  final int odometerReadingsImported;

  /// Odometer readings already imported by an earlier run.
  final int odometerReadingsSkipped;

  /// True when this run added nothing (e.g. the same file imported twice).
  bool get nothingNew =>
      vehiclesCreated == 0 &&
      vehiclesMerged == 0 &&
      refuelsImported == 0 &&
      odometerReadingsImported == 0;
}

/// Imports an OdoStat backup into the Trailblazer database.
class OdoStatImportService {
  OdoStatImportService(this._database, {Logger? logger})
    : _vehiclesDao = VehiclesDao(_database),
      _log = logger ?? Logger('OdoStatImportService');

  final AppDatabase _database;
  final VehiclesDao _vehiclesDao;
  final Logger _log;

  /// Validates and imports the OdoStat backup at [sourcePath].
  ///
  /// Returns `Err(StorageError)` with a German, user-facing message when the
  /// file is not a usable OdoStat backup; nothing is written in that case.
  Future<Result<OdoStatImportSummary>> importFile(String sourcePath) async {
    final _OdoStatSnapshot snapshot;
    try {
      snapshot = _readSnapshot(sourcePath);
    } on _InvalidOdoStatFile catch (error) {
      return Err(StorageError(error.message));
    } on sqlite.SqliteException catch (error, stackTrace) {
      return Err(
        StorageError(
          'Die Datei ist keine gültige OdoStat-Sicherung.',
          cause: error,
          stackTrace: stackTrace,
        ),
      );
    }

    try {
      final summary = await _database.transaction(() => _write(snapshot));
      _log.info(
        'OdoStat import: vehicles +${summary.vehiclesCreated} '
        '~${summary.vehiclesMerged} =${summary.vehiclesSkipped}, '
        'refuels +${summary.refuelsImported} =${summary.refuelsSkipped}, '
        'odometer +${summary.odometerReadingsImported} '
        '=${summary.odometerReadingsSkipped}',
      );
      return Ok(summary);
      // DomainError.wrap accepts any throwable (Drift/SQLite errors included).
      // ignore: avoid_catches_without_on_clauses
    } catch (error, stackTrace) {
      _log.warning('OdoStat import failed — rolled back', error, stackTrace);
      return Err(DomainError.wrap(error, stackTrace));
    }
  }

  // ---------------------------------------------------------------------------
  // Read (source file, read-only)
  // ---------------------------------------------------------------------------

  _OdoStatSnapshot _readSnapshot(String sourcePath) {
    final source = sqlite.sqlite3.open(
      sourcePath,
      mode: sqlite.OpenMode.readOnly,
    );
    try {
      final check = source.select('PRAGMA quick_check');
      if (check.isEmpty || check.first.values.first != 'ok') {
        throw const _InvalidOdoStatFile(
          'Die OdoStat-Sicherung ist beschädigt.',
        );
      }
      final schemaVersion =
          source.select('PRAGMA user_version').first.values.first! as int;
      if (schemaVersion > kMaxSupportedOdoStatSchemaVersion) {
        throw const _InvalidOdoStatFile(
          'Die OdoStat-Sicherung stammt aus einer neueren OdoStat-Version.',
        );
      }
      final tables = source
          .select("SELECT name FROM sqlite_master WHERE type = 'table'")
          .map((row) => row['name']! as String)
          .toSet();
      if (!tables.containsAll(kRequiredOdoStatTables)) {
        throw const _InvalidOdoStatFile(
          'Die Datei ist keine OdoStat-Sicherung.',
        );
      }

      // Only the columns this importer needs — older OdoStat files (v1) had
      // extra refuel/odometer columns (is_full, odometer, note) that are
      // simply ignored.
      final vehicles = [
        for (final row in source.select(
          'SELECT id, name, propulsion_type, acquisition_date, '
          'initial_mileage, is_archived, sort_order FROM vehicles ORDER BY id',
        ))
          _OdoStatVehicle(
            sourceId: row['id']! as int,
            name: row['name']! as String,
            propulsionType: _parsePropulsion(row['propulsion_type']! as String),
            acquisitionDate: row['acquisition_date']! as int,
            initialMileage: row['initial_mileage']! as int,
            isArchived: (row['is_archived']! as int) != 0,
            sortOrder: row['sort_order'] as int?,
          ),
      ];
      final refuels = [
        for (final row in source.select(
          'SELECT id, date, vehicle_id, cost, amount, fuel_type '
          'FROM refuels ORDER BY id',
        ))
          _OdoStatRefuel(
            sourceId: row['id']! as int,
            date: row['date']! as int,
            sourceVehicleId: row['vehicle_id']! as int,
            cost: (row['cost']! as num).toDouble(),
            amount: (row['amount']! as num).toDouble(),
            fuelType: _parseFuelType(row['fuel_type']! as String),
          ),
      ];
      final odometerReadings = [
        for (final row in source.select(
          'SELECT id, date, vehicle_id, value FROM odometer_readings ORDER BY id',
        ))
          _OdoStatOdometerReading(
            sourceId: row['id']! as int,
            date: row['date']! as int,
            sourceVehicleId: row['vehicle_id']! as int,
            value: row['value']! as int,
          ),
      ];
      return _OdoStatSnapshot(
        vehicles: vehicles,
        refuels: refuels,
        odometerReadings: odometerReadings,
      );
    } finally {
      source.close();
    }
  }

  static PropulsionType _parsePropulsion(String stored) {
    for (final value in PropulsionType.values) {
      if (value.name == stored) return value;
    }
    throw _InvalidOdoStatFile('Unbekannte Antriebsart in OdoStat: $stored');
  }

  static FuelType _parseFuelType(String stored) {
    for (final value in FuelType.values) {
      if (value.name == stored) return value;
    }
    throw _InvalidOdoStatFile('Unbekannte Kraftstoffart in OdoStat: $stored');
  }

  // ---------------------------------------------------------------------------
  // Write (inside one transaction)
  // ---------------------------------------------------------------------------

  Future<OdoStatImportSummary> _write(_OdoStatSnapshot snapshot) async {
    var vehiclesCreated = 0;
    var vehiclesMerged = 0;
    var vehiclesSkipped = 0;

    // OdoStat vehicle id → Trailblazer vehicle id.
    final vehicleIdBySourceId = <int, int>{};
    for (final source in snapshot.vehicles) {
      final alreadyImported =
          await (_database.select(
                _database.vehicles,
              )..where((v) => v.odostatSourceId.equals(source.sourceId)))
              .getSingleOrNull();
      if (alreadyImported != null) {
        vehicleIdBySourceId[source.sourceId] = alreadyImported.id;
        vehiclesSkipped++;
        continue;
      }

      final sameName = await _vehiclesDao.getByName(source.name);
      if (sameName != null && sameName.odostatSourceId == null) {
        // The user already created this vehicle in Trailblazer (e.g. in the
        // vehicle setup) — attach the OdoStat data to it instead of failing on
        // the unique name.
        await (_database.update(_database.vehicles)
              ..where((v) => v.id.equals(sameName.id)))
            .write(VehiclesCompanion(odostatSourceId: Value(source.sourceId)));
        vehicleIdBySourceId[source.sourceId] = sameName.id;
        vehiclesMerged++;
        continue;
      }

      final name = sameName == null
          ? source.name
          : await _uniqueName(source.name);
      vehicleIdBySourceId[source.sourceId] = await _vehiclesDao.insertVehicle(
        VehiclesCompanion.insert(
          name: name,
          propulsionType: source.propulsionType,
          acquisitionDate: Value(source.acquisitionDate),
          initialMileage: Value(source.initialMileage),
          isArchived: Value(source.isArchived),
          sortOrder: Value(source.sortOrder),
          odostatSourceId: Value(source.sourceId),
        ),
      );
      vehiclesCreated++;
    }

    final importedRefuelIds = await _existingSourceIds(_database.refuels);
    var refuelsImported = 0;
    var refuelsSkipped = 0;
    for (final refuel in snapshot.refuels) {
      if (importedRefuelIds.contains(refuel.sourceId)) {
        refuelsSkipped++;
        continue;
      }
      await _vehiclesDao.insertRefuel(
        RefuelsCompanion.insert(
          date: refuel.date,
          vehicleId: _mappedVehicleId(
            vehicleIdBySourceId,
            refuel.sourceVehicleId,
          ),
          cost: refuel.cost,
          amount: refuel.amount,
          fuelType: refuel.fuelType,
          odostatSourceId: Value(refuel.sourceId),
        ),
      );
      refuelsImported++;
    }

    final importedReadingIds = await _existingSourceIds(
      _database.odometerReadings,
    );
    var odometerReadingsImported = 0;
    var odometerReadingsSkipped = 0;
    for (final reading in snapshot.odometerReadings) {
      if (importedReadingIds.contains(reading.sourceId)) {
        odometerReadingsSkipped++;
        continue;
      }
      await _vehiclesDao.insertOdometerReading(
        OdometerReadingsCompanion.insert(
          date: reading.date,
          vehicleId: _mappedVehicleId(
            vehicleIdBySourceId,
            reading.sourceVehicleId,
          ),
          value: reading.value,
          odostatSourceId: Value(reading.sourceId),
        ),
      );
      odometerReadingsImported++;
    }

    return OdoStatImportSummary(
      vehiclesCreated: vehiclesCreated,
      vehiclesMerged: vehiclesMerged,
      vehiclesSkipped: vehiclesSkipped,
      refuelsImported: refuelsImported,
      refuelsSkipped: refuelsSkipped,
      odometerReadingsImported: odometerReadingsImported,
      odometerReadingsSkipped: odometerReadingsSkipped,
    );
  }

  int _mappedVehicleId(Map<int, int> vehicleIdBySourceId, int sourceVehicleId) {
    final vehicleId = vehicleIdBySourceId[sourceVehicleId];
    if (vehicleId == null) {
      // A dangling FK in the source would otherwise silently drop the entry.
      // Abort the whole (transactional) import instead.
      throw StateError(
        'OdoStat entry references unknown vehicle $sourceVehicleId',
      );
    }
    return vehicleId;
  }

  Future<Set<int>> _existingSourceIds(TableInfo<Table, dynamic> table) async {
    final rows = await _database
        .customSelect(
          'SELECT odostat_source_id FROM ${table.actualTableName} '
          'WHERE odostat_source_id IS NOT NULL',
          readsFrom: {table},
        )
        .get();
    return rows.map((row) => row.read<int>('odostat_source_id')).toSet();
  }

  /// A name not yet taken by another vehicle: "Name (OdoStat)", then
  /// "Name (OdoStat 2)", …
  Future<String> _uniqueName(String baseName) async {
    var candidate = '$baseName (OdoStat)';
    var counter = 2;
    while (await _vehiclesDao.getByName(candidate) != null) {
      candidate = '$baseName (OdoStat $counter)';
      counter++;
    }
    return candidate;
  }
}

class _InvalidOdoStatFile implements Exception {
  const _InvalidOdoStatFile(this.message);
  final String message;
}

class _OdoStatSnapshot {
  const _OdoStatSnapshot({
    required this.vehicles,
    required this.refuels,
    required this.odometerReadings,
  });
  final List<_OdoStatVehicle> vehicles;
  final List<_OdoStatRefuel> refuels;
  final List<_OdoStatOdometerReading> odometerReadings;
}

class _OdoStatVehicle {
  const _OdoStatVehicle({
    required this.sourceId,
    required this.name,
    required this.propulsionType,
    required this.acquisitionDate,
    required this.initialMileage,
    required this.isArchived,
    required this.sortOrder,
  });
  final int sourceId;
  final String name;
  final PropulsionType propulsionType;
  final int acquisitionDate;
  final int initialMileage;
  final bool isArchived;
  final int? sortOrder;
}

class _OdoStatRefuel {
  const _OdoStatRefuel({
    required this.sourceId,
    required this.date,
    required this.sourceVehicleId,
    required this.cost,
    required this.amount,
    required this.fuelType,
  });
  final int sourceId;
  final int date;
  final int sourceVehicleId;
  final double cost;
  final double amount;
  final FuelType fuelType;
}

class _OdoStatOdometerReading {
  const _OdoStatOdometerReading({
    required this.sourceId,
    required this.date,
    required this.sourceVehicleId,
    required this.value,
  });
  final int sourceId;
  final int date;
  final int sourceVehicleId;
  final int value;
}
