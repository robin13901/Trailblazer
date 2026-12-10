import 'package:auto_explore/core/db/tables/vehicles_table.dart';
import 'package:drift/drift.dart';

/// A standalone odometer reading (km) on a given date (schema v12).
///
/// Columns mirror OdoStat's `odometer_readings` table; [odostatSourceId] makes
/// the OdoStat import idempotent.
class OdometerReadings extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Date packed as yyyyMMdd.
  IntColumn get date => integer()();

  IntColumn get vehicleId =>
      integer().references(Vehicles, #id, onDelete: KeyAction.cascade)();

  /// Odometer value in kilometres.
  IntColumn get value => integer()();

  IntColumn get odostatSourceId => integer().nullable().unique()();
}
