// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/features/dashboard/models/dashboard_filter.dart';

/// The id of the built-in preset that shows failed, timed-out and unknown
/// results. The chip label comes from the localizations, never from a
/// stored name.
const String kFailuresPresetId = 'builtin.failures';

/// The id of the built-in preset that shows passing results.
const String kPassingPresetId = 'builtin.passing';

/// A [DashboardFilter] snapshot, recalled by tapping its chip in the
/// dashboard's preset row.
///
/// A built-in preset has a stable [id] and no [name]: its label is looked up
/// from the localizations by id, so a saved preset list never freezes the
/// English wording. A user preset ([FilterPresetsNotifier.save]) carries the
/// [name] its user typed. Only the two built-in presets exist in the UI
/// today: nothing persists the list and no UI saves a preset.
@immutable
class FilterPreset {
  /// Creates a [FilterPreset].
  const FilterPreset({required this.id, required this.filter, this.name});

  /// Stable identity. Built-ins use the `builtin.` ids above; a user preset's
  /// id is `user.<name>`.
  final String id;

  /// The name a user gave the preset, or null for a built-in, whose label
  /// comes from the localizations.
  final String? name;

  /// Snapshot of the filter state the chip restores.
  final DashboardFilter filter;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FilterPreset &&
          other.id == id &&
          other.name == name &&
          other.filter == filter;

  @override
  int get hashCode => Object.hash(id, name, filter);
}

/// The filter presets the dashboard's chip row shows: the built-in
/// Failures and Passing presets. The row reads this provider; nothing
/// writes it outside tests.
final NotifierProvider<FilterPresetsNotifier, List<FilterPreset>>
filterPresetsProvider =
    NotifierProvider<FilterPresetsNotifier, List<FilterPreset>>(
      FilterPresetsNotifier.new,
    );

/// Notifier backing [filterPresetsProvider].
class FilterPresetsNotifier extends Notifier<List<FilterPreset>> {
  @override
  List<FilterPreset> build() => _defaultPresets();

  /// Save (or replace) a preset under [name].
  void save(String name, DashboardFilter filter) {
    final next = <FilterPreset>[
      for (final existing in state)
        if (existing.name != name) existing,
      FilterPreset(id: 'user.$name', name: name, filter: filter),
    ];
    state = List<FilterPreset>.unmodifiable(next);
  }

  /// Remove the preset named [name], if present.
  void remove(String name) {
    state = List<FilterPreset>.unmodifiable(
      state.where((p) => p.name != name),
    );
  }

  /// Replace the entire preset list (test convenience).
  void replaceAll(List<FilterPreset> presets) {
    state = List<FilterPreset>.unmodifiable(presets);
  }

  static List<FilterPreset> _defaultPresets() =>
      List<FilterPreset>.unmodifiable(
        <FilterPreset>[
          FilterPreset(
            id: kFailuresPresetId,
            filter: DashboardFilter(
              statuses: const {
                TestStatus.fail,
                TestStatus.timeout,
                TestStatus.unknown,
              },
            ),
          ),
          FilterPreset(
            id: kPassingPresetId,
            filter: DashboardFilter(
              statuses: const {
                TestStatus.pass,
                TestStatus.vacuous,
              },
            ),
          ),
        ],
      );
}
