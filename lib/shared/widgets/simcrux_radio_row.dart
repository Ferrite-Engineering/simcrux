// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';

/// One labelled choice of a [RadioGroup]: a [CruxRadio] with its label after
/// it, where a click anywhere on the row selects it (what `RadioListTile`
/// did).
///
/// The label, and the [subtitle] when there is one, name the radio for a
/// screen reader; the row is no second node.
class SimCruxRadioRow<T> extends StatelessWidget {
  /// Creates a row for [value] labelled [label].
  const SimCruxRadioRow({
    required this.value,
    required this.label,
    this.subtitle,
    super.key,
  });

  /// The value this row stands for.
  final T value;

  /// The localized label.
  final String label;

  /// A second line under the label, such as the cost of the choice.
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    final group = RadioGroup.maybeOf<T>(context);
    final theme = Theme.of(context);
    final subtitle = this.subtitle;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // The radio carries the tap action for a screen reader.
        excludeFromSemantics: true,
        onTap: group == null ? null : () => group.onChanged(value),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CruxRadio<T>(
                value: value,
                semanticLabel: subtitle == null ? label : '$label. $subtitle',
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ExcludeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(label),
                      if (subtitle != null)
                        Text(
                          subtitle,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
