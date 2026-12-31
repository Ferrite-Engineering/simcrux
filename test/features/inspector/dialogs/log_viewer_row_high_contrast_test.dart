// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The log viewer's current search match under high contrast. The standard
// theme tints that row with the primary container at 50 %; the high-contrast
// theme's scheme turns the container the other way (light on dark, dark on
// light), so the same tint put the line's text mid-tone. Under high contrast
// the match is ringed instead and its text sits on the row's own stripe.
//
// LOCALE_SWEEP_EXEMPT: colours only; log_viewer_dialog_test.dart renders the
// dialog across the sweep locales.

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/theme/simcrux_theme.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/features/inspector/dialogs/log_viewer_dialog.dart';
import 'package:simcrux/features/inspector/providers/inspector_log_provider.dart';
import 'package:simcrux/features/inspector/providers/selected_test_provider.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/result_store/log_buffer_store.dart';

import '../../../support/wcag_contrast.dart';

const String _kTestId = 'smoke/pass_basic';

ColorScheme _standard(Brightness b) =>
    (b == Brightness.dark ? SimcruxTheme.dark() : SimcruxTheme.light())
        .colorScheme;

ThemeData _highContrastTheme(Brightness b) => b == Brightness.dark
    ? SimcruxTheme.highContrastDark()
    : SimcruxTheme.highContrastLight();

SelectedTest _selection() => SelectedTest(
  row: DashboardRow(
    result: TestResult(
      runId: 'r1',
      testId: _kTestId,
      status: TestStatus.pass,
      startedAt: DateTime.utc(2026),
      finishedAt: DateTime.utc(2026, 1, 1, 0, 0, 1),
      exitCode: 0,
    ),
    suiteName: 'smoke',
    simulatorId: 'icarus',
    testName: 'pass_basic',
  ),
);

void main() {
  for (final brightness in Brightness.values) {
    final hc = _highContrastTheme(brightness).colorScheme;
    final std = _standard(brightness);

    group('log viewer current match under high contrast, '
        '${brightness.name}', () {
      for (final odd in [false, true]) {
        final row = odd ? 'an odd row' : 'an even row';

        // The line's own text (the body colour, onSurface) and its line
        // number (onSurfaceVariant).
        for (final (name, text) in <(String, Color Function(ColorScheme))>[
          ('line text', (s) => s.onSurface),
          ('line number', (s) => s.onSurfaceVariant),
        ]) {
          test('$row: $name at least 7:1 and at least the standard '
              'theme', () {
            final paint = logLineRowPaint(
              hc,
              highContrast: true,
              isCurrentMatch: true,
              isOdd: odd,
            );
            final ratio = wcagContrast(
              text(hc),
              composite(paint.fill, hc.surface),
            );
            final before = logLineRowPaint(
              std,
              highContrast: false,
              isCurrentMatch: true,
              isOdd: odd,
            );
            final standard = wcagContrast(
              text(std),
              composite(before.fill, std.surface),
            );
            expect(ratio, greaterThanOrEqualTo(7), reason: name);
            expect(ratio, greaterThanOrEqualTo(standard), reason: name);
          });
        }

        test('$row: the match is ringed at least 3:1', () {
          final paint = logLineRowPaint(
            hc,
            highContrast: true,
            isCurrentMatch: true,
            isOdd: odd,
          );
          expect(paint.ring, isNotNull);
          expect(
            wcagContrast(paint.ring!, composite(paint.fill, hc.surface)),
            greaterThanOrEqualTo(3),
          );
        });
      }

      test('a row that is not the match is drawn as under the standard '
          'theme', () {
        for (final odd in [false, true]) {
          final paint = logLineRowPaint(
            hc,
            highContrast: true,
            isCurrentMatch: false,
            isOdd: odd,
          );
          expect(paint.ring, isNull);
          expect(paint.fill, odd ? hc.surfaceContainerLowest : null);
        }
      });
    });

    testWidgets('the dialog rings the current match and does not tint it '
        'under high contrast, ${brightness.name}', (tester) async {
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(highContrast: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await tester.binding.setSurfaceSize(const Size(1200, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final theme = _highContrastTheme(brightness);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            fullInspectorLogProvider(_kTestId).overrideWith(
              (_) => const <LogLine>[
                LogLine(line: 'first line', fromStderr: false),
                LogLine(line: 'needle here', fromStderr: false),
              ],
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
            home: Scaffold(body: LogViewerDialog(selection: _selection())),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText).first, 'needle');
      await tester.pumpAndSettle();

      Container rowOf(String line) => tester.widget<Container>(
        find
            .ancestor(of: find.text(line), matching: find.byType(Container))
            .first,
      );

      final match = rowOf('needle here');
      final decoration = match.foregroundDecoration as BoxDecoration?;
      expect(decoration, isNotNull, reason: 'the match is ringed');
      expect((decoration!.border! as Border).top.color, hc.onSurface);
      // Line 2 is odd: it keeps its stripe, never the container tint.
      expect(match.color, hc.surfaceContainerLowest);
      expect(rowOf('first line').foregroundDecoration, isNull);
    });
  }
}
