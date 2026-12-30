// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/formal_diagnostic.dart';
import 'package:simcrux/domain/models/formal_result_summary.dart';

/// The English words for a formal row's verdict in the CSV and HTML
/// exports: exactly what the results table's Verdict column shows in
/// English (`formalVerdictLabel` in
/// `lib/features/dashboard/widgets/formal_verdict_label.dart`).
///
/// The exports are written headless (the `ci` command and the CLI have no
/// Flutter and no localizations), so the English strings are spelled here.
/// `test/services/export/formal_verdict_export_label_parity_test.dart`
/// holds every branch to `lib/l10n/app_en.arb` through the app's own label
/// function, so the two cannot drift.
///
/// The same rules as the app hold: a bounded pass is "Proved over N steps"
/// or "Proved over the configured bound", never a bare "Proved"; a pass that
/// checked nothing says so; an engine timeout is Inconclusive and an error
/// is Did not run.
String formalVerdictExportLabel(FormalResultSummary summary) {
  if (summary.wording == FormalVerdictWording.didNotRun) {
    switch (summary.notRunReason) {
      case FormalNotRunReason.svaUnsupported:
        return 'Did not run, unsupported SVA';
      case FormalNotRunReason.dropped:
        return 'Did not run, property dropped';
      case null:
        break;
    }
  }
  final eqy = summary.tool == FormalResultSummary.kToolEqy;
  return switch (summary.wording) {
    FormalVerdictWording.proved => 'Proved',
    FormalVerdictWording.provedEquivalent => _provedEquivalent(
      summary.properties ?? 0,
    ),
    FormalVerdictWording.provedOverSteps => _provedOverSteps(
      summary.depthConfigured ?? 0,
    ),
    FormalVerdictWording.provedBounded => 'Proved over the configured bound',
    FormalVerdictWording.reached => 'Reached',
    FormalVerdictWording.noPropertiesChecked =>
      eqy ? 'Passed, no partitions checked' : 'Passed, no properties checked',
    FormalVerdictWording.counterexample =>
      eqy && summary.properties != null
          ? _notProvedEquivalent(
              (summary.propertiesFailed ?? 0) +
                  (summary.propertiesUndecided ?? 0),
              summary.properties!,
            )
          : 'Counterexample',
    FormalVerdictWording.notReached => 'Not reached',
    FormalVerdictWording.inconclusive => 'Inconclusive',
    FormalVerdictWording.didNotRun => 'Did not run',
    FormalVerdictWording.unrecognised => 'Unrecognized verdict',
  };
}

/// The export verdict of [row]: its [formalVerdictExportLabel], or null for
/// a row that is not formal (a simulation row has no verdict).
String? formalVerdictExportLabelOf(DashboardRow row) {
  final summary = FormalResultSummary.fromMetrics(row.result.metrics);
  return summary == null ? null : formalVerdictExportLabel(summary);
}

// `formalVerdictProvedOverSteps`.
String _provedOverSteps(int count) =>
    count == 1 ? 'Proved over 1 step' : 'Proved over $count steps';

// `formalVerdictProvedEquivalent`.
String _provedEquivalent(int count) => count == 1
    ? 'Proved equivalent, 1 partition'
    : 'Proved equivalent, all $count partitions';

// `formalVerdictNotProvedEquivalent`.
String _notProvedEquivalent(int count, int total) => total == 1
    ? 'Not proved equivalent, $count of 1 partition'
    : 'Not proved equivalent, $count of $total partitions';
