// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_keybindings/crux_keybindings.dart'
    show formatShortcutLabel;
import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:simcrux/core/shortcuts/shortcut_bindings_provider.dart';
import 'package:simcrux/core/shortcuts/simcrux_action.dart';
import 'package:simcrux/features/workspace/providers/workspace_provider.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

/// Key of the split button in a pane's tab bar. Shared with WaveCrux and
/// NetCrux so a cross-product test finds it the same way.
const Key kTabBarSplitPaneRightButtonKey = ValueKey<String>(
  'tabBarSplitPaneRightButton',
);

/// What follows the "+" slot of every pane's tab bar (supplied through
/// `PaneHost.paneTrailingActionsBuilder`): the split-pane-right button.
///
/// The button is the tab bar's face of the Split Pane Right action, the one
/// the menu and the command palette offer: same label, the user's live
/// shortcut in the tooltip, and the same rule for when it applies
/// (`Workspace.canSplitPaneRight`: one pane and at least two tabs in it, so no
/// pane is ever left empty). It is absent rather than disabled when the rule
/// fails, as in WaveCrux, so a split workspace's panes carry no dead control.
class PaneTrailingActions extends ConsumerWidget {
  /// Creates the trailing actions.
  const PaneTrailingActions({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canSplit = ref.watch(
      workspaceProvider.select((ws) => ws.value?.canSplitPaneRight),
    );
    if (!(canSplit ?? false)) return const SizedBox.shrink();
    final label = L10N.of(context).actionSplitPaneRight;
    final shortcut = formatShortcutLabel(
      ref.watch(shortcutBindingsProvider)[SimcruxAction.splitPaneRight],
    );
    return CruxIconButton(
      key: kTabBarSplitPaneRightButtonKey,
      icon: const Icon(Icons.vertical_split),
      iconSize: 16,
      tooltip: shortcut.isEmpty ? label : '$label  ($shortcut)',
      onPressed: () =>
          unawaited(ref.read(workspaceProvider.notifier).splitPaneRight()),
    );
  }
}
