import 'package:auto_explore/features/vehicles/domain/stats_range.dart';
import 'package:auto_explore/features/vehicles/presentation/providers/vehicle_stats_providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 12 Monate / 24 Monate / Gesamt — shared by both analysis pages.
class StatsRangeSwitcher extends ConsumerWidget {
  const StatsRangeSwitcher({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final selectedRange = ref.watch(statsRangeProvider);
    return SizedBox(
      width: double.infinity,
      child: SegmentedButton<StatsRange>(
        key: const Key('stats-range-switcher'),
        showSelectedIcon: false,
        segments: [
          for (final range in StatsRange.values)
            ButtonSegment(
              value: range,
              label: Text(range.label, key: Key('stats-range-${range.name}')),
            ),
        ],
        selected: {selectedRange},
        onSelectionChanged: (selection) =>
            ref.read(statsRangeProvider.notifier).selectedRange =
                selection.single,
      ),
    );
  }
}
