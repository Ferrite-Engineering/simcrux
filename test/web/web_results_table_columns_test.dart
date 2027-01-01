// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:crux_settings/crux_settings.dart';
import 'package:crux_table/crux_table.dart';
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/web/web_dashboard_screen.dart';
import 'package:simcrux/web/web_results_document.dart';
import 'package:simcrux/web/web_results_loader.dart';
import 'package:simcrux/web/web_results_provider.dart';
import 'package:simcrux/web/web_table_layout.dart';

class _StaticLoader extends WebResultsLoader {
  const _StaticLoader();

  @override
  Future<WebResultsDocument> load({String? resultsUrl}) async =>
      WebResultsDocument(
        runId: 'run-1',
        startedAt: DateTime.utc(2026),
        finishedAt: null,
        rows: const [
          WebResultRow(
            testId: 'axi/burst',
            testName: 'burst',
            suiteName: 'axi',
            simulatorId: 'icarus',
            status: TestStatus.pass,
            runtime: Duration(milliseconds: 1500),
          ),
          WebResultRow(
            testId: 'axi/wrap',
            testName: 'wrap',
            suiteName: 'axi',
            simulatorId: 'verilator',
            status: TestStatus.fail,
            runtime: Duration(milliseconds: 300),
          ),
        ],
        totals: const {TestStatus.pass: 1, TestStatus.fail: 1},
      );
}

void main() {
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
  });

  Future<ProviderContainer> pumpScreen(
    WidgetTester tester, {
    Locale locale = const Locale('en'),
    double width = 1100,
  }) async {
    await tester.binding.setSurfaceSize(Size(width, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          webResultsLoaderProvider.overrideWithValue(const _StaticLoader()),
          webResultColumnLayout.settingsService.overrideWithValue(
            SettingsService<CruxColumnLayout<WebResultColumn>>(
              webResultColumnLayout.codec,
              prefsOverride: prefs,
            ),
          ),
        ],
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: const [
            L10N.delegate,
            cruxMaterialLocalizationsDelegate,
            GlobalWidgetsLocalizations.delegate,
            cruxCupertinoLocalizationsDelegate,
          ],
          supportedLocales: L10N.supportedLocales,
          home: const WebDashboardScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return ProviderScope.containerOf(
      tester.element(find.byType(WebDashboardScreen)),
    );
  }

  Finder header(String column) =>
      find.byKey(ValueKey('webResultsHeader-$column'));
  Finder divider(String column) =>
      find.byKey(ValueKey('webResultsResize-$column'));

  testWidgets('dragging a divider moves the header and the rows together, and '
      'saves', (tester) async {
    await pumpScreen(tester);
    final headerBefore = tester.getTopLeft(header('suite')).dx;
    final rowBefore = tester.getTopLeft(find.text('axi').first).dx;

    await tester.drag(
      divider('test'),
      const Offset(80, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();

    expect(
      tester.getTopLeft(header('suite')).dx - headerBefore,
      closeTo(80, 2),
    );
    expect(
      tester.getTopLeft(find.text('axi').first).dx - rowBefore,
      closeTo(80, 2),
    );
    expect(
      await webResultColumnLayout.codec.load(prefs),
      isNot(webResultColumnLayout.columns.defaults),
    );
  });

  testWidgets('double-clicking a divider restores the default widths', (
    tester,
  ) async {
    final container = await pumpScreen(tester);
    await tester.drag(
      divider('test'),
      const Offset(80, 0),
      kind: PointerDeviceKind.mouse,
    );
    await tester.pumpAndSettle();
    await tester.tap(divider('suite'));
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(divider('suite'));
    await tester.pumpAndSettle();
    expect(
      container.read(webResultColumnLayout.layout),
      webResultColumnLayout.columns.defaults,
    );
  });

  testWidgets('the last column has no divider and ends at the table edge', (
    tester,
  ) async {
    await pumpScreen(tester);
    for (final column in WebResultColumn.values) {
      expect(
        divider(column.name),
        column == WebResultColumn.values.last ? findsNothing : findsOneWidget,
        reason: column.name,
      );
    }
    expect(tester.getRect(header('duration')).right, closeTo(1100, 0.5));
  });

  testWidgets('the header has the suite tokens and each label may use its '
      'whole cell', (tester) async {
    await pumpScreen(tester);
    await tester.tap(header('test'));
    await tester.pumpAndSettle();
    final scheme = Theme.of(
      tester.element(find.byType(WebDashboardScreen)),
    ).colorScheme;
    for (final column in WebResultColumn.values) {
      final paragraph = tester.renderObject<RenderParagraph>(
        find
            .descendant(
              of: header(column.name),
              matching: find.byType(RichText),
            )
            .first,
      );
      expect(
        paragraph.constraints.maxWidth,
        closeTo(
          tester.getSize(header(column.name)).width -
              16 -
              (column == WebResultColumn.test ? 18 : 0),
          0.5,
        ),
        reason: column.name,
      );
    }
    final label = tester.widget<Text>(
      find.descendant(of: header('suite'), matching: find.byType(Text)),
    );
    expect(label.style?.color, scheme.onSurfaceVariant);
    expect(label.style?.fontWeight, FontWeight.w600);
    final box = tester.widget<DecoratedBox>(
      find
          .ancestor(of: header('suite'), matching: find.byType(DecoratedBox))
          .first,
    );
    expect(
      (box.decoration as BoxDecoration).color,
      scheme.surfaceContainerHighest,
    );
  });

  testWidgets('a header click sorts, a second click reverses', (tester) async {
    await pumpScreen(tester);
    double top(String id) => tester.getTopLeft(find.text(id)).dy;
    // The document's order until a header is clicked.
    expect(top('axi/burst'), lessThan(top('axi/wrap')));
    await tester.tap(header('duration'));
    await tester.pumpAndSettle();
    expect(top('axi/wrap'), lessThan(top('axi/burst')));
    await tester.tap(header('duration'));
    await tester.pumpAndSettle();
    expect(top('axi/burst'), lessThan(top('axi/wrap')));
  });

  testWidgets('a row is one button with one sentence; the dividers stay out '
      'of semantics', (tester) async {
    final handle = tester.ensureSemantics();
    await pumpScreen(tester);
    final l10n = L10N.of(tester.element(find.byType(WebDashboardScreen)));
    final sentence = l10n.accessibilityResultRow(
      l10n.testStatusPass,
      'axi',
      'burst',
      'icarus',
      '1.5 s',
    );
    expect(
      tester.getSemantics(find.bySemanticsLabel(sentence)),
      isSemantics(
        label: sentence,
        isButton: true,
        isFocusable: true,
        hasTapAction: true,
      ),
    );
    expect(find.bySemanticsLabel('axi/burst'), findsNothing);
    expect(
      find.descendant(
        of: divider('test'),
        matching: find.byWidgetPredicate(
          (w) => w is Semantics && (w.properties.button ?? false),
        ),
      ),
      findsNothing,
    );
    handle.dispose();
  });

  testWidgets('a narrow window scrolls the header and rows together', (
    tester,
  ) async {
    await pumpScreen(tester, width: 420);
    expect(tester.takeException(), isNull);
    expect(tester.getSize(header('status')).width, greaterThan(56));
  });

  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh'),
    Locale('ja'),
    Locale('ko'),
  ]) {
    testWidgets('locale ${locale.toLanguageTag()}: the table renders', (
      tester,
    ) async {
      await pumpScreen(tester, locale: locale);
      expect(divider('test'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }
}
