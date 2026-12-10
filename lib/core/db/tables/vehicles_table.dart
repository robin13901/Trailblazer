import 'package:auto_explore/core/db/converters/vehicle_enum_converters.dart';
import 'package:drift/drift.dart';

/// A vehicle the user drives (schema v12, 2026-12-10).
///
/// Every trip, refuel and odometer reading belongs to exactly one vehicle;
/// coverage and region statistics are computed per vehicle. Deleting a vehicle
/// cascades to all of its data.
///
/// Columns mirror OdoStat's `vehicles` table (so the OdoStat import maps 1:1)
/// plus:
///   * [isActive] — the single vehicle new trips are recorded for. The partial
///     unique index below lets the DATABASE guarantee at most one active row
///     (`is_active = 1`), so a buggy caller can never create two.
///   * [odostatSourceId] — the `vehicles.id` in the imported OdoStat file;
///     makes the import idempotent (a re-import skips rows it already has).
@TableIndex.sql(
  'CREATE UNIQUE INDEX vehicles_single_active '
  'ON vehicles (is_active) WHERE is_active = 1',
)
class Vehicles extends Table {
  IntColumn get id => integer().autoIncrement()();

  TextColumn get name => text().withLength(min: 1, max: 80).unique()();

  TextColumn get propulsionType =>
      text().map(const PropulsionTypeConverter())();

  /// Acquisition date, packed as yyyyMMdd (OdoStat convention). Optional
  /// (v13): unknown for e.g. a family member's car whose odometer is only read
  /// now and then.
  IntColumn get acquisitionDate => integer().nullable()();

  /// Odometer reading when the vehicle was acquired (km). Optional (v13) —
  /// without it, the first recorded odometer reading is the starting point.
  IntColumn get initialMileage => integer().nullable()();

  /// Archived vehicles are read-only: still viewable, but no new trips or
  /// entries can be added.
  BoolColumn get isArchived => boolean().withDefault(const Constant(false))();

  IntColumn get sortOrder => integer().nullable()();

  BoolColumn get isActive => boolean().withDefault(const Constant(false))();

  IntColumn get odostatSourceId => integer().nullable().unique()();
}
