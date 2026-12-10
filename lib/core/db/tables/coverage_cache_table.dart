import 'package:auto_explore/core/db/tables/vehicles_table.dart';
import 'package:drift/drift.dart';

/// Per-vehicle, per-region coverage aggregate (rebuilt in schema v12).
///
/// v12 (2026-12-10): coverage is per vehicle, so the key is
/// `(vehicle_id, region_id)`. `driven_length_m` is that vehicle's driven road
/// length inside the region; the totals (`total_length_m`,
/// `real_total_length_m`) are vehicle-independent but duplicated per row so the
/// region browser needs a single read. Deleting a vehicle cascades its rows.
///
/// `invalidation_gen`, `real_total_updated_at` and `real_total_progress_json`
/// have had no readers since Plan 10-04 (bundled region totals). They are kept
/// only so the historic v5/v6 migration steps still compile; nothing writes
/// them.

class CoverageCache extends Table {
  IntColumn get vehicleId =>
      integer().references(Vehicles, #id, onDelete: KeyAction.cascade)();

  TextColumn get regionId => text()(); // OSM relation ID as string
  RealColumn get drivenLengthM =>
      real().withDefault(const Constant<double>(0))();
  RealColumn get totalLengthM =>
      real().withDefault(const Constant<double>(0))();
  DateTimeColumn get updatedAt => dateTime().withDefault(currentDateAndTime)();
  TextColumn get extractVersion => text().nullable()();
  IntColumn get invalidationGen => integer().withDefault(const Constant(0))();

  // v5 (2026-07-13): the REAL total road length of the whole region polygon,
  // computed once via tiled area-clipped Overpass `sum(length())` queries and
  // cached forever. `null` = not yet computed (the region browser shows a
  // spinner and falls back to `totalLengthM`). This fixes the bug where a
  // region's total only counted roads near the user's trips (e.g. Bayern
  // showing ~30 km). See RegionTotalLengthService.
  RealColumn get realTotalLengthM => real().nullable()();

  // When the real total was last computed (null until first computed).
  DateTimeColumn get realTotalUpdatedAt => dateTime().nullable()();

  // v6 (2026-07-14): resumable-compute accumulator for the tiled real-total
  // pass. JSON shape: {"v":1,"tiles":<cellDegrees>,"cells":{"<lat>,<lon>":m,…}}
  // where each key is a completed bbox cell and its value the summed road
  // meters. Non-null while a region's total is mid-compute; cleared back to
  // null once `real_total_length_m` is written. Lets RegionTotalLengthService
  // resume across app launches / kills instead of restarting a ~1600-cell
  // Bundesland pass from scratch. See RegionTotalLengthService.
  TextColumn get realTotalProgressJson => text().nullable()();

  @override
  Set<Column> get primaryKey => {vehicleId, regionId};
}
