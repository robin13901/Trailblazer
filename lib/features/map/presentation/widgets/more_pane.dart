import 'dart:async';

import 'package:auto_explore/features/map/presentation/widgets/glass_circle.dart';
import 'package:auto_explore/features/map/presentation/widgets/glass_pill.dart';
import 'package:flutter/material.dart';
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
/// the trip FAB on the right) and opens the [MorePane].
class MoreButton extends StatelessWidget {
  const MoreButton({
    required this.size,
    required this.paneBottomOffset,
    required this.paneLeftOffset,
    this.frosted = false,
    super.key,
  });

  /// Diameter — the same as the trip FAB.
  final double size;

  /// Distance from the screen bottom to the pane's bottom edge (just above
  /// the button row).
  final double paneBottomOffset;

  /// Left edge of the pane (aligned with the button).
  final double paneLeftOffset;

  /// Blur + stronger tint over scrolling lists; never over the map.
  final bool frosted;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Mehr',
      button: true,
      child: GestureDetector(
        key: const Key('more-button'),
        onTap: () => showMorePane(
          context,
          bottomOffset: paneBottomOffset,
          leftOffset: paneLeftOffset,
          frosted: frosted,
        ),
        child: GlassCircle(
          size: size,
          frosted: frosted,
          child: Icon(
            Icons.more_horiz,
            color: Theme.of(context).colorScheme.onSurface,
          ),
        ),
      ),
    );
  }
}

/// Opens the More pane anchored bottom-left above the More button. Tapping
/// outside closes it; tapping a destination closes it and pushes the route.
Future<void> showMorePane(
  BuildContext context, {
  required double bottomOffset,
  required double leftOffset,
  bool frosted = false,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Schließen',
    barrierColor: Colors.black.withValues(alpha: 0.12),
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (dialogContext, _, _) => MorePane(
      bottomOffset: bottomOffset,
      leftOffset: leftOffset,
      frosted: frosted,
      onSelected: (destination) {
        Navigator.of(dialogContext).pop();
        unawaited(context.push(destination.route));
      },
    ),
    transitionBuilder: (_, animation, _, child) => FadeTransition(
      opacity: animation,
      child: ScaleTransition(
        alignment: Alignment.bottomLeft,
        scale: Tween<double>(begin: 0.92, end: 1).animate(
          CurvedAnimation(parent: animation, curve: Curves.easeOutCubic),
        ),
        child: child,
      ),
    ),
  );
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
    super.key,
  });

  final double bottomOffset;
  final double leftOffset;
  final ValueChanged<MorePaneDestination> onSelected;
  final List<MorePaneDestination> destinations;
  final bool frosted;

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
                          Icon(destination.icon, color: colorScheme.primary),
                          const SizedBox(height: 6),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              destination.label,
                              maxLines: 1,
                              style: Theme.of(context).textTheme.labelMedium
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
      ],
    );
  }
}
