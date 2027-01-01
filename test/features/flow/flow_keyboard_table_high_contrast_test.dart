// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The Flow tables' current row under high contrast. The standard theme tints
// it with the primary container at 50 % (and rings it 1.5 px in the primary
// colour while the table has focus); the high-contrast theme's scheme turns
// the container the other way (light on dark, dark on light), so the same
// tint put the cells' text mid-tone. Under high contrast the current row is
// not tinted but ringed in the body text colour, 2 px while the table has
// focus and 1 px otherwise.
//
// LOCALE_SWEEP_EXEMPT: colours only; the Flow panels' own tests render these
// tables across the sweep locales.

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:crux_table/crux_table.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/theme/simcrux_theme.dart';
import 'package:simcrux/features/flow/widgets/flow_keyboard_table.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

import '../../support/wcag_contrast.dart';

enum _Column { name, value }

ColorScheme _standard(Brightness b) =>
    (b == Brightness.dark ? SimcruxTheme.dark() : SimcruxTheme.light())
        .colorScheme;

ThemeData _highContrastTheme(Brightness b) => b == Brightness.dark
    ? SimcruxTheme.highContrastDark()
    : SimcruxTheme.highContrastLight();

void main() {
  for (final brightness in Brightness.values) {
    final hc = _highContrastTheme(brightness).colorScheme;
    final std = _standard(brightness);

    group('Flow table current row under high contrast, '
        '${brightness.name}', () {
      for (final focused in [false, true]) {
        final state = focused ? 'focused' : 'unfocused';

        test('$state: cell text at least 7:1 and at least the standard '
            'theme', () {
          final paint = flowTableRowPaint(
            hc,
            highContrast: true,
            current: true,
            focused: focused,
          );
          final before = flowTableRowPaint(
            std,
            highContrast: false,
            current: true,
            focused: focused,
          );
          final ratio = wcagContrast(
            hc.onSurface,
            composite(paint.fill, hc.surface),
          );
          final standard = wcagContrast(
            std.onSurface,
            composite(before.fill, std.surface),
          );
          expect(ratio, greaterThanOrEqualTo(7));
          expect(ratio, greaterThanOrEqualTo(standard));
        });

        test('$state: ringed at least 3:1, wider while focused', () {
          final paint = flowTableRowPaint(
            hc,
            highContrast: true,
            current: true,
            focused: focused,
          );
          expect(paint.ring, isNotNull);
          expect(
            wcagContrast(paint.ring!, composite(paint.fill, hc.surface)),
            greaterThanOrEqualTo(3),
          );
          expect(paint.ringWidth, focused ? 2 : 1);
        });
      }

      test('a row that is not current is neither tinted nor ringed', () {
        final paint = flowTableRowPaint(
          hc,
          highContrast: true,
          current: false,
          focused: true,
        );
        expect(paint.fill, isNull);
        expect(paint.ring, isNull);
      });
    });

    testWidgets('the table rings its current row and does not tint it under '
        'high contrast, ${brightness.name}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      const columns = CruxTableColumns<_Column>(
        columns: _Column.values,
        defaultWeights: {_Column.name: 1, _Column.value: 1},
      );
      final layout = columns.defaults;
      final theme = _highContrastTheme(brightness);
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          darkTheme: theme,
          highContrastTheme: theme,
          highContrastDarkTheme: theme,
          localizationsDelegates: const [
            L10N.delegate,
            cruxMaterialLocalizationsDelegate,
            GlobalWidgetsLocalizations.delegate,
            cruxCupertinoLocalizationsDelegate,
          ],
          supportedLocales: L10N.supportedLocales,
          home: Scaffold(
            body: SizedBox(
              width: 600,
              height: 300,
              child: FlowKeyboardTable<_Column>(
                tableId: 'hcTable',
                semanticLabel: 'Rows',
                layout: layout,
                headerLabels: const {_Column.name: 'Name', _Column.value: 'V'},
                rowCount: 2,
                currentIndex: 0,
                rowLabel: (i) => 'row $i',
                cellsBuilder: (context, i) => [
                  CruxTableCell(
                    text: 'cell $i',
                    flex: layout.flexOf(_Column.name),
                  ),
                  CruxTableCell(
                    text: '$i',
                    flex: layout.flexOf(_Column.value),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      BoxDecoration rowOf(int i) =>
          tester
                  .widget<DecoratedBox>(
                    find
                        .ancestor(
                          of: find.text('cell $i'),
                          // The row's box: the one round the scroll-bar
                          // gutter's padding.
                          matching: find.byWidgetPredicate(
                            (w) =>
                                w is DecoratedBox &&
                                w.child is Padding &&
                                (w.child! as Padding).padding ==
                                    const EdgeInsets.only(
                                      right: kFlowTableScrollbarGutter,
                                    ),
                          ),
                        )
                        .first,
                  )
                  .decoration
              as BoxDecoration;

      final current = rowOf(0);
      expect(current.color, isNull);
      expect((current.border! as Border).top.color, hc.onSurface);
      expect((current.border! as Border).top.width, 1);
      expect(rowOf(1).border, isNull);
    });
  }
}
