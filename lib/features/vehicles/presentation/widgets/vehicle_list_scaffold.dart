import 'package:auto_explore/core/theme/frosted_app_bar_background.dart';
import 'package:auto_explore/features/map/presentation/widgets/glass_action_button.dart';
import 'package:flutter/material.dart';

/// Horizontal inset of the bottom chrome row (matches `_chromeGap` in
/// map_screen.dart).
const double kBottomChromeSideInset = 12;

/// Bottom inset of the bottom chrome row: half of (safe-area bottom + 4 dp),
/// exactly as `MapScreen` positions the nav pill / FAB row.
double bottomChromeRowInset(BuildContext context) =>
    (MediaQuery.viewPaddingOf(context).bottom + 4) / 2;

/// Shared scaffold for the vehicle feature screens: the frosted app bar of the
/// settings screen, the body scrolling beneath it, and an optional add FAB.
class VehicleListScaffold extends StatelessWidget {
  const VehicleListScaffold({
    required this.title,
    required this.body,
    this.subtitle,
    this.onAdd,
    this.addTooltip,
    this.onStats,
    this.actions,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget body;

  /// Null hides the add button (e.g. archived / no vehicle).
  final VoidCallback? onAdd;
  final String? addTooltip;

  /// Opens the analysis page; null hides the stats button (bottom-left).
  final VoidCallback? onStats;

  /// App-bar actions (top-right), e.g. the interpolation toggle.
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        flexibleSpace: const FrostedAppBarBackground(),
        // Title + vehicle-name subtitle centred on every platform (Android
        // defaults to left-aligned).
        centerTitle: true,
        actions: actions,
        title: subtitle == null
            ? Text(title)
            : Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title),
                  Text(subtitle!, style: textTheme.bodySmall),
                ],
              ),
      ),
      // The add button is the same round glass button as the stats buttons on
      // the Trips / Regions tabs, in the same bottom-right slot (12 dp from the
      // edge, bottom inset like the map chrome row). The analysis button
      // mirrors it bottom-left.
      body: Stack(
        children: [
          Positioned.fill(child: body),
          if (onStats != null)
            Positioned(
              left: kBottomChromeSideInset,
              bottom: bottomChromeRowInset(context),
              child: GlassActionButton(
                key: const Key('vehicle-feature-stats'),
                icon: Icons.bar_chart,
                label: 'Analyse',
                onTap: onStats,
              ),
            ),
          if (onAdd != null)
            Positioned(
              right: kBottomChromeSideInset,
              bottom: bottomChromeRowInset(context),
              child: GlassActionButton(
                key: const Key('vehicle-feature-add'),
                icon: Icons.add,
                label: addTooltip ?? 'Hinzufügen',
                onTap: onAdd,
              ),
            ),
        ],
      ),
    );
  }
}

/// Top padding for a list that scrolls under the frosted app bar.
EdgeInsets listPaddingBelowAppBar(BuildContext context) => EdgeInsets.only(
  top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
  bottom: 96,
);

/// List padding of the analysis pages: below the frosted app bar, 16 dp at
/// the sides.
EdgeInsets statsPagePadding(BuildContext context) =>
    listPaddingBelowAppBar(context).copyWith(left: 16, right: 16);

/// Centered placeholder for empty lists.
class EmptyListHint extends StatelessWidget {
  const EmptyListHint({required this.icon, required this.message, super.key});

  final IconData icon;
  final String message;

  @override
  Widget build(BuildContext context) {
    final color = Theme.of(
      context,
    ).colorScheme.onSurface.withValues(alpha: 0.6);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: color),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: TextStyle(color: color),
            ),
          ],
        ),
      ),
    );
  }
}

/// Confirmation before deleting a single entry. Returns true on confirm.
Future<bool> confirmEntryDelete(BuildContext context, String what) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text('$what löschen?'),
      content: const Text('Das kann nicht rückgängig gemacht werden.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('Abbrechen'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('Löschen'),
        ),
      ],
    ),
  );
  return confirmed ?? false;
}
