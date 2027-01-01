// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:simcrux/features/dashboard/providers/dashboard_providers.dart';
import 'package:simcrux/features/dashboard/providers/filter_presets_provider.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

/// The chip label of [preset]: a built-in's comes from the localizations by
/// its stable id, a user preset shows the name its user gave it.
String presetLabel(L10N l10n, FilterPreset preset) => switch (preset.id) {
  kFailuresPresetId => l10n.dashboardFilterPresetFailures,
  kPassingPresetId => l10n.dashboardFilterPresetPassing,
  _ => preset.name ?? preset.id,
};

/// Row of filter preset chips above the dashboard filter bar.
///
/// Renders the presets from [filterPresetsProvider] (the built-in Failures
/// and Passing, labelled from the localizations) and applies one on tap; the
/// chip matching the current filter is selected. There is no way to save a
/// preset from here.
class DashboardFilterPresetsBar extends ConsumerWidget {
  /// Creates a [DashboardFilterPresetsBar].
  const DashboardFilterPresetsBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = L10N.of(context);
    final presets = ref.watch(filterPresetsProvider);
    final activeFilter = ref.watch(dashboardFilterProvider);
    final notifier = ref.read(dashboardFilterProvider.notifier);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          for (final preset in presets)
            CruxChip.selectable(
              label: presetLabel(l10n, preset),
              selected: preset.filter == activeFilter,
              onSelected: (_) => notifier.setAll(preset.filter),
            ),
        ],
      ),
    );
  }
}
