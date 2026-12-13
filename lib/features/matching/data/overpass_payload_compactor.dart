// 2026-12-13 (storage trick 3): shrink Overpass tile bodies to exactly what
// `OverpassResponseParser` reads before they are cached. Measured on a real
// 132-tile cache: 49.6 MB → ~10 MB gzipped, parser output unchanged.

import 'dart:convert';
import 'dart:io' show gzip;
import 'dart:typed_data';

import 'package:auto_explore/features/matching/domain/way_candidate.dart';

/// The only way tags `OverpassResponseParser` reads. Every other tag
/// (surface, lit, sidewalk:*, cycleway:*, …) is dropped from the cache.
const Set<String> kCachedWayTags = {
  'highway',
  'name',
  'ref',
  'oneway',
  'maxspeed',
};

/// Returns [rawJson] reduced to Kfz ways ([kfzHighwayClasses]) carrying only
/// `type`, `id`, `nodes`, `geometry` and the [kCachedWayTags]. Non-way
/// elements, non-Kfz ways, per-way `bounds` and the envelope's `osm3s`
/// metadata are dropped. A body that is not an Overpass JSON envelope is
/// returned unchanged, so a compaction can never corrupt data it does not
/// understand.
String compactOverpassBody(String rawJson) {
  final Object? decoded;
  try {
    decoded = jsonDecode(rawJson);
  } on FormatException {
    return rawJson;
  }
  if (decoded is! Map<String, dynamic>) return rawJson;
  final elements = decoded['elements'];
  if (elements is! List) return rawJson;

  final keptElements = <Map<String, Object?>>[];
  for (final element in elements) {
    if (element is! Map<String, dynamic>) continue;
    if (element['type'] != 'way') continue;
    final tags = element['tags'];
    if (tags is! Map<String, dynamic>) continue;
    final highwayClass = tags['highway'];
    if (highwayClass is! String || !kfzHighwayClasses.contains(highwayClass)) {
      continue;
    }
    keptElements.add({
      'type': 'way',
      'id': element['id'],
      if (element.containsKey('nodes')) 'nodes': element['nodes'],
      'geometry': element['geometry'],
      'tags': {
        for (final entry in tags.entries)
          if (kCachedWayTags.contains(entry.key)) entry.key: entry.value,
      },
    });
  }
  return jsonEncode({
    'version': decoded['version'] ?? 0.6,
    'generator': decoded['generator'] ?? 'Trailblazer',
    'elements': keptElements,
  });
}

/// Gzip-in / gzip-out variant of [compactOverpassBody] for re-encoding rows
/// that are already cached. Pure function — safe to run in `Isolate.run`.
Uint8List compactGzippedOverpassBody(Uint8List payloadGzip) {
  final rawJson = utf8.decode(gzip.decode(payloadGzip));
  final compacted = compactOverpassBody(rawJson);
  return Uint8List.fromList(gzip.encode(utf8.encode(compacted)));
}
