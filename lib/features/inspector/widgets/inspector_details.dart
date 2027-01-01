// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:crux_theme/crux_theme.dart';
import 'package:simcrux/features/inspector/providers/selected_test_provider.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

/// Width of the label column when a value sits beside its label.
const double kInspectorDetailsLabelWidth = 110;

/// The least width a value column should have beside the label column.
const double kInspectorDetailsMinValueWidth = 140;

/// Below this panel width a row stacks its value under its label.
const double kInspectorDetailsStackBelow =
    kInspectorDetailsLabelWidth + kInspectorDetailsMinValueWidth;

/// Key-value details section in the inspector — suite, simulator,
/// runtime, exit code, working directory, waveform path.
class InspectorDetails extends StatelessWidget {
  /// Creates an [InspectorDetails].
  const InspectorDetails({required this.selection, super.key});

  /// The currently-selected test snapshot.
  final SelectedTest selection;

  @override
  Widget build(BuildContext context) {
    final l10n = L10N.of(context);
    final theme = Theme.of(context);
    final result = selection.result;
    final rows = <_DetailRow>[
      _DetailRow(
        label: l10n.inspectorFieldSuite,
        value: selection.row.suiteName,
      ),
      _DetailRow(
        label: l10n.inspectorFieldSimulator,
        value: selection.row.simulatorId,
      ),
      _DetailRow(
        label: l10n.inspectorFieldDuration,
        value: _formatDuration(result.runtime),
      ),
      _DetailRow(
        label: l10n.inspectorFieldExitCode,
        value: result.exitCode?.toString() ?? '—',
      ),
      _DetailRow(
        label: l10n.inspectorFieldStartedAt,
        value: result.startedAt.toUtc().toIso8601String(),
      ),
      if (result.stdoutPath != null)
        _DetailRow(
          label: l10n.inspectorFieldWorkingDirectory,
          value: result.stdoutPath!.replaceAll('/sim_stdout.log', ''),
          monospace: true,
        ),
      if (result.waveformPath != null)
        _DetailRow(
          label: l10n.inspectorFieldWaveform,
          value: result.waveformPath!,
          monospace: true,
        ),
    ];

    final labelStyle = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        // A panel too narrow to give the value a readable column beside the
        // label stacks the value under its key instead of squeezing it.
        final stacked = constraints.maxWidth < kInspectorDetailsStackBelow;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              l10n.inspectorSectionDetails,
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 4),
            for (final row in rows)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 2),
                child: stacked
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(row.label, style: labelStyle),
                          _value(theme, row),
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: kInspectorDetailsLabelWidth,
                            child: Text(row.label, style: labelStyle),
                          ),
                          Expanded(child: _value(theme, row)),
                        ],
                      ),
              ),
          ],
        );
      },
    );
  }

  Widget _value(ThemeData theme, _DetailRow row) => SelectableText(
    row.value,
    style: theme.textTheme.bodySmall?.copyWith(
      fontFamily: row.monospace ? kCruxMonoFontFamily : null,
      fontFamilyFallback: row.monospace ? kCruxMonoFontFamilyFallback : null,
    ),
  );

  String _formatDuration(Duration d) {
    if (d.inMilliseconds < 1000) return '${d.inMilliseconds} ms';
    if (d.inSeconds < 60) {
      final ms = d.inMilliseconds % 1000;
      return '${d.inSeconds}.${ms.toString().padLeft(3, '0').substring(0, 1)} s';
    }
    final m = d.inMinutes;
    final s = d.inSeconds % 60;
    return '${m}m ${s.toString().padLeft(2, '0')}s';
  }
}

class _DetailRow {
  const _DetailRow({
    required this.label,
    required this.value,
    this.monospace = false,
  });
  final String label;
  final String value;
  final bool monospace;
}
