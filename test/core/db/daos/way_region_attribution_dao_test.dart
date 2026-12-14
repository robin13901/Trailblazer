// WayRegionAttributionDao (compact storage since schema v15): whole ways are
// stored as one row + shared signature, boundary ways as plain rows — and
// getAllRows must hand back exactly the rows that were written.

import 'dart:math';

import 'package:auto_explore/core/db/app_database.dart';
import 'package:auto_explore/core/db/daos/way_region_attribution_dao.dart';
import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

WayRegionAttributionCompanion _row(
  int wayId,
  String regionId,
  int level,
  double start,
  double end,
) => WayRegionAttributionCompanion.insert(
  wayId: wayId,
  regionId: regionId,
  adminLevel: level,
  rangeStartM: start,
  rangeEndM: end,
  computedAt: Value(DateTime(2026, 12, 13)),
);

/// The rows of a way lying fully inside one Ortsteil (levels 4–10).
List<WayRegionAttributionCompanion> _wholeWay(int wayId, double length) => [
  _row(wayId, '62428', 4, 0, length),
  _row(wayId, '62466', 6, 0, length),
  _row(wayId, '1021111', 8, 0, length),
  _row(wayId, '9000001', 10, 0, length),
];

/// A way crossing from region A into region B at 40.25 m.
List<WayRegionAttributionCompanion> _boundaryWay(int wayId) => [
  _row(wayId, '62428', 4, 0, 100.5),
  _row(wayId, '1021111', 8, 0, 40.25),
  _row(wayId, '1022222', 8, 40.25, 100.5),
];

/// Order-independent, bit-exact projection of what readers see.
List<String> _canonical(Iterable<WayRegionAttributionData> rows) => [
  for (final r in rows)
    [
      r.wayId,
      r.regionId,
      r.adminLevel,
      r.rangeStartM.toStringAsExponential(17),
      r.rangeEndM.toStringAsExponential(17),
    ].join('|'),
]..sort();

List<String> _canonicalCompanions(
  Iterable<WayRegionAttributionCompanion> rows,
) => [
  for (final r in rows)
    [
      r.wayId.value,
      r.regionId.value,
      r.adminLevel.value,
      r.rangeStartM.value.toStringAsExponential(17),
      r.rangeEndM.value.toStringAsExponential(17),
    ].join('|'),
]..sort();

Future<({int plain, int compact, int signatures})> _counts(
  AppDatabase db,
) async {
  final row = await db
      .customSelect(
        'SELECT (SELECT COUNT(*) FROM way_region_attribution) AS plain, '
        '(SELECT COUNT(*) FROM whole_way_attributions) AS compact, '
        '(SELECT COUNT(*) FROM way_region_signatures) AS signatures',
      )
      .getSingle();
  return (
    plain: row.read<int>('plain'),
    compact: row.read<int>('compact'),
    signatures: row.read<int>('signatures'),
  );
}

void main() {
  late AppDatabase db;
  late WayRegionAttributionDao dao;

  setUp(() {
    db = AppDatabase(NativeDatabase.memory());
    dao = WayRegionAttributionDao(db);
  });
  tearDown(() => db.close());

  test(
    'getAllRows returns exactly the written rows (whole + boundary)',
    () async {
      final written = [
        ..._wholeWay(1, 123.456789012345),
        ..._wholeWay(2, 0.1 + 0.2), // a non-representable double, kept exactly
        ..._boundaryWay(3),
      ];

      await dao.upsertBatch(written);

      expect(_canonical(await dao.getAllRows()), _canonicalCompanions(written));
      expect(await dao.getAttributedWayIds(), {1, 2, 3});
    },
  );

  test('whole ways are stored as one row each and share signatures', () async {
    await dao.upsertBatch([..._wholeWay(1, 10), ..._wholeWay(2, 20)]);
    await dao.upsertBatch(_boundaryWay(3));

    final counts = await _counts(db);
    expect(counts.compact, 2);
    expect(counts.signatures, 1, reason: 'same Ortsteil → one signature');
    expect(counts.plain, 3, reason: 'boundary way keeps its rows');
  });

  test('isWholeWay only accepts losslessly expandable ways', () {
    AttributionRowValues values(String region, double start, double end) => (
      wayId: 1,
      regionId: region,
      adminLevel: 8,
      rangeStartM: start,
      rangeEndM: end,
    );
    expect(WayRegionAttributionDao.isWholeWay([values('1', 0, 5)]), isTrue);
    expect(
      WayRegionAttributionDao.isWholeWay([
        values('1', 0, 5),
        values('2', 0, 5),
      ]),
      isTrue,
    );
    expect(WayRegionAttributionDao.isWholeWay([]), isFalse);
    expect(
      WayRegionAttributionDao.isWholeWay([values('1', 1, 5)]),
      isFalse,
      reason: 'starts after the first node',
    );
    expect(
      // The negative-zero double is the point of this case.
      // ignore: prefer_int_literals
      WayRegionAttributionDao.isWholeWay([values('1', -0.0, 5)]),
      isFalse,
      reason: '-0.0 would not round-trip bit-exactly',
    );
    expect(
      WayRegionAttributionDao.isWholeWay([
        values('1', 0, 5),
        values('2', 0, 6),
      ]),
      isFalse,
      reason: 'different lengths per region',
    );
    expect(
      WayRegionAttributionDao.isWholeWay([
        values('1', 0, 5),
        values('1', 0, 5),
      ]),
      isFalse,
      reason: 'duplicate region',
    );
    expect(
      WayRegionAttributionDao.isWholeWay([values('1;2', 0, 5)]),
      isFalse,
      reason: 'separator in the region id',
    );
  });

  test('signature encoding round-trips and is order-independent', () {
    final rows = [
      for (final (region, level) in [('9', 10), ('4', 4), ('62', 6)])
        (
          wayId: 1,
          regionId: region,
          adminLevel: level,
          rangeStartM: 0.0,
          rangeEndM: 1.0,
        ),
    ];
    final text = WayRegionAttributionDao.signatureOf(rows);
    expect(text, '4:4;6:62;10:9');
    expect(WayRegionAttributionDao.signatureOf(rows.reversed.toList()), text);
    expect(WayRegionAttributionDao.parseSignature(text), [
      (regionId: '4', adminLevel: 4),
      (regionId: '62', adminLevel: 6),
      (regionId: '9', adminLevel: 10),
    ]);
  });

  test(
    'compactStoredWholeWays moves legacy plain rows losslessly, chunked',
    () async {
      // Simulate pre-v15 data: every row in the plain table.
      final legacy = [
        for (var wayId = 1; wayId <= 5; wayId++)
          ..._wholeWay(wayId, wayId * 7.5),
        ..._boundaryWay(6),
      ];
      await db.batch((b) => b.insertAll(db.wayRegionAttribution, legacy));
      final before = _canonical(await dao.getAllRows());

      expect(await dao.compactStoredWholeWays(maxWays: 2), 2);
      expect(_canonical(await dao.getAllRows()), before, reason: 'mid-pass');
      expect(await dao.compactStoredWholeWays(maxWays: 2), 2);
      expect(await dao.compactStoredWholeWays(maxWays: 2), 1);
      expect(await dao.compactStoredWholeWays(maxWays: 2), 0);

      expect(_canonical(await dao.getAllRows()), before);
      final counts = await _counts(db);
      expect(counts.compact, 5);
      expect(counts.plain, 3, reason: 'only the boundary way stays plain');
      expect(await dao.getAttributedWayIds(), {1, 2, 3, 4, 5, 6});
    },
  );

  test('deleteByWayIds and deleteAll clear both storages', () async {
    await dao.upsertBatch([..._wholeWay(1, 10), ..._boundaryWay(2)]);
    await dao.upsertBatch(_wholeWay(3, 30));

    expect(await dao.deleteByWayIds([1, 2]), 1 + 3);
    expect(await dao.getAttributedWayIds(), {3});

    await dao.deleteAll();
    expect(await dao.getAllRows(), isEmpty);
    expect((await _counts(db)).signatures, 0);
  });

  test(
    'behaves exactly like the former single insert-or-replace table '
    '(randomised against a reference model, with compaction in between)',
    () async {
      final random = Random(20261213);
      const regions = [
        ('62428', 4),
        ('62466', 6),
        ('1021111', 8),
        ('1022222', 8),
      ];
      const starts = [0.0, 0.0, 0.0, 12.5, 40.25];
      for (var round = 0; round < 300; round++) {
        await dao.deleteAll();
        await db.customStatement('DELETE FROM way_region_attribution');
        // Reference: the old table, keyed by its primary key.
        final reference = <(int, String, double), String>{};
        for (var step = 0; step < 6; step++) {
          if (random.nextInt(5) == 0) {
            final wayIds = [for (var i = 0; i < 2; i++) 1 + random.nextInt(4)];
            await dao.deleteByWayIds(wayIds);
            reference.removeWhere((key, _) => wayIds.contains(key.$1));
            continue;
          }
          final batch = <WayRegionAttributionCompanion>[];
          for (var i = 0; i < 1 + random.nextInt(6); i++) {
            final wayId = 1 + random.nextInt(4);
            final (region, level) = regions[random.nextInt(regions.length)];
            final start = starts[random.nextInt(starts.length)];
            final end = [50.0, 100.5, 0.1 + 0.2][random.nextInt(3)];
            batch.add(_row(wayId, region, level, start, end));
          }
          await dao.upsertBatch(batch);
          for (final row in batch) {
            reference[(
              row.wayId.value,
              row.regionId.value,
              row.rangeStartM.value,
            )] = _canonicalCompanions([
              row,
            ]).single;
          }
          if (random.nextBool()) await dao.compactStoredWholeWays();
        }
        expect(
          _canonical(await dao.getAllRows()),
          reference.values.toList()..sort(),
          reason: 'round $round',
        );
        expect(
          await dao.getAttributedWayIds(),
          {for (final key in reference.keys) key.$1},
          reason: 'round $round',
        );
      }
    },
  );

  test(
    'a later batch adding a boundary stretch keeps the earlier rows',
    () async {
      await dao.upsertBatch([_row(1, '10', 10, 0, 600)]);
      await dao.upsertBatch([_row(1, '20', 10, 600, 1000)]);
      expect(
        _canonical(await dao.getAllRows()),
        _canonicalCompanions([
          _row(1, '10', 10, 0, 600),
          _row(1, '20', 10, 600, 1000),
        ]),
      );
    },
  );
}
