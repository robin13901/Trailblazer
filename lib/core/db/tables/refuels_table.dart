import 'package:auto_explore/core/db/converters/vehicle_enum_converters.dart';
import 'package:auto_explore/core/db/tables/vehicles_table.dart';
import 'package:drift/drift.dart';

/// A refuel (combustion) or charge (electric) event (schema v12).
///
/// [amount] is litres for combustion vehicles and kWh for electric ones — the
/// unit follows the owning vehicle's propulsion type. Columns mirror OdoStat's
/// `refuels` table; [odostatSourceId] makes the OdoStat import idempotent.
/// Rows with identical content are legitimate (two same-day fills happen) and
/// must never be deduplicated by content.
class Refuels extends Table {
  IntColumn get id => integer().autoIncrement()();

  /// Date packed as yyyyMMdd.
  IntColumn get date => integer()();

  IntColumn get vehicleId =>
      integer().references(Vehicles, #id, onDelete: KeyAction.cascade)();

  /// Total price paid, in euro.
  RealColumn get cost => real()();

  /// Litres (combustion) or kWh (electric).
  RealColumn get amount => real()();

  TextColumn get fuelType => text().map(const FuelTypeConverter())();

  IntColumn get odostatSourceId => integer().nullable().unique()();
}
