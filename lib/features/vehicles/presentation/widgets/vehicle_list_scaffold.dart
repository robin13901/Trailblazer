import 'package:auto_explore/core/theme/frosted_app_bar_background.dart';
import 'package:flutter/material.dart';

/// Shared scaffold for the vehicle feature screens: the frosted app bar of the
/// settings screen, the body scrolling beneath it, and an optional add FAB.
class VehicleListScaffold extends StatelessWidget {
  const VehicleListScaffold({
    required this.title,
    required this.body,
    this.subtitle,
    this.onAdd,
    this.addTooltip,
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget body;

  /// Null hides the add button (e.g. archived / no vehicle).
  final VoidCallback? onAdd;
  final String? addTooltip;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        flexibleSpace: const FrostedAppBarBackground(),
        title: subtitle == null
            ? Text(title)
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title),
                  Text(subtitle!, style: textTheme.bodySmall),
                ],
              ),
      ),
      floatingActionButton: onAdd == null
          ? null
          : FloatingActionButton(
              key: const Key('vehicle-feature-add'),
              tooltip: addTooltip,
              onPressed: onAdd,
              child: const Icon(Icons.add),
            ),
      body: body,
    );
  }
}

/// Top padding for a list that scrolls under the frosted app bar.
EdgeInsets listPaddingBelowAppBar(BuildContext context) => EdgeInsets.only(
  top: MediaQuery.paddingOf(context).top + kToolbarHeight + 8,
  bottom: 96,
);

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
