// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Whether the bottom dock is maximized: it takes the window's height down to
/// the center region's floor, and its stored size is only where restoring
/// returns to.
///
/// The dock's maximize button toggles it; a drag on the dock's divider, or
/// collapsing the dock, clears it, since either is the user choosing a real
/// size again. Root-scoped like `panelLayoutProvider`, and deliberately not
/// persisted: a relaunch opens at the stored size.
final NotifierProvider<BottomDockMaximizedNotifier, bool>
bottomDockMaximizedProvider =
    NotifierProvider<BottomDockMaximizedNotifier, bool>(
      BottomDockMaximizedNotifier.new,
    );

/// Notifier backing [bottomDockMaximizedProvider].
class BottomDockMaximizedNotifier extends Notifier<bool> {
  @override
  bool build() => false;

  /// Maximizes the dock, or restores it.
  void toggle() => state = !state;

  /// Restores the dock to its stored size.
  void clear() => state = false;
}
