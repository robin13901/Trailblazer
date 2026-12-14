import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/tables/way_region_attribution_table.dart';
import 'package:drift/drift.dart';

part 'way_region_attribution_dao.g.dart';

/// One attribution row as written by the compute isolate / read by recompute.
typedef AttributionRowValues = ({
  int wayId,
  String regionId,
  int adminLevel,
  double rangeStartM,
  double rangeEndM,
});

/// DAO for the per-way → region attribution cache (schema v8, compact since
/// v15).
///
/// Storage (2026-12-13): a way whose every row is `[0, L]` (fully inside each
/// of its regions — 97 % of ways) is stored as ONE [WholeWayAttributions] row
/// `(wayId, signatureId, L)` pointing at a shared [WayRegionSignatures] set.
/// Ways crossing a region boundary keep their rows in [WayRegionAttribution].
/// Measured on a real 133k-way cache: 28.4 MB → ~4 MB.
///
/// The split is INVISIBLE to callers: [getAllRows] expands compact ways back
/// into exactly the rows the single table used to hold — same way id, region
/// id, admin level, and bit-identical `0.0` / `L` doubles — so recompute and
/// the trip breakdown compute the same values as before.
///
/// * [getAttributedWayIds] — ways already attributed (compute skips them).
/// * [upsertBatch] — write the rows produced for new ways.
/// * [getAllRows] — every attribution row, read in one transaction.
/// * [compactStoredWholeWays] — move legacy whole-way rows to compact storage.
/// * [deleteByWayIds] / [deleteAll] — maintenance.
@DriftAccessor(
  tables: [WayRegionAttribution, WayRegionSignatures, WholeWayAttributions],
)
class WayRegionAttributionDao extends DatabaseAccessor<AppDatabase>
    with _$WayRegionAttributionDaoMixin {
  WayRegionAttributionDao(super.attachedDatabase);

  /// `computedAt` reported for rows expanded from compact storage. The column
  /// is write-only metadata (no reader uses it), so it is not stored per way.
  static final DateTime compactRowComputedAt =
      DateTime.fromMillisecondsSinceEpoch(0);

  /// All attribution rows (`wayId, regionId, adminLevel, rangeStartM,
  /// rangeEndM`) — boundary-way rows as stored plus compact ways expanded.
  /// Read inside one transaction so a concurrent compaction chunk can never
  /// make a way appear twice or not at all.
  Future<List<WayRegionAttributionData>> getAllRows() {
    return transaction(() async {
      final rows = await select(wayRegionAttribution).get();
      final signatures = await _signatureEntriesById();
      for (final compact in await select(wholeWayAttributions).get()) {
        for (final entry in signatures[compact.signatureId]!) {
          rows.add(
            WayRegionAttributionData(
              wayId: compact.wayId,
              regionId: entry.regionId,
              adminLevel: entry.adminLevel,
              rangeStartM: 0,
              rangeEndM: compact.lengthM,
              computedAt: compactRowComputedAt,
            ),
          );
        }
      }
      return rows;
    });
  }

  /// Deduplicated set of wayIds that already have attribution (either
  /// storage), so the compute isolate only attributes NEW ways.
  Future<Set<int>> getAttributedWayIds() async {
    final rows = await customSelect(
      'SELECT DISTINCT way_id FROM way_region_attribution '
      'UNION SELECT way_id FROM whole_way_attributions',
      readsFrom: {wayRegionAttribution, wholeWayAttributions},
    ).get();
    return rows.map((r) => r.read<int>('way_id')).toSet();
  }

  /// Bulk-write attribution rows with the exact semantics of the former
  /// single table's insert-or-replace on `(wayId, regionId, rangeStartM)`:
  /// a written row replaces the stored row with the same key, every other
  /// stored row of that way is kept. Each affected way's merged row set is
  /// then stored compactly (whole way) or as plain rows (boundary way).
  /// No-op on an empty list.
  Future<void> upsertBatch(List<WayRegionAttributionCompanion> rows) {
    if (rows.isEmpty) return Future.value();
    return transaction(() async {
      final wayIds = {for (final row in rows) row.wayId.value};
      // Merged row set per way, keyed by the old primary key.
      final merged = <int, Map<(String, double), AttributionRowValues>>{
        for (final wayId in wayIds) wayId: {},
      };
      for (final stored in await _rowsForWays(wayIds)) {
        merged[stored.wayId]![(stored.regionId, stored.rangeStartM)] = stored;
      }
      for (final row in rows) {
        final values = (
          wayId: row.wayId.value,
          regionId: row.regionId.value,
          adminLevel: row.adminLevel.value,
          rangeStartM: row.rangeStartM.value,
          rangeEndM: row.rangeEndM.value,
        );
        merged[values.wayId]![(values.regionId, values.rangeStartM)] = values;
      }

      final wholeWays = <int, List<AttributionRowValues>>{};
      final boundaryRows = <AttributionRowValues>[];
      for (final entry in merged.entries) {
        final wayRows = entry.value.values.toList();
        if (isWholeWay(wayRows)) {
          wholeWays[entry.key] = wayRows;
        } else {
          boundaryRows.addAll(wayRows);
        }
      }
      for (final chunk in _chunks(wayIds.toList())) {
        await (delete(
          wayRegionAttribution,
        )..where((t) => t.wayId.isIn(chunk))).go();
        await (delete(
          wholeWayAttributions,
        )..where((t) => t.wayId.isIn(chunk))).go();
      }
      if (boundaryRows.isNotEmpty) {
        final computedAt = DateTime.now();
        await batch(
          (b) => b.insertAll(wayRegionAttribution, [
            for (final r in boundaryRows)
              WayRegionAttributionCompanion.insert(
                wayId: r.wayId,
                regionId: r.regionId,
                adminLevel: r.adminLevel,
                rangeStartM: r.rangeStartM,
                rangeEndM: r.rangeEndM,
                computedAt: Value(computedAt),
              ),
          ]),
        );
      }
      await _writeWholeWays(wholeWays);
    });
  }

  /// Every stored row (both storages) of the given ways.
  Future<List<AttributionRowValues>> _rowsForWays(Set<int> wayIds) async {
    final out = <AttributionRowValues>[];
    final signatures = <int, List<({String regionId, int adminLevel})>>{};
    for (final chunk in _chunks(wayIds.toList())) {
      for (final row in await (select(
        wayRegionAttribution,
      )..where((t) => t.wayId.isIn(chunk))).get()) {
        out.add((
          wayId: row.wayId,
          regionId: row.regionId,
          adminLevel: row.adminLevel,
          rangeStartM: row.rangeStartM,
          rangeEndM: row.rangeEndM,
        ));
      }
      final compactRows = await (select(
        wholeWayAttributions,
      )..where((t) => t.wayId.isIn(chunk))).get();
      for (final compact in compactRows) {
        final entries = signatures[compact.signatureId] ??= parseSignature(
          (await (select(
                wayRegionSignatures,
              )..where((t) => t.id.equals(compact.signatureId))).getSingle())
              .entries,
        );
        for (final entry in entries) {
          out.add((
            wayId: compact.wayId,
            regionId: entry.regionId,
            adminLevel: entry.adminLevel,
            rangeStartM: 0,
            rangeEndM: compact.lengthM,
          ));
        }
      }
    }
    return out;
  }

  /// Splits [ids] into SQLite-variable-limit-safe chunks.
  static Iterable<List<int>> _chunks(List<int> ids) sync* {
    const size = 500;
    for (var start = 0; start < ids.length; start += size) {
      yield ids.sublist(
        start,
        start + size > ids.length ? ids.length : start + size,
      );
    }
  }

  /// Moves up to [maxWays] whole ways still stored as plain rows in
  /// [WayRegionAttribution] (pre-v15 data, or a restored older backup) into
  /// compact storage. One transaction per call; values are copied exactly.
  /// Returns the number of ways moved (0 = nothing left to compact).
  Future<int> compactStoredWholeWays({int maxWays = 500}) {
    return transaction(() async {
      final candidates = await customSelect(
        'SELECT way_id FROM way_region_attribution GROUP BY way_id '
        'HAVING MIN(range_start_m) = 0 AND MAX(range_start_m) = 0 '
        'AND MIN(range_end_m) = MAX(range_end_m) '
        'ORDER BY way_id LIMIT ?',
        variables: [Variable.withInt(maxWays)],
        readsFrom: {wayRegionAttribution},
      ).get();
      if (candidates.isEmpty) return 0;
      final wayIds = [for (final row in candidates) row.read<int>('way_id')];
      final stored = await (select(
        wayRegionAttribution,
      )..where((t) => t.wayId.isIn(wayIds))).get();
      final grouped = <int, List<AttributionRowValues>>{};
      for (final row in stored) {
        grouped.putIfAbsent(row.wayId, () => []).add(
          (
            wayId: row.wayId,
            regionId: row.regionId,
            adminLevel: row.adminLevel,
            rangeStartM: row.rangeStartM,
            rangeEndM: row.rangeEndM,
          ),
        );
      }
      final movable = {
        for (final entry in grouped.entries)
          if (isWholeWay(entry.value)) entry.key: entry.value,
      };
      if (movable.isEmpty) return 0;
      await _writeWholeWays(movable);
      await (delete(
        wayRegionAttribution,
      )..where((t) => t.wayId.isIn(movable.keys))).go();
      return movable.length;
    });
  }

  /// Delete attribution for the given wayIds (both storages).
  Future<int> deleteByWayIds(List<int> wayIds) {
    if (wayIds.isEmpty) return Future.value(0);
    return transaction(() async {
      var deleted = 0;
      for (final chunk in _chunks(wayIds)) {
        deleted += await (delete(
          wayRegionAttribution,
        )..where((t) => t.wayId.isIn(chunk))).go();
        deleted += await (delete(
          wholeWayAttributions,
        )..where((t) => t.wayId.isIn(chunk))).go();
      }
      return deleted;
    });
  }

  /// Clear the whole attribution cache (used by the full rebuild path).
  Future<int> deleteAll() {
    return transaction(() async {
      final plain = await delete(wayRegionAttribution).go();
      final compact = await delete(wholeWayAttributions).go();
      await delete(wayRegionSignatures).go();
      return plain + compact;
    });
  }

  /// True when [rows] (all of ONE way) can be stored compactly without losing
  /// anything: every row starts at exactly `+0.0`, all end at the same value,
  /// regions are unique, and no region id contains an encoding separator.
  static bool isWholeWay(List<AttributionRowValues> rows) {
    if (rows.isEmpty) return false;
    final length = rows.first.rangeEndM;
    final regions = <String>{};
    for (final row in rows) {
      if (row.rangeStartM != 0 || row.rangeStartM.isNegative) return false;
      if (row.rangeEndM != length) return false;
      if (row.regionId.isEmpty ||
          row.regionId.contains(':') ||
          row.regionId.contains(';')) {
        return false;
      }
      if (!regions.add(row.regionId)) return false;
    }
    return true;
  }

  /// Canonical signature text for one whole way's rows.
  static String signatureOf(List<AttributionRowValues> rows) {
    final entries = [for (final row in rows) (row.adminLevel, row.regionId)]
      ..sort((a, b) {
        final byLevel = a.$1.compareTo(b.$1);
        return byLevel != 0 ? byLevel : a.$2.compareTo(b.$2);
      });
    return [for (final (level, region) in entries) '$level:$region'].join(';');
  }

  /// Parses a signature text back into its `(regionId, adminLevel)` entries.
  static List<({String regionId, int adminLevel})> parseSignature(
    String entries,
  ) {
    return [
      for (final part in entries.split(';'))
        (
          regionId: part.substring(part.indexOf(':') + 1),
          adminLevel: int.parse(part.substring(0, part.indexOf(':'))),
        ),
    ];
  }

  Future<void> _writeWholeWays(
    Map<int, List<AttributionRowValues>> wholeWays,
  ) async {
    if (wholeWays.isEmpty) return;
    final idBySignature = <String, int>{};
    for (final rows in wholeWays.values) {
      idBySignature[signatureOf(rows)] = 0;
    }
    await batch(
      (b) => b.insertAll(wayRegionSignatures, [
        for (final text in idBySignature.keys)
          WayRegionSignaturesCompanion.insert(entries: text),
      ], mode: InsertMode.insertOrIgnore),
    );
    final texts = idBySignature.keys.toList();
    for (var start = 0; start < texts.length; start += 500) {
      final chunk = texts.sublist(
        start,
        start + 500 > texts.length ? texts.length : start + 500,
      );
      final stored = await (select(
        wayRegionSignatures,
      )..where((t) => t.entries.isIn(chunk))).get();
      for (final row in stored) {
        idBySignature[row.entries] = row.id;
      }
    }
    // Callers remove the ways' previous rows themselves (upsertBatch deletes
    // both storages first; compaction deletes the moved plain rows after).
    await batch(
      (b) => b.insertAll(wholeWayAttributions, [
        for (final entry in wholeWays.entries)
          WholeWayAttributionsCompanion.insert(
            wayId: Value(entry.key),
            signatureId: idBySignature[signatureOf(entry.value)]!,
            lengthM: entry.value.first.rangeEndM,
          ),
      ], mode: InsertMode.insertOrReplace),
    );
  }

  Future<Map<int, List<({String regionId, int adminLevel})>>>
  _signatureEntriesById() async {
    return {
      for (final row in await select(wayRegionSignatures).get())
        row.id: parseSignature(row.entries),
    };
  }
}
