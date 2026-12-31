// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The results table's rows under high contrast. The standard theme tints the
// test open in the inspector with the primary container at 60 % and a checked
// row at 30 %; the high-contrast theme's scheme turns the container the other
// way (light on dark, dark on light), so the same tints put the cells' text
// mid-tone. Under high contrast neither row is tinted: the open test is
// ringed 2 px and a checked row 1 px.
//
// LOCALE_SWEEP_EXEMPT: colours only; dashboard_results_table_test.dart sweeps
// the same table across en, zh, ja and ko.

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/theme/simcrux_theme.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_run.dart';
import 'package:simcrux/features/dashboard/providers/dashboard_providers.dart';
import 'package:simcrux/features/dashboard/widgets/dashboard_results_table.dart';
import 'package:simcrux/features/inspector/providers/selected_test_provider.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/result_store/in_memory_result_store.dart';
import 'package:simcrux/services/result_store/result_store_provider.dart';

import '../../../support/wcag_contrast.dart';

ColorScheme _standard(Brightness b) =>
    (b == Brightness.dark ? SimcruxTheme.dark() : SimcruxTheme.light())
        .colorScheme;

ThemeData _highContrastTheme(Brightness b) => b == Brightness.dark
    ? SimcruxTheme.highContrastDark()
    : SimcruxTheme.highContrastLight();

TestResult _result(String id, TestStatus status) => TestResult(
  testId: id,
  runId: 'r1',
  status: status,
  startedAt: DateTime.utc(2026, 5),
  finishedAt: DateTime.utc(2026, 5).add(const Duration(milliseconds: 50)),
);

const _cases = <(String, bool, bool)>[
  // (name, focused, selected)
  ('the open test', true, false),
  ('a checked row', false, true),
  ('the open test, checked', true, true),
];

void main() {
  for (final brightness in Brightness.values) {
    final hc = _highContrastTheme(brightness).colorScheme;
    final std = _standard(brightness);

    group('results rows under high contrast, ${brightness.name}', () {
      for (final (name, focused, selected) in _cases) {
        // The cells' text: the body colour (onSurface), and onSurfaceVariant
        // for a verdict that decided nothing.
        for (final (what, text) in <(String, Color Function(ColorScheme))>[
          ('cell text', (s) => s.onSurface),
          ('muted verdict', (s) => s.onSurfaceVariant),
        ]) {
          test('$name: $what at least 7:1 and at least the standard '
              'theme', () {
            final paint = dashboardRowPaint(
              hc,
              highContrast: true,
              focused: focused,
              selected: selected,
            );
            final before = dashboardRowPaint(
              std,
              highContrast: false,
              focused: focused,
              selected: selected,
            );
            final ratio = wcagContrast(
              text(hc),
              composite(paint.fill, hc.surface),
            );
            final standard = wcagContrast(
              text(std),
              composite(before.fill, std.surface),
            );
            expect(ratio, greaterThanOrEqualTo(7), reason: what);
            expect(ratio, greaterThanOrEqualTo(standard), reason: what);
          });
        }

        test('$name: ringed at least 3:1, the open test wider', () {
          final paint = dashboardRowPaint(
            hc,
            highContrast: true,
            focused: focused,
            selected: selected,
          );
          expect(paint.ring, isNotNull);
          expect(
            wcagContrast(paint.ring!, composite(paint.fill, hc.surface)),
            greaterThanOrEqualTo(3),
          );
          expect(paint.ringWidth, focused ? 2 : 1);
        });
      }

      test('a plain row is neither tinted nor ringed', () {
        final paint = dashboardRowPaint(
          hc,
          highContrast: true,
          focused: false,
          selected: false,
        );
        expect(paint.fill, isNull);
        expect(paint.ring, isNull);
      });
    });

    testWidgets('the table rings the open and checked rows and tints neither '
        'under high contrast, ${brightness.name}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final run = TestRun(
        id: 'r1',
        startedAt: DateTime.utc(2026, 5),
        testIds: const ['unit/alu', 'unit/regfile', 'unit/shifter'],
      );
      final store = InMemoryResultStore.forRun(run);
      await store.recordResult(_result('unit/alu', TestStatus.pass));
      await store.recordResult(_result('unit/regfile', TestStatus.fail));
      await store.recordResult(_result('unit/shifter', TestStatus.pass));
      final theme = _highContrastTheme(brightness);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            resultStoreProvider.overrideWith(
              () => _ImmediateResultStoreNotifier(store),
            ),
          ],
          child: MaterialApp(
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
            home: const Scaffold(
              body: SizedBox(width: 1200, child: DashboardResultsTable()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final container = ProviderScope.containerOf(
        tester.element(find.byType(DashboardResultsTable)),
      );
      final rows = container.read(dashboardRowsProvider).requireValue;
      String idOf(String name) =>
          rows.firstWhere((r) => r.testName == name).testId;
      container.read(selectedTestIdProvider.notifier).select(idOf('alu'));
      container
          .read(dashboardSelectionProvider.notifier)
          .toggle(idOf('regfile'));
      await tester.pumpAndSettle();

      Container rowOf(String name) =>
          tester
                  .widget<InkWell>(
                    find
                        .ancestor(
                          of: find.text(name),
                          matching: find.byType(InkWell),
                        )
                        .first,
                  )
                  .child!
              as Container;

      BoxDecoration? ringOf(String name) =>
          rowOf(name).foregroundDecoration as BoxDecoration?;

      expect(rowOf('alu').color, isNull);
      expect((ringOf('alu')!.border! as Border).top.color, hc.onSurface);
      expect((ringOf('alu')!.border! as Border).top.width, 2);
      expect(rowOf('regfile').color, isNull);
      expect((ringOf('regfile')!.border! as Border).top.width, 1);
      expect(ringOf('shifter'), isNull);
    });
  }
}

class _ImmediateResultStoreNotifier extends ResultStoreNotifier {
  _ImmediateResultStoreNotifier(this._store);
  final InMemoryResultStore _store;

  @override
  InMemoryResultStore build() => _store;
}
