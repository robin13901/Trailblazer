import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/tables/overpass_way_cache_table.dart';
import 'package:drift/drift.dart';

part 'overpass_way_cache_dao.g.dart';

/// DAO for the Overpass way-cache — gzipped raw JSON per slippy z12 tile.
///
/// Wave-2 flow (04-15) uses this to short-circuit re-fetching the same tile
/// when the user re-drives the same road.
///
/// Budget (2026-12-13): [kOverpassCacheHighWaterBytes] 30 MB compressed; when
/// a write pushes total bytes above it, evict the LEAST RECENTLY USED rows
/// (oldest `last_used_at`, falling back to `fetched_at` for pre-v14 rows)
/// until under [kOverpassCacheLowWaterBytes] 24 MB. Rows never expire — the
/// 90-day soft refresh lives in `OverpassWayCandidateSource`. With compacted
/// payloads (~75 KB per tile) 30 MB holds ~400 tiles.
@DriftAccessor(tables: [OverpassWayCache])
class OverpassWayCacheDao extends DatabaseAccessor<AppDatabase>
    with _$OverpassWayCacheDaoMixin {
  OverpassWayCacheDao(super.attachedDatabase);

  /// Eviction trigger: total compressed payload bytes above this.
  static const int kOverpassCacheHighWaterBytes = 30 * 1024 * 1024;

  /// Eviction target: evict until total bytes are at or below this.
  static const int kOverpassCacheLowWaterBytes = 24 * 1024 * 1024;

  /// Read the cache entry for slippy tile (z, x, y). Null on miss.
  Future<OverpassWayCacheData?> getByTile(int z, int x, int y) {
    return (select(overpassWayCache)..where(
          (t) => t.tileZ.equals(z) & t.tileX.equals(x) & t.tileY.equals(y),
        ))
        .getSingleOrNull();
  }

  /// Upsert a cache entry and enforce the LRU budget after write.
  Future<void> put({
    required int z,
    required int x,
    required int y,
    required Uint8List payloadGzip,
    required int wayCount,
    DateTime? now,
  }) async {
    await into(overpassWayCache).insertOnConflictUpdate(
      OverpassWayCacheCompanion.insert(
        tileZ: z,
        tileX: x,
        tileY: y,
        fetchedAt: Value(now ?? DateTime.now()),
        lastUsedAt: Value(now ?? DateTime.now()),
        wayCount: wayCount,
        payloadGzip: payloadGzip,
        payloadBytes: payloadGzip.length,
      ),
    );
    await _enforceLruBudget();
  }

  /// Stamp `last_used_at = now` on every tile in [tiles] — called when cached
  /// tiles are read for a match / recompute / overlay, so frequently used
  /// tiles move to the back of the LRU queue. One transaction per call.
  Future<void> touch(
    Iterable<({int z, int x, int y})> tiles, {
    DateTime? now,
  }) async {
    final list = tiles.toList();
    if (list.isEmpty) return;
    final stamp = now ?? DateTime.now();
    await transaction(() async {
      for (final tile in list) {
        await (update(overpassWayCache)..where(
              (t) =>
                  t.tileZ.equals(tile.z) &
                  t.tileX.equals(tile.x) &
                  t.tileY.equals(tile.y),
            ))
            .write(OverpassWayCacheCompanion(lastUsedAt: Value(stamp)));
      }
    });
  }

  /// Every cached tile's key and `fetched_at` (no payloads) — used by the
  /// one-shot payload compaction to walk the cache one row at a time.
  Future<List<({int z, int x, int y, DateTime fetchedAt})>> listKeys() async {
    final query = selectOnly(overpassWayCache)
      ..addColumns([
        overpassWayCache.tileZ,
        overpassWayCache.tileX,
        overpassWayCache.tileY,
        overpassWayCache.fetchedAt,
      ]);
    return [
      for (final row in await query.get())
        (
          z: row.read(overpassWayCache.tileZ)!,
          x: row.read(overpassWayCache.tileX)!,
          y: row.read(overpassWayCache.tileY)!,
          fetchedAt: row.read(overpassWayCache.fetchedAt)!,
        ),
    ];
  }

  /// Replace a tile's payload in place, keeping `fetched_at` / `last_used_at`
  /// — but ONLY if the row still has [expectedFetchedAt]. A tile re-fetched
  /// concurrently (newer `fetched_at`) is left alone so a compaction pass can
  /// never overwrite fresh data with an older payload. Returns rows updated.
  Future<int> replacePayloadIfUnchanged({
    required int z,
    required int x,
    required int y,
    required DateTime expectedFetchedAt,
    required Uint8List payloadGzip,
    required int wayCount,
  }) {
    return (update(overpassWayCache)..where(
          (t) =>
              t.tileZ.equals(z) &
              t.tileX.equals(x) &
              t.tileY.equals(y) &
              t.fetchedAt.equals(expectedFetchedAt),
        ))
        .write(
          OverpassWayCacheCompanion(
            payloadGzip: Value(payloadGzip),
            payloadBytes: Value(payloadGzip.length),
            wayCount: Value(wayCount),
          ),
        );
  }

  /// Delete every cached tile with `way_count == 0`. Returns count deleted.
  ///
  /// Used by the one-shot stuck-fetch recovery migration (2026-07-14) to purge
  /// tiles poisoned before the Overpass HTTP-200-error client fix: an HTML
  /// error page served under 200 was parsed to zero ways and cached as a
  /// 0-way tile that would otherwise persist for the 30-day TTL, permanently
  /// starving a trip's match of road data. Legitimately-empty tiles (water /
  /// forest) are also removed, but they are cheap to refetch and re-cache as
  /// 0 — we cannot distinguish poisoned from genuinely-empty without a
  /// refetch, so purging all 0-way tiles is the safe, self-healing choice.
  Future<int> deleteZeroWayTiles() {
    return (delete(overpassWayCache)..where((t) => t.wayCount.equals(0))).go();
  }

  /// Sum of all `payload_bytes` across the cache. Zero on empty.
  Future<int> totalBytes() async {
    final row = await customSelect(
      'SELECT COALESCE(SUM(payload_bytes), 0) AS bytes FROM overpass_way_cache',
      readsFrom: {overpassWayCache},
    ).getSingle();
    return row.read<int>('bytes');
  }

  /// Public entry to the LRU budget check (used after the compaction pass).
  Future<void> enforceBudget() => _enforceLruBudget();

  /// Delete least-recently-used rows until
  /// `totalBytes() <= [kOverpassCacheLowWaterBytes]`.
  ///
  /// No-op when already under the high-water mark. Runs an O(N) scan of the
  /// cache keys (no payloads) when triggered.
  Future<void> _enforceLruBudget() async {
    final total = await totalBytes();
    if (total <= kOverpassCacheHighWaterBytes) return;

    var running = total;
    final lastUse = coalesce<DateTime>([
      overpassWayCache.lastUsedAt,
      overpassWayCache.fetchedAt,
    ]);
    final query = selectOnly(overpassWayCache)
      ..addColumns([
        overpassWayCache.tileZ,
        overpassWayCache.tileX,
        overpassWayCache.tileY,
        overpassWayCache.payloadBytes,
      ])
      ..orderBy([OrderingTerm.asc(lastUse)]);
    final leastRecentlyUsed = [
      for (final row in await query.get())
        (
          tileZ: row.read(overpassWayCache.tileZ)!,
          tileX: row.read(overpassWayCache.tileX)!,
          tileY: row.read(overpassWayCache.tileY)!,
          payloadBytes: row.read(overpassWayCache.payloadBytes)!,
        ),
    ];
    for (final row in leastRecentlyUsed) {
      if (running <= kOverpassCacheLowWaterBytes) break;
      await (delete(overpassWayCache)..where(
            (t) =>
                t.tileZ.equals(row.tileZ) &
                t.tileX.equals(row.tileX) &
                t.tileY.equals(row.tileY),
          ))
          .go();
      running -= row.payloadBytes;
    }
  }
}
