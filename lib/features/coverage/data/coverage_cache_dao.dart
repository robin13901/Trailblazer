// CoverageCacheDao — the sole write/read path for the `coverage_cache` table.
//
// Schema v12 (2026-12-10): coverage is PER VEHICLE — every row is keyed by
// `(vehicle_id, region_id)` and every read is scoped to one vehicle.
//
// Follows the plain `DatabaseAccessor<AppDatabase>` pattern used by
// `TripsDao` (no codegen, no `part` file).

import 'package:auto_explore/core/db/app_database.dart';
import 'package:drift/drift.dart';

/// CRUD over `coverage_cache`.
///
/// Row class is Drift-generated [CoverageCacheData]. Callers wire this DAO in
/// via `coverageCacheDaoProvider` (see `coverage_providers.dart`); direct
/// construction is reserved for tests that inject a
/// `NativeDatabase.memory()`-backed [AppDatabase].
class CoverageCacheDao extends DatabaseAccessor<AppDatabase> {
  CoverageCacheDao(super.attachedDatabase);

  $CoverageCacheTable get _table => attachedDatabase.coverageCache;

  /// Insert or replace the row for ([vehicleId], [regionId]). Written only by
  /// the recompute pass (`CoverageComputeService.recompute`).
  ///
  /// [realTotalLengthM] is the bundled per-region total from
  /// `RegionTotalsLookup`; when null the UI falls back to [totalLengthM].
  Future<void> upsert({
    required int vehicleId,
    required String regionId,
    required double drivenLengthM,
    required double totalLengthM,
    required DateTime updatedAt,
    String? extractVersion,
    double? realTotalLengthM,
  }) {
    return into(_table).insertOnConflictUpdate(
      CoverageCacheCompanion.insert(
        vehicleId: vehicleId,
        regionId: regionId,
        drivenLengthM: Value(drivenLengthM),
        totalLengthM: Value(totalLengthM),
        updatedAt: Value(updatedAt),
        extractVersion: Value(extractVersion),
        realTotalLengthM: Value(realTotalLengthM),
      ),
    );
  }

  /// Point-read of [vehicleId]'s row for [regionId]; null when the vehicle has
  /// never driven in the region (or the recompute has not run yet).
  Future<CoverageCacheData?> getByRegionId({
    required int vehicleId,
    required String regionId,
  }) {
    return (select(_table)..where(
          (r) => r.vehicleId.equals(vehicleId) & r.regionId.equals(regionId),
        ))
        .getSingleOrNull();
  }

  /// Truncate the cache for ALL vehicles (the recompute rebuilds it inside the
  /// same transaction). Returns rows removed.
  Future<int> deleteAll() => delete(_table).go();

  /// All of [vehicleId]'s rows with any driven coverage (driven_length_m > 0),
  /// for the region browser. Names/levels are resolved from AdminRegionLookup
  /// by the caller.
  Future<List<CoverageCacheData>> getAllWithCoverage(int vehicleId) {
    return (select(_table)..where(
          (r) =>
              r.vehicleId.equals(vehicleId) &
              r.drivenLengthM.isBiggerThanValue(0),
        ))
        .get();
  }

  /// Reactive version of [getAllWithCoverage]. Re-emits on ANY write to
  /// `coverage_cache` (Drift table-write invalidation, not value-diffing), so
  /// the region browser refreshes on its own as a recompute commits.
  Stream<List<CoverageCacheData>> watchAllWithCoverage(int vehicleId) {
    return (select(_table)..where(
          (r) =>
              r.vehicleId.equals(vehicleId) &
              r.drivenLengthM.isBiggerThanValue(0),
        ))
        .watch();
  }
}
