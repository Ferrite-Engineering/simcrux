// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// simcrux#76: a formal row that did not run, or whose task result and
// properties disagreed, is explained in the inspector's Formal result
// section, not only in the exports and the raw log. The messages below are
// the driver's own, as measured in the app on 2026-12-04.

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/formal_result_summary.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/features/inspector/providers/selected_test_provider.dart';
import 'package:simcrux/features/inspector/widgets/inspector_formal_notes.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

const String _readError =
    'SymbiYosys stopped in its `base` step for task `prove`, so the proof '
    'did not run: ERROR: Unsupported bounded eventually at sva_eventually '
    '(i5) at refused.sv:2.';

const String _disagreed =
    'SymbiYosys reported PASS for task `good`, but 1 property did not end '
    'proved (first: a_live, did_not_run). The more conservative result '
    'stands.';

const Map<String, String> _frontendError = {
  'formal.tool': 'sby',
  'formal.verdict': 'ERROR',
  'formal.mode': 'prove',
  'formal.frontend': 'verific',
};

const Map<String, String> _unchecked = {
  'formal.tool': 'sby',
  'formal.verdict': 'NO_OUTCOME',
  'formal.mode': 'prove',
  'formal.properties': '6',
  'formal.properties_undecided': '1',
  'formal.verdict_disagreement': '1',
};

SelectedTest _selection(
  Map<String, String> metrics,
  TestStatus status, {
  String? failureMessage,
}) => SelectedTest(
  row: DashboardRow(
    result: TestResult(
      testId: 'formal/t',
      runId: 'r',
      status: status,
      startedAt: DateTime.utc(2026, 12, 4),
      finishedAt: DateTime.utc(2026, 12, 4),
      metrics: metrics,
      failureMessage: failureMessage,
    ),
    suiteName: 'formal',
    simulatorId: 'sby',
    testName: 't',
  ),
);

Future<void> _pump(
  WidgetTester tester,
  SelectedTest selection, {
  Locale locale = const Locale('en'),
}) => tester.pumpWidget(
  MaterialApp(
    locale: locale,
    localizationsDelegates: const [
      L10N.delegate,
      cruxMaterialLocalizationsDelegate,
      GlobalWidgetsLocalizations.delegate,
      cruxCupertinoLocalizationsDelegate,
    ],
    supportedLocales: L10N.supportedLocales,
    home: Scaffold(body: InspectorFormalNotes(selection: selection)),
  ),
);

void main() {
  final l10n = lookupL10N(const Locale('en'));

  test('a frontend error the SVA classifier skips shows the message', () {
    final lines = formalNoteLines(
      l10n,
      FormalResultSummary.fromMetrics(_frontendError)!,
      failureMessage: _readError,
    );
    expect(lines.map((l) => l.text), [_readError]);
    expect(lines.single.title, isTrue);
  });

  test('a pass with an unchecked property says so in words first, then '
      'names it', () {
    final lines = formalNoteLines(
      l10n,
      FormalResultSummary.fromMetrics(_unchecked)!,
      failureMessage: _disagreed,
      disagreement: true,
    );
    expect(lines.map((l) => l.text), [
      l10n.formalDisagreementExplanation,
      _disagreed,
    ]);
    expect(lines.first.title, isTrue);
  });

  test('a counterexample is not repeated: the row and the trace say it', () {
    final lines = formalNoteLines(
      l10n,
      FormalResultSummary.fromMetrics(const {
        'formal.tool': 'sby',
        'formal.verdict': 'FAIL',
        'formal.mode': 'prove',
      })!,
      failureMessage:
          'property violated at step 6: SymbiYosys found a '
          'counterexample for task `bug`',
    );
    expect(lines, isEmpty);
  });

  test('a proof has nothing to explain', () {
    final lines = formalNoteLines(
      l10n,
      FormalResultSummary.fromMetrics(const {
        'formal.tool': 'sby',
        'formal.verdict': 'PASS',
        'formal.mode': 'prove',
      })!,
    );
    expect(lines, isEmpty);
  });

  testWidgets('the inspector renders both explanations from the row', (
    tester,
  ) async {
    await _pump(
      tester,
      _selection(_frontendError, TestStatus.fail, failureMessage: _readError),
    );
    expect(find.byKey(const ValueKey('inspectorFormalNotes')), findsOneWidget);
    expect(find.text(_readError), findsOneWidget);

    await _pump(
      tester,
      _selection(_unchecked, TestStatus.fail, failureMessage: _disagreed),
    );
    expect(find.text(l10n.formalDisagreementExplanation), findsOneWidget);
    expect(find.text(_disagreed), findsOneWidget);
  });

  for (final locale in const [
    Locale('zh', 'CN'),
    Locale('zh'),
    Locale('ja'),
    Locale('ko'),
  ]) {
    testWidgets('${locale.toLanguageTag()}: the disagreement renders without '
        'overflow', (tester) async {
      await _pump(
        tester,
        _selection(_unchecked, TestStatus.fail, failureMessage: _disagreed),
        locale: locale,
      );
      expect(tester.takeException(), isNull);
      expect(
        find.text(lookupL10N(locale).formalDisagreementExplanation),
        findsOneWidget,
      );
    });
  }
}
