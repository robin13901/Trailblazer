// Trailblazer 2026-12-11:
// morePaneOpenProvider — true while the More pane (Fahrzeuge / Tanken /
// Kilometer) is open. MapScreen watches it to hide the floating bottom chrome,
// freeze the map and layer the pane + dismiss barrier on top. Lives in a
// provider (not a dialog route) so the pane survives pushing a destination:
// coming back via back button / swipe shows the pane still open.

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the More pane is currently open.
class MorePaneOpenNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// Opens the pane.
  void open() => state = true;

  /// Closes the pane.
  void close() => state = false;
}

final morePaneOpenProvider = NotifierProvider<MorePaneOpenNotifier, bool>(
  MorePaneOpenNotifier.new,
);
