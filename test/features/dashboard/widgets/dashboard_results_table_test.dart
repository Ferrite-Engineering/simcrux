// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_run.dart';
import 'package:simcrux/features/dashboard/providers/dashboard_providers.dart';
import 'package:simcrux/features/dashboard/providers/dashboard_row_extensions.dart';
import 'package:simcrux/features/dashboard/widgets/dashboard_results_table.dart';
import 'package:simcrux/features/inspector/providers/selected_test_provider.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/result_store/in_memory_result_store.dart';
import 'package:simcrux/services/result_store/result_store_provider.dart';

import '../../../support/cxp_test_overrides.dart';

TestResult _result(String id, TestStatus status) {
  return TestResult(
    testId: id,
    runId: 'r1',
    status: status,
    startedAt: DateTime.utc(2026, 5),
    finishedAt: DateTime.utc(2026, 5).add(const Duration(milliseconds: 50)),
  );
}

Widget _wrap(Widget child, {Locale locale = const Locale('en')}) {
  return ProviderScope(
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        L10N.delegate,
        cruxMaterialLocalizationsDelegate,
        GlobalWidgetsLocalizations.delegate,
        cruxCupertinoLocalizationsDelegate,
      ],
      supportedLocales: L10N.supportedLocales,
      home: Scaffold(body: SizedBox(width: 1200, child: child)),
    ),
  );
}

void main() {
  group('DashboardResultsTable', () {
    testWidgets('renders empty placeholder when no run is active', (
      tester,
    ) async {
      await tester.pumpWidget(_wrap(const DashboardResultsTable()));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        find.text(
          L10N.of(tester.element(find.byType(Scaffold))).dashboardEmpty,
        ),
        findsOneWidget,
      );
    });

    testWidgets('renders results when a run is publishing rows', (
      tester,
    ) async {
      final run = TestRun(
        id: 'r1',
        startedAt: DateTime.utc(2026, 5),
        testIds: const ['unit/alu', 'unit/regfile'],
      );
      final store = InMemoryResultStore.forRun(run);
      await store.recordResult(_result('unit/alu', TestStatus.pass));
      await store.recordResult(_result('unit/regfile', TestStatus.fail));

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            resultStoreProvider.overrideWith(
              () => _ImmediateResultStoreNotifier(store),
            ),
          ],
          child: const MaterialApp(
            localizationsDelegates: [
              L10N.delegate,
              cruxMaterialLocalizationsDelegate,
              GlobalWidgetsLocalizations.delegate,
              cruxCupertinoLocalizationsDelegate,
            ],
            supportedLocales: L10N.supportedLocales,
            home: Scaffold(
              body: SizedBox(width: 1200, child: DashboardResultsTable()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('alu'), findsOneWidget);
      expect(find.text('regfile'), findsOneWidget);
    });

    testWidgets('locale sweep renders without exceptions in en/zh/ja/ko', (
      tester,
    ) async {
      for (final locale in const [
        Locale('en'),
        Locale('zh'),
        Locale('ja'),
        Locale('ko'),
      ]) {
        await tester.pumpWidget(
          _wrap(const DashboardResultsTable(), locale: locale),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$locale');
      }
    });
  });

  group('DashboardResultsTable row keyboard', () {
    // A row's one keyboard stop is its check box. Space is the check box's
    // own key; Enter is the keyboard form of clicking the row, which opens
    // the test in the inspector.
    Future<ProviderContainer> pumpAndFocusFirstRow(WidgetTester tester) async {
      final run = TestRun(
        id: 'r1',
        startedAt: DateTime.utc(2026, 5),
        testIds: const ['unit/alu', 'unit/regfile'],
      );
      final store = InMemoryResultStore.forRun(run);
      await store.recordResult(_result('unit/alu', TestStatus.pass));
      await store.recordResult(_result('unit/regfile', TestStatus.fail));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            resultStoreProvider.overrideWith(
              () => _ImmediateResultStoreNotifier(store),
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(platform: TargetPlatform.windows),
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
      final checkbox = find.byType(CruxCheckbox).first;
      Focus.of(
        tester.element(
          find
              .descendant(of: checkbox, matching: find.byType(CustomPaint))
              .first,
        ),
      ).requestFocus();
      await tester.pump();
      return ProviderScope.containerOf(
        tester.element(find.byType(DashboardResultsTable)),
      );
    }

    testWidgets('Enter opens the row in the inspector', (tester) async {
      final container = await pumpAndFocusFirstRow(tester);
      final firstRowId = container
          .read(dashboardRowsProvider)
          .requireValue
          .first
          .testId;

      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pump();

      expect(container.read(selectedTestIdProvider), firstRowId);
      expect(container.read(dashboardSelectionProvider), isEmpty);
    });

    testWidgets('Space toggles the check box and opens nothing', (
      tester,
    ) async {
      final container = await pumpAndFocusFirstRow(tester);
      final firstRowId = container
          .read(dashboardRowsProvider)
          .requireValue
          .first
          .testId;

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();

      expect(container.read(dashboardSelectionProvider), {firstRowId});
      expect(container.read(selectedTestIdProvider), isNull);
    });
  });

  group('DashboardResultsTable row context menu', () {
    // A single-row run whose only test is 'unit/alu'.
    Future<void> pumpRow(
      WidgetTester tester, {
      required List<Override> overrides,
      TargetPlatform? platform,
    }) async {
      final run = TestRun(
        id: 'r1',
        startedAt: DateTime.utc(2026, 5),
        testIds: const ['unit/alu'],
      );
      final store = InMemoryResultStore.forRun(run);
      await store.recordResult(_result('unit/alu', TestStatus.pass));
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            resultStoreProvider.overrideWith(
              () => _ImmediateResultStoreNotifier(store),
            ),
            ...overrides,
          ],
          child: MaterialApp(
            theme: platform == null ? null : ThemeData(platform: platform),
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
      expect(find.text('alu'), findsOneWidget);
    }

    // A Pro-style builder that contributes one findable entry of its own,
    // so the gesture is tested apart from the open-core default item.
    Override contributingBuilder() {
      return dashboardRowContextMenuBuilderProvider.overrideWithValue(
        (context, ref, row, position) => const <PopupMenuEntry<void>>[
          PopupMenuItem<void>(child: Text('Contributed entry')),
        ],
      );
    }

    testWidgets('opens on right-click (secondary tap) on desktop', (
      tester,
    ) async {
      await pumpRow(
        tester,
        overrides: [contributingBuilder()],
        platform: TargetPlatform.linux,
      );
      await tester.tap(find.text('alu'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Contributed entry'), findsOneWidget);
    });

    testWidgets('opens on long-press on a touch platform', (tester) async {
      await pumpRow(
        tester,
        overrides: [contributingBuilder()],
        platform: TargetPlatform.iOS,
      );
      await tester.longPress(find.text('alu'));
      await tester.pumpAndSettle();
      expect(find.text('Contributed entry'), findsOneWidget);
    });

    testWidgets('the builder is handed the position the menu opens at', (
      tester,
    ) async {
      Offset? seen;
      await pumpRow(
        tester,
        overrides: [
          dashboardRowContextMenuBuilderProvider.overrideWithValue(
            (context, ref, row, position) {
              seen = position;
              return const <PopupMenuEntry<void>>[
                PopupMenuItem<void>(child: Text('Contributed entry')),
              ];
            },
          ),
        ],
        platform: TargetPlatform.linux,
      );
      final at = tester.getCenter(find.text('alu'));
      await tester.tapAt(at, buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(seen, at);
    });

    testWidgets('right-click on the open-core default offers Cross-probe to', (
      tester,
    ) async {
      // No override: the open-core default builder is the one "Cross-probe
      // to" item (greyed here, with no peer running).
      await pumpRow(
        tester,
        overrides: simcruxCxpTestOverrides(),
        platform: TargetPlatform.linux,
      );
      await tester.tap(find.text('alu'), buttons: kSecondaryButton);
      await tester.pumpAndSettle();
      expect(find.text('Cross-probe to (no peers running)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}

class _ImmediateResultStoreNotifier extends ResultStoreNotifier {
  _ImmediateResultStoreNotifier(this._store);
  final InMemoryResultStore _store;

  @override
  InMemoryResultStore build() => _store;
}
