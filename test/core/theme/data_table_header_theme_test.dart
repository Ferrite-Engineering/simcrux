// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:crux_theme/crux_theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/theme/simcrux_theme.dart';

void main() {
  for (final preset in [
    'solarized-dark',
    'high-contrast-dark',
    'oscilloscope',
    'oled-xr',
  ]) {
    test('$preset: the DataTable header follows the preset', () {
      final chrome = CruxThemeExtension(
        theme: builtinPresets()[preset]!,
      );
      final base = SimcruxTheme.dark();
      final data = SimcruxTheme.chromed(base, chrome);
      expect(
        data.colorScheme.surfaceContainerHighest,
        isNot(base.colorScheme.surfaceContainerHighest),
      );
      expect(
        data.dataTableTheme.headingRowColor?.resolve(<WidgetState>{}),
        data.colorScheme.surfaceContainerHighest,
      );
    });
  }

  for (final (name, theme) in <(String, ThemeData Function())>[
    ('light', SimcruxTheme.light),
    ('dark', SimcruxTheme.dark),
    ('high-contrast light', SimcruxTheme.highContrastLight),
    ('high-contrast dark', SimcruxTheme.highContrastDark),
  ]) {
    testWidgets('$name: a DataTable takes the suite header look', (
      tester,
    ) async {
      final data = theme();
      await tester.pumpWidget(
        MaterialApp(
          theme: data,
          home: Scaffold(
            body: DataTable(
              columns: const [DataColumn(label: Text('Head'))],
              rows: const [
                DataRow(cells: [DataCell(Text('cell'))]),
              ],
            ),
          ),
        ),
      );
      final style = DefaultTextStyle.of(
        tester.element(find.text('Head')),
      ).style;
      expect(style.color, data.colorScheme.onSurfaceVariant);
      expect(style.fontWeight, FontWeight.w600);
      expect(style.fontSize, 12);
      expect(
        data.dataTableTheme.headingRowColor?.resolve(<WidgetState>{}),
        data.colorScheme.surfaceContainerHighest,
      );
      final decorations = tester
          .widgetList<Ink>(find.byType(Ink))
          .map((ink) => ink.decoration)
          .whereType<BoxDecoration>()
          .map((box) => box.color);
      final table = tester.widget<Table>(find.byType(Table));
      expect(
        [
          ...decorations,
          (table.children.first.decoration! as BoxDecoration).color,
        ],
        contains(data.colorScheme.surfaceContainerHighest),
      );
    });
  }
}
