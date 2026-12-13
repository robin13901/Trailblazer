// Tests for the tile-cache compaction (storage trick 3): the compacted body
// must parse to exactly the same WayCandidates as the original.

import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:auto_explore/features/matching/data/overpass_payload_compactor.dart';
import 'package:auto_explore/features/matching/data/overpass_response_parser.dart';
import 'package:auto_explore/features/matching/domain/way_candidate.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, Object?> _way(
  int id,
  String highway, {
  Map<String, Object?> extraTags = const {},
  bool withNodes = true,
}) => {
  'type': 'way',
  'id': id,
  'bounds': {'minlat': 50.0, 'minlon': 8.0, 'maxlat': 50.1, 'maxlon': 8.1},
  if (withNodes) 'nodes': [id * 10, id * 10 + 1],
  'geometry': [
    {'lat': 50.0 + id * 1e-4, 'lon': 8.0},
    {'lat': 50.0 + id * 1e-4, 'lon': 8.0001},
  ],
  'tags': {'highway': highway, ...extraTags},
};

String _envelope(List<Object?> elements) => jsonEncode({
  'version': 0.6,
  'generator': 'Overpass API 0.7.62',
  'osm3s': {'timestamp_osm_base': '2026-12-13T00:00:00Z', 'copyright': 'ODbL'},
  'elements': elements,
});

/// Comparable projection of everything a WayCandidate carries.
List<Object?> _signature(List<WayCandidate> ways) => [
  for (final way in ways)
    [
      way.wayId,
      way.highwayClass,
      way.name,
      way.ref,
      way.oneway,
      way.maxspeedKmh,
      way.nodeIds,
      [
        for (final point in way.geometry) [point.latitude, point.longitude],
      ],
    ],
];

void main() {
  const parser = OverpassResponseParser();

  final original = _envelope([
    _way(
      1,
      'residential',
      extraTags: {
        'name': 'Hauptstraße',
        'maxspeed': '30',
        'surface': 'asphalt',
        'sidewalk:both:surface': 'paving_stones',
        'lit': 'yes',
      },
    ),
    _way(2, 'motorway', extraTags: {'ref': 'A 3', 'oneway': 'no'}),
    _way(3, 'trunk_link', withNodes: false),
    _way(4, 'footway', extraTags: {'name': 'Weg'}),
    _way(5, 'service'),
    _way(6, 'cycleway'),
    {'type': 'node', 'id': 99, 'lat': 50.0, 'lon': 8.0},
    {'type': 'way', 'id': 7, 'geometry': <Object?>[]}, // no tags
  ]);

  test('parser output is identical before and after compaction', () {
    final compacted = compactOverpassBody(original);
    expect(
      _signature(parser.parseWays(compacted)),
      _signature(parser.parseWays(original)),
    );
    expect(parser.parseWays(compacted), hasLength(3));
  });

  test('drops non-Kfz ways, nodes, bounds, osm3s and unused tags', () {
    final compacted =
        jsonDecode(compactOverpassBody(original)) as Map<String, dynamic>;
    expect(
      compacted.keys,
      unorderedEquals(['version', 'generator', 'elements']),
    );
    final elements = (compacted['elements'] as List)
        .cast<Map<String, dynamic>>();
    expect(elements.map((element) => element['id']), [1, 2, 3]);
    expect(elements.first.containsKey('bounds'), isFalse);
    expect(elements.first['tags'], {
      'highway': 'residential',
      'name': 'Hauptstraße',
      'maxspeed': '30',
    });
    expect(
      elements[2].containsKey('nodes'),
      isFalse,
      reason: 'absent nodes stay absent (parser treats both the same)',
    );
    expect(compactOverpassBody(original).length, lessThan(original.length));
  });

  test('every tag the parser reads is kept', () {
    expect(kCachedWayTags, {'highway', 'name', 'ref', 'oneway', 'maxspeed'});
  });

  test('non-envelope bodies are returned unchanged', () {
    for (final body in ['not json', '[]', '{"remark":"x"}', '']) {
      expect(compactOverpassBody(body), body);
    }
  });

  test('compaction is idempotent', () {
    final once = compactOverpassBody(original);
    expect(compactOverpassBody(once), once);
  });

  test('gzip variant round-trips and shrinks the payload', () {
    final payload = Uint8List.fromList(gzip.encode(utf8.encode(original)));
    final compacted = compactGzippedOverpassBody(payload);
    expect(compacted.length, lessThan(payload.length));
    expect(
      _signature(parser.parseWays(utf8.decode(gzip.decode(compacted)))),
      _signature(parser.parseWays(original)),
    );
  });
}
