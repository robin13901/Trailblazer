import 'package:drift/drift.dart';

/// Compressed Overpass response cache, keyed by slippy z12 tile ID.
///
/// Populated by the Wave 2 way-candidate source (04-15) so re-driving the same
/// road doesn't re-hit the shared Overpass server. Size is bounded by a true
/// LRU on [lastUsedAt] (`_enforceLruBudget`, 30 MB high water → 24 MB low
/// water). Tiles never expire: one older than 90 days is re-fetched when next
/// needed, falling back to the cached copy if that fetch fails (2026-12-13).
///
/// Payload column stores the gzipped Overpass JSON envelope, compacted to the
/// Kfz ways + tags the parser reads (`compactOverpassBody`); parsing back into
/// `WayCandidate` domain objects is the reader's responsibility.
class OverpassWayCache extends Table {
  IntColumn get tileZ => integer()();
  IntColumn get tileX => integer()();
  IntColumn get tileY => integer()();
  DateTimeColumn get fetchedAt => dateTime().withDefault(currentDateAndTime)();

  /// Last time the tile was read from or written to the cache — the LRU key.
  /// Null for rows written before schema v14 (eviction falls back to
  /// [fetchedAt] for those).
  DateTimeColumn get lastUsedAt => dateTime().nullable()();
  IntColumn get wayCount => integer()();
  BlobColumn get payloadGzip => blob()();
  IntColumn get payloadBytes => integer()();

  @override
  Set<Column<Object>> get primaryKey => {tileZ, tileX, tileY};
}
