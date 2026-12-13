// Phase 4 rescope Wave 2 (Plan 04-13):
// Pure-function Overpass QL query builder.
//
// The result is passed to `OverpassClient.fetchWaysInBbox` (04-13 Task 2)
// which POSTs it as `application/x-www-form-urlencoded` under the `data`
// form key.
//
// Server-side filtering (2026-12-13): only the Kfz allowlist
// (`kfzHighwayClasses`) is requested — one `way[highway=<class>]` statement
// per class in a union. The parser drops every other class anyway, so the
// result is identical while the body shrinks to ~1/3 (Frankfurt-West tile:
// 5.6 → 1.9 MB). Measured: no slower server-side than `way[highway]` (a
// regex filter was), so the union form is used.

import 'package:auto_explore/features/matching/domain/way_candidate.dart';

/// Builds Overpass QL bodies for bbox highway fetches.
///
/// Idempotent, stateless, allocation-cheap — hold as `const` at call sites.
class OverpassQueryBuilder {
  const OverpassQueryBuilder();

  /// Builds a QL body that fetches every way carrying a `highway=` tag
  /// intersecting the given bbox, with full geometry inlined and results
  /// sorted quadtree-style (`qt`) for tile-friendly ordering.
  ///
  /// Overpass bbox coordinate order is `(south, west, north, east)` — this
  /// method takes the corresponding named args to keep call sites obvious.
  ///
  /// [timeoutSeconds] maps to the QL `[timeout:X]` directive; the client-side
  /// HTTP timeout is separately configured on `OverpassClient` and should be
  /// slightly larger than this value.
  String buildBboxHighwayQuery({
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    int timeoutSeconds = 25,
  }) {
    // Multi-line output is deliberate — makes probe curl one-liners readable
    // when the URL-decoded body lands in a logfile or a bug report.
    final bbox = '($minLat,$minLon,$maxLat,$maxLon)';
    final buffer = StringBuffer('[out:json][timeout:$timeoutSeconds];\n(\n');
    for (final highwayClass in kfzHighwayClasses) {
      buffer.write('  way[highway=$highwayClass]$bbox;\n');
    }
    buffer.write(');\nout geom qt;');
    return buffer.toString();
  }

  /// Builds a QL body that returns ONLY the total length in meters of all
  /// `highway=` ways inside [regionAreaId], clipped to the given bbox cell.
  ///
  /// Used by `RegionTotalLengthService` to compute a region's real total road
  /// length tile-by-tile without transferring any geometry: the server sums
  /// `length()` and returns a single `stat` element. Tiling by bbox keeps each
  /// query small enough to avoid the Overpass 2 GB per-query memory ceiling
  /// (a whole-Bundesland area query OOMs server-side — validated 2026-07-13).
  ///
  /// [regionAreaId] is the Overpass *area* id: `3600000000 + osmRelationId`.
  /// Bbox order is `(south, west, north, east)`.
  String buildRegionLengthInBboxQuery({
    required int regionAreaId,
    required double minLat,
    required double minLon,
    required double maxLat,
    required double maxLon,
    int timeoutSeconds = 180,
  }) {
    return '[out:json][timeout:$timeoutSeconds];\n'
        'way[highway](area:$regionAreaId)'
        '($minLat,$minLon,$maxLat,$maxLon);\n'
        'make stat total_m=sum(length());\n'
        'out;';
  }
}
