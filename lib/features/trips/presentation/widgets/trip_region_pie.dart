// Trailblazer trips — TripRegionPie: a minimalist donut chart of a single
// trip's driven kilometers split across the admin regions it passed through
// (finest admin level only; see TripRegionBreakdown).
//
// Rendered with a CustomPainter (no chart dependency) so the look is fully
// theme-driven. The palette is derived from the Material color scheme's primary
// hue — an analogous sweep rather than a loud rainbow — so it reads as one
// family and stays legible in light and dark. A legend below the donut lists
// each region with its km + share; each legend row and the donut as a whole
// carry Semantics labels for screen readers.

import 'package:auto_explore/features/regions/domain/region_coverage.dart'
    show formatPercent, oneDecimalDe;
import 'package:auto_explore/features/trips/domain/trip_region_breakdown.dart';
import 'package:flutter/material.dart';

/// Max distinct segments before the remainder is folded into a single
/// "Weitere" (others) slice, so a trip crossing many tiny Ortsteile stays
/// readable on a phone.
const int _kMaxSegments = 6;

/// One resolved slice: a label, its value (meters) and its color.
class _Slice {
  const _Slice({required this.label, required this.meters, required this.color});
  final String label;
  final double meters;
  final Color color;
}

class TripRegionPie extends StatelessWidget {
  const TripRegionPie({required this.breakdown, super.key});

  final TripRegionBreakdown breakdown;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final slices = _buildSlices(theme.colorScheme);
    final total = slices.fold<double>(0, (sum, s) => sum + s.meters);
    if (slices.isEmpty || total <= 0) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Center(
          child: Semantics(
            label: _donutSemanticsLabel(slices, total),
            child: SizedBox(
              width: 160,
              height: 160,
              child: CustomPaint(
                painter: _DonutPainter(
                  slices: slices,
                  total: total,
                  trackColor: theme.colorScheme.onSurface.withValues(
                    alpha: 0.06,
                  ),
                ),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        oneDecimalDe(total / 1000.0),
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        'km',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: theme.colorScheme.onSurface.withValues(
                            alpha: 0.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        ...slices.map((s) => _LegendRow(slice: s, total: total)),
      ],
    );
  }

  /// Build the color-assigned slice list, folding the long tail into "Weitere".
  List<_Slice> _buildSlices(ColorScheme scheme) {
    final shares = breakdown.shares.where((s) => s.drivenMeters > 0).toList();
    if (shares.isEmpty) return const [];

    final palette = _palette(scheme, shares.length.clamp(1, _kMaxSegments));
    final out = <_Slice>[];
    final head = shares.length <= _kMaxSegments
        ? shares
        : shares.take(_kMaxSegments - 1).toList();
    for (var i = 0; i < head.length; i++) {
      out.add(
        _Slice(
          label: head[i].name,
          meters: head[i].drivenMeters,
          color: palette[i % palette.length],
        ),
      );
    }
    if (shares.length > _kMaxSegments) {
      final rest = shares.skip(_kMaxSegments - 1);
      final restMeters = rest.fold<double>(0, (sum, s) => sum + s.drivenMeters);
      out.add(
        _Slice(
          label: 'Weitere (${rest.length})',
          meters: restMeters,
          color: scheme.onSurface.withValues(alpha: 0.3),
        ),
      );
    }
    return out;
  }

  /// Analogous palette around the scheme's primary hue: an even spread of
  /// hue/lightness that reads as one family and keeps adjacent slices
  /// distinguishable. Derived from the theme so light/dark stay harmonious.
  List<Color> _palette(ColorScheme scheme, int count) {
    final base = HSLColor.fromColor(scheme.primary);
    final isDark = scheme.brightness == Brightness.dark;
    return List<Color>.generate(count, (i) {
      final t = count == 1 ? 0.0 : i / (count - 1);
      // Sweep hue ±40° around primary and vary lightness so neighbors differ in
      // both channels (helps color-vision-deficient readers).
      final hue = (base.hue - 40 + 80 * t) % 360;
      final lightness = (isDark ? 0.55 : 0.50) + (isDark ? 0.18 : 0.14) * t;
      final saturation = (base.saturation.clamp(0.45, 0.85)) - 0.10 * t;
      return HSLColor.fromAHSL(
        1,
        hue,
        saturation.clamp(0.0, 1.0),
        lightness.clamp(0.0, 1.0),
      ).toColor();
    });
  }

  String _donutSemanticsLabel(List<_Slice> slices, double total) {
    final parts = slices.map((s) {
      final pct = formatPercent(s.meters / total * 100);
      return '${s.label} ${oneDecimalDe(s.meters / 1000)} Kilometer, $pct';
    });
    return 'Kilometer pro Region: ${parts.join('; ')}';
  }
}

/// One legend entry: color swatch + region name + km (share).
class _LegendRow extends StatelessWidget {
  const _LegendRow({required this.slice, required this.total});

  final _Slice slice;
  final double total;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final pct = total > 0 ? slice.meters / total * 100 : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Container(
            width: 12,
            height: 12,
            decoration: BoxDecoration(
              color: slice.color,
              borderRadius: BorderRadius.circular(3),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              slice.label,
              style: theme.textTheme.bodyMedium,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            '${oneDecimalDe(slice.meters / 1000)} km',
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '(${formatPercent(pct)})',
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurface.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );
  }
}

/// Paints the donut: one arc per slice with a thin gap between segments, over a
/// faint full-circle track so a single-slice trip still reads as a ring.
class _DonutPainter extends CustomPainter {
  _DonutPainter({
    required this.slices,
    required this.total,
    required this.trackColor,
  });

  final List<_Slice> slices;
  final double total;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (total <= 0) return;
    final stroke = size.width * 0.16;
    final rect = Offset.zero & size;
    final center = rect.center;
    final radius = (size.width - stroke) / 2;
    final arcRect = Rect.fromCircle(center: center, radius: radius);

    // Faint background track.
    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke
      ..color = trackColor;
    canvas.drawArc(arcRect, 0, 6.283185307179586, false, trackPaint);

    const startAngle = -1.5707963267948966; // -pi/2, start at top (12 o'clock)
    const fullCircle = 6.283185307179586; // 2*pi
    // Small gap between segments (radians) — only when there is more than one.
    final gap = slices.length > 1 ? 0.035 : 0.0;
    var angle = startAngle;
    for (final slice in slices) {
      final sweep = (slice.meters / total) * fullCircle - gap;
      if (sweep <= 0) {
        angle += (slice.meters / total) * fullCircle;
        continue;
      }
      final paint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round
        ..color = slice.color;
      canvas.drawArc(arcRect, angle + gap / 2, sweep, false, paint);
      angle += (slice.meters / total) * fullCircle;
    }
  }

  @override
  bool shouldRepaint(_DonutPainter oldDelegate) =>
      oldDelegate.slices != slices ||
      oldDelegate.total != total ||
      oldDelegate.trackColor != trackColor;
}
