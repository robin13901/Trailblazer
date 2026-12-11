import 'dart:async';

import 'package:auto_explore/features/map/presentation/providers/more_pane_open_provider.dart';
import 'package:auto_explore/features/map/presentation/widgets/glass_action_button.dart';
import 'package:auto_explore/features/map/presentation/widgets/glass_pill.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

/// One destination in the More pane.
@immutable
class MorePaneDestination {
  const MorePaneDestination({
    required this.label,
    required this.icon,
    required this.route,
  });

  final String label;
  final IconData icon;

  /// go_router location pushed on tap (a top-level route above the shell).
  final String route;
}

/// The More pane's destinations (OdoStat merge, 2026-12-10). Analyse and
/// Vergleich will be appended here later.
const List<MorePaneDestination> kMorePaneDestinations = [
  MorePaneDestination(
    label: 'Fahrzeuge',
    icon: Icons.directions_car_outlined,
    route: '/vehicles',
  ),
  MorePaneDestination(
    label: 'Tanken',
    icon: Icons.local_gas_station_outlined,
    route: '/refuels',
  ),
  MorePaneDestination(
    label: 'Kilometer',
    icon: Icons.speed_outlined,
    route: '/odometer',
  ),
];

/// Round glass "more" button that sits left of the bottom nav pill (mirroring
/// the trip FAB on the right) and opens the More pane via
/// [morePaneOpenProvider]; `MapScreen` then layers a [MorePaneLayer] on top.
class MoreButton extends ConsumerWidget {
  const MoreButton({required this.size, this.frosted = false, super.key});

  /// Diameter — the same as the trip FAB.
  final double size;

  /// Blur + stronger tint over scrolling lists; never over the map.
  final bool frosted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GlassActionButton(
      key: const Key('more-button'),
      icon: Icons.more_horiz,
      label: 'Mehr',
      frosted: frosted,
      onTap: () => ref.read(morePaneOpenProvider.notifier).open(),
    );
  }
}

/// Full-screen layer shown while the More pane is open (XFin-style,
/// 2026-12-11): a light dim barrier plus the [MorePane] anchored flush where
/// the More button sits (pane bottom-left == button bottom-left).
///
/// - Tapping anywhere outside the pane closes it (the first tap ONLY closes —
///   the map beneath is frozen by `MapScreen` while the pane is open).
/// - Selecting a destination pushes its route WITHOUT closing, so coming back
///   (back button / iOS edge swipe) shows the origin tab with the pane still
///   open.
/// - Fades + scales in from the bottom-left once on mount; returning from a
///   pushed destination does not replay it (the layer stays mounted beneath).
class MorePaneLayer extends ConsumerWidget {
  const MorePaneLayer({
    required this.bottomOffset,
    required this.leftOffset,
    this.frosted = false,
    super.key,
  });

  /// Distance from the screen bottom to the pane's bottom edge (= the More
  /// button's bottom edge).
  final double bottomOffset;

  /// Left edge of the pane (= the More button's left edge).
  final double leftOffset;

  /// Blur + stronger tint over scrolling lists; never over the map.
  final bool frosted;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            key: const Key('more-pane-barrier'),
            behavior: HitTestBehavior.opaque,
            onTap: () => ref.read(morePaneOpenProvider.notifier).close(),
            child: ColoredBox(color: Colors.black.withValues(alpha: 0.12)),
          ),
        ),
        Positioned.fill(
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            builder: (context, progress, _) => MorePane(
              bottomOffset: bottomOffset,
              leftOffset: leftOffset,
              frosted: frosted,
              appearProgress: progress,
              onSelected: (destination) =>
                  unawaited(context.push(destination.route)),
            ),
          ),
        ),
      ],
    );
  }
}

/// The pane itself: a tinted glass card with a grid of destinations (icon
/// over label), like XFin's More pane but in Trailblazer's glass style.
class MorePane extends StatelessWidget {
  const MorePane({
    required this.bottomOffset,
    required this.leftOffset,
    required this.onSelected,
    this.destinations = kMorePaneDestinations,
    this.frosted = false,
    this.appearProgress = 1,
    super.key,
  });

  final double bottomOffset;
  final double leftOffset;
  final ValueChanged<MorePaneDestination> onSelected;
  final List<MorePaneDestination> destinations;
  final bool frosted;

  /// Entrance animation progress, 0 → 1: fades in and scales up from the
  /// pane's bottom-left corner (where the More button sits).
  final double appearProgress;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final paneWidth = (screenWidth * 0.62).clamp(220.0, 320.0);
    return Stack(
      children: [
        Positioned(
          left: leftOffset,
          bottom: bottomOffset,
          width: paneWidth,
          child: Opacity(
            opacity: appearProgress.clamp(0.0, 1.0),
            child: Transform.scale(
              alignment: Alignment.bottomLeft,
              scale: 0.92 + 0.08 * appearProgress,
              // Swallows taps on the pane's own background (gaps between /
              // around the tiles) so they don't fall through to the dismiss
              // barrier — a transparency Material doesn't absorb hits.
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: () {},
                child: Material(
                  type: MaterialType.transparency,
                  child: GlassPill(
                    key: const Key('more-pane'),
                    frosted: frosted,
                    borderRadius: 28,
                    padding: const EdgeInsets.all(8),
                    child: GridView.count(
                      shrinkWrap: true,
                      crossAxisCount: 3,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        for (final destination in destinations)
                          InkWell(
                            key: Key('more-pane-${destination.route}'),
                            borderRadius: BorderRadius.circular(16),
                            onTap: () => onSelected(destination),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  destination.icon,
                                  color: colorScheme.primary,
                                ),
                                const SizedBox(height: 6),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Text(
                                    destination.label,
                                    maxLines: 1,
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelMedium
                                        ?.copyWith(fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
