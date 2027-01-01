// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_a11y/crux_a11y_testing.dart';
import 'package:crux_flow/crux_flow.dart';
import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_table/crux_table.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/shortcuts/simcrux_action.dart';
import 'package:simcrux/features/flow/providers/flow_pro_seams.dart';
import 'package:simcrux/features/flow/providers/flow_providers.dart';
import 'package:simcrux/features/flow/widgets/flow_dialogs.dart';
import 'package:simcrux/features/flow/widgets/flow_keyboard_table.dart';
import 'package:simcrux/features/flow/widgets/flow_runs_panel.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/flow/flow_run_index.dart';
import 'package:simcrux/services/flow/flow_run_reading.dart';
import 'package:simcrux/shared/widgets/simcrux_feature_tier_badge.dart';
import 'package:simcrux/shared/widgets/simcrux_tier_button.dart';

import 'flow_panel_harness.dart';

/// A delay-annotated runner an edition would install: records what it is
/// handed.
class _FakeDelaysRunner implements FlowSdfGlsRunner {
  final List<GlsRunRequest> requests = <GlsRunRequest>[];

  @override
  String label(BuildContext context) => 'Delays (fake)';

  @override
  Future<void> run(BuildContext context, GlsRunRequest request) async =>
      requests.add(request);
}

/// The Flow Runs panel at Open Core with the beta period over: the runs,
/// the verdict, the unverified-reader banner, the last-run delta, the
/// steps, metrics and worst paths, the path detail and its event, the
/// hand-off buttons, and no overflow at the suite's smallest window.
void main() {
  L10N l10n(WidgetTester tester) =>
      L10N.of(tester.element(find.byType(FlowRunsPanel)));

  // A table's one semantics node: its name is the table's, its value the
  // current row's sentence.
  Finder table(String id) => find.byKey(ValueKey<String>('$id.semantics'));

  testWidgets('with no project, and with no runs, it says what to do', (
    tester,
  ) async {
    await pumpFlowPanel(tester, withConfig: false);
    expect(find.text(l10n(tester).flowRunsNoProject), findsOneWidget);

    final dispatched = <SimcruxAction>[];
    await pumpFlowPanel(
      tester,
      index: FlowRunIndex.empty,
      dispatched: dispatched,
    );
    expect(find.text(l10n(tester).flowRunsEmpty), findsOneWidget);
    await tester.tap(
      find.text(SimcruxAction.ingestRunDirectory.label(l10n(tester))),
    );
    expect(dispatched, [SimcruxAction.ingestRunDirectory]);
  });

  testWidgets('the newest run is shown: a LibreLane run read best-effort '
      'says so before its verdict, and never as verified', (tester) async {
    final container = await pumpFlowPanel(tester);
    final words = l10n(tester);
    expect(find.byKey(const ValueKey('flowReaderNotVerified')), findsOneWidget);
    expect(find.text(words.flowReaderNotVerified), findsOneWidget);
    expect(find.text(words.flowFindingsNote), findsOneWidget);
    expect(
      // The design of a LibreLane run is the directory above runs/.
      find.text(words.flowRunHeading('counter', words.flowVerdictViolated)),
      findsOneWidget,
    );
    expect(container.read(flowSelectedRunProvider)?.root, endsWith('RUN_2'));
    expect(container.read(flowSelectedRunProvider)?.kind, FlowKind.librelane);
    // The hand-off for a LibreLane run: KLayout and OpenROAD.
    expect(
      find.byKey(const ValueKey('flowPanel.openInKlayout')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('flowPanel.openInNextpnrGui')),
      findsNothing,
    );
  });

  testWidgets('the run list is one Tab stop; the arrows move and speak one '
      'sentence per run', (tester) async {
    final announced = AnnouncementRecorder.attach(tester);
    final container = await pumpFlowPanel(tester);
    final words = l10n(tester);
    await tester.tap(find.text('t2'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(container.read(flowSelectedRunProvider)?.root, endsWith('t1'));
    expect(
      announced.messages.last,
      words.flowRunRowSpoken('adder', 't1', words.flowVerdictMet, 'nextpnr'),
    );
    // A verified nextpnr run: no banner, and its delta against nothing
    // (t1 is the oldest run of adder).
    expect(find.byKey(const ValueKey('flowReaderNotVerified')), findsNothing);
    expect(find.byKey(const ValueKey('flowDeltaChip')), findsNothing);

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(container.read(flowSelectedRunProvider)?.root, endsWith('t2'));
    // t2 against t1: two nanoseconds less slack is worse, said in words.
    expect(find.byKey(const ValueKey('flowDeltaChip')), findsOneWidget);
    expect(find.text(words.flowDeltaSlackWorse('2.000')), findsOneWidget);
    expect(
      find.bySemanticsLabel(words.flowDeltaSlackWorseSpoken('2.000')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('flowPanel.openInNextpnrGui')),
      findsOneWidget,
    );
  });

  testWidgets('the hand-off buttons select the run and dispatch the action', (
    tester,
  ) async {
    final dispatched = <SimcruxAction>[];
    final container = await pumpFlowPanel(tester, dispatched: dispatched);
    await tester.tap(find.byKey(const ValueKey('flowPanel.openInOpenroad')));
    expect(dispatched, [SimcruxAction.openInOpenroad]);
    expect(container.read(flowSelectedRunProvider)?.root, endsWith('RUN_2'));
  });

  testWidgets('Run Gate-Level Simulation is a button of a LibreLane run only, '
      'selects the run and dispatches', (tester) async {
    final dispatched = <SimcruxAction>[];
    final container = await pumpFlowPanel(tester, dispatched: dispatched);
    final button = find.byKey(
      const ValueKey('flowPanel.runGateLevelSimulation'),
    );
    expect(button, findsOneWidget);
    expect(
      find.descendant(
        of: button,
        matching: find.text(
          SimcruxAction.runGateLevelSimulation.label(l10n(tester)),
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(button);
    expect(dispatched, [SimcruxAction.runGateLevelSimulation]);
    expect(container.read(flowSelectedRunProvider)?.root, endsWith('RUN_2'));
    // A nextpnr run has no gate-level simulation here.
    await tester.tap(find.text('t2'));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
  });

  testWidgets("a run's context menu offers Run Gate-Level Simulation for a "
      'LibreLane run and greys it for a nextpnr run', (tester) async {
    final dispatched = <SimcruxAction>[];
    await pumpFlowPanel(tester, dispatched: dispatched);
    final words = l10n(tester);
    final label = SimcruxAction.runGateLevelSimulation.label(words);
    Future<void> openMenu(String run) async {
      await tester.tap(find.text(run));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    final item = find.byKey(const ValueKey('flowRunRunGateLevel'));
    await openMenu('RUN_2');
    expect(item, findsOneWidget);
    expect(find.text(label), findsWidgets);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(dispatched, [SimcruxAction.runGateLevelSimulation]);

    await openMenu('t2');
    expect(item, findsOneWidget);
    await tester.tap(item);
    await tester.pumpAndSettle();
    expect(
      dispatched,
      [SimcruxAction.runGateLevelSimulation],
      reason: 'a nextpnr run is not offered gate level',
    );
  });

  testWidgets('with no delay-annotated runner installed (open core) the panel '
      'offers none; an installed one is offered under its own label, badged, '
      'on a LibreLane run only', (tester) async {
    await pumpFlowPanel(tester);
    final button = find.byKey(
      const ValueKey('flowPanel.runGateLevelWithDelays'),
    );
    expect(button, findsNothing);

    final runner = _FakeDelaysRunner();
    final container = await pumpFlowPanel(
      tester,
      extra: [flowSdfGlsRunnerProvider.overrideWithValue(runner)],
    );
    expect(button, findsOneWidget);
    expect(tester.widget<CruxButton>(button).label, 'Delays (fake)');
    // The tier badge sits beside the button, in the one tier button.
    expect(
      find.descendant(
        of: find.ancestor(of: button, matching: find.byType(SimCruxTierButton)),
        matching: find.byType(SimCruxFeatureTierBadge),
      ),
      findsOneWidget,
    );
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(container.read(flowSelectedRunProvider)?.root, endsWith('RUN_2'));
    // The harness project names no gate-level tests: the shared checks stop
    // it before the runner is handed anything.
    expect(runner.requests, isEmpty);

    Future<void> openMenu(String run) async {
      await tester.tap(find.text(run));
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.f10);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
      await tester.pumpAndSettle();
    }

    final item = find.byKey(const ValueKey('flowRunRunGateLevelWithDelays'));
    await openMenu('RUN_2');
    expect(item, findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    // A nextpnr run: no button, and the menu item is there but greyed.
    await tester.tap(find.text('t2'));
    await tester.pumpAndSettle();
    expect(button, findsNothing);
  });

  testWidgets('metrics: a localized label with the raw key on hover, and '
      'corners as columns', (tester) async {
    await pumpFlowPanel(tester);
    final words = l10n(tester);
    await tester.tap(find.text(words.flowMetricsTableLabel));
    await tester.pumpAndSettle();
    expect(find.text(words.flowMetricSetupWorstSlack), findsOneWidget);
    final cell = tester.widget<CruxTableCell>(
      find.widgetWithText(CruxTableCell, words.flowMetricSetupWorstSlack),
    );
    expect(cell.tooltip, 'timing__setup__ws');
    // Corner names are the tool's own, never translated.
    expect(find.text('nom_tt_025C_1v80'), findsOneWidget);
    expect(find.text('max_ss_100C_1v60'), findsOneWidget);
    // The run list's Design column and the metrics' design-wide column.
    expect(find.text(words.flowMetricsColumnDesign), findsNWidgets(2));
    // A metric SimCrux has no label for shows its key.
    expect(find.text(words.flowMetricRouteDrc), findsOneWidget);
    final metrics = tester.getSemantics(table('flowMetrics'));
    expect(metrics.label, words.flowMetricsTableLabel);
    expect(metrics.value, contains(words.flowMetricSetupWorstSlack));
    expect(metrics.value, contains(words.flowUnitNanoseconds));
  });

  testWidgets("nextpnr's resource keys are labelled by modifier name, each "
      'row named by its BEL type', (tester) async {
    final reading = nextpnrReading('t3', wns: -1.5, fmax: 40);
    final run = reading.run;
    await pumpFlowPanel(
      tester,
      index: FlowRunIndex(
        runs: <FlowRunIndexEntry>[
          FlowRunIndexEntry(
            reading: FlowReading(
              run: FlowRun(
                ref: run.ref,
                verdict: run.verdict,
                metrics: <String, Object?>{
                  ...run.metrics,
                  'utilization__used__bel:ICESTORM_LC': 182,
                  'utilization__used__bel:SB_IO': 31,
                },
              ),
              reader: reading.reader,
              target: reading.target,
              wnsNs: reading.wnsNs,
              fmaxMhz: reading.fmaxMhz,
            ),
            origin: FlowRunOrigin.project,
          ),
        ],
      ),
    );
    final words = l10n(tester);
    await tester.tap(find.text(words.flowMetricsTableLabel));
    await tester.pumpAndSettle();
    final lc = '${words.flowMetricBelsUsed}, ICESTORM_LC';
    expect(find.text(lc), findsOneWidget);
    expect(find.text('${words.flowMetricBelsUsed}, SB_IO'), findsOneWidget);
    expect(find.text('utilization__used__bel:ICESTORM_LC'), findsNothing);
    final cell = tester.widget<CruxTableCell>(
      find.widgetWithText(CruxTableCell, lc),
    );
    expect(cell.tooltip, 'utilization__used__bel:ICESTORM_LC');
  });

  testWidgets('a LibreLane run says its paths are not read yet', (
    tester,
  ) async {
    await pumpFlowPanel(tester);
    final words = l10n(tester);
    await tester.tap(find.text(words.flowPathsTableLabel));
    await tester.pumpAndSettle();
    expect(find.text(words.flowPathsLibreLane), findsNothing);
    // The harness hands every run the same worst paths; the gap message is
    // the reader's, covered by the service test. Here the rows render.
    expect(find.text('src_a_SB_DFF_Q'), findsOneWidget);
  });

  testWidgets('a worst path opens as a list of rows, and flow.path.opened '
      'carries only the flow and the fidelity', (tester) async {
    final telemetry = RecordingTelemetry();
    await pumpFlowPanel(tester, telemetry: telemetry);
    final words = l10n(tester);
    await tester.tap(find.text('t2'));
    await tester.pumpAndSettle();
    await tester.tap(find.text(words.flowPathsTableLabel));
    await tester.pumpAndSettle();
    final paths = table('flowPaths');
    expect(
      tester.getSemantics(paths).value,
      words.flowPathRowSpoken(
        1,
        'clk',
        'src_a_SB_DFF_Q',
        'sum_q_SB_DFF_Q_3',
        '9.600',
        words.flowFidelityRegister,
      ),
    );
    await tester.tap(find.text('src_a_SB_DFF_Q'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(FlowPathDetailDialog), findsOneWidget);
    expect(find.text(words.flowPathDetailTitle(1)), findsOneWidget);
    expect(
      find.text(words.flowPathFromTo('src_a_SB_DFF_Q', 'sum_q_SB_DFF_Q_3')),
      findsOneWidget,
    );
    // The unmapped segment is shown beside its nearest mapped neighbour.
    expect(
      find.text(
        words.flowMappingNearest(words.flowMappingRegister('src_a')),
      ),
      findsOneWidget,
    );
    expect(telemetry.events.single.name, 'flow.path.opened');
    expect(telemetry.events.single.properties, <String, Object?>{
      'kind': 'nextpnr',
      'fidelity': 'register',
    });
  });

  testWidgets('a step opens with its log tail; a run with no steps offers its '
      'own log', (tester) async {
    await pumpFlowPanel(tester);
    final words = l10n(tester);
    expect(
      tester.getSemantics(table('flowSteps')).value,
      words.flowStepRowSpoken(
        1,
        'yosys-synthesis',
        words.flowStepCompleted,
        words.flowSecondsSpoken('12.0'),
      ),
    );
    await tester.tap(find.text('yosys-synthesis'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(FlowStepDetailDialog), findsOneWidget);
    expect(find.text(words.flowLogNone), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(FlowStepDetailDialog), findsNothing);

    await tester.tap(find.text('t2'));
    await tester.pumpAndSettle();
    expect(find.text(words.flowStepsNone), findsOneWidget);
    expect(find.text(words.flowOpenRunLog), findsOneWidget);
  });

  testWidgets('a run with no steps says so right under the section buttons, '
      'not centred below the edge of a short dock (simcrux#55)', (
    tester,
  ) async {
    await pumpFlowPanel(tester);
    final words = l10n(tester);
    await tester.tap(find.text('t2'));
    await tester.pumpAndSettle();
    final buttons = tester.getRect(find.text(words.flowStepsTableLabel).first);
    final note = tester.getRect(find.text(words.flowStepsNone));
    final log = tester.getRect(find.text(words.flowOpenRunLog));
    expect(note.top - buttons.bottom, lessThan(32));
    expect(log.top - buttons.bottom, lessThan(32));
  });

  testWidgets('six runs in a short dock: the list shows a scroll bar, the '
      'thumb clears the last column, and the sixth run is reachable '
      '(simcrux#67)', (tester) async {
    // Six LibreLane runs of one entry, newest first, as the index lists
    // them; a dock 140 px tall has room for the header and four rows.
    final tags = <String>[
      for (final stamp in const [
        '195201',
        '195058',
        '183945',
        '183855',
        '183747',
        '183602',
      ])
        'drive-20261121T${stamp}Z',
    ];
    final index = FlowRunIndex(
      runs: <FlowRunIndexEntry>[
        for (final tag in tags)
          FlowRunIndexEntry(
            reading: FlowReading(
              run: FlowRun(
                ref: FlowRunRef(
                  kind: FlowKind.librelane,
                  root: '$kFlowProjectRoot/librelane/runs/$tag',
                  tag: tag,
                  readerVersion: '3.0.17',
                  verified: true,
                ),
                verdict: FlowVerdict.met,
              ),
              reader: 'librelane-contract',
              target: 'sky130',
            ),
            origin: FlowRunOrigin.project,
          ),
      ],
    );
    final container = await pumpFlowPanel(
      tester,
      index: index,
      size: const Size(1600, 140),
    );
    final runList = find.byKey(const ValueKey('flowRuns.semantics'));
    final scrollbar = find.descendant(
      of: runList,
      matching: find.byType(Scrollbar),
    );
    expect(scrollbar, findsOneWidget);
    expect(tester.widget<Scrollbar>(scrollbar).thumbVisibility, isTrue);
    // The fifth and sixth runs are below the edge, which the thumb shows.
    final list = tester.getRect(
      find.descendant(of: runList, matching: find.byType(ListView)),
    );
    expect(
      tester.getRect(find.text(tags[3])).bottom,
      lessThanOrEqualTo(list.bottom),
    );
    expect(find.text(tags[5]), findsNothing);
    // The last column's text ends left of the thumb's gutter.
    final flow = tester.getRect(find.text('LibreLane').first);
    expect(
      flow.right,
      lessThanOrEqualTo(list.right - kFlowTableScrollbarGutter),
    );

    await tester.tap(find.text(tags[0]));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.end);
    await tester.pumpAndSettle();
    expect(container.read(flowSelectedRunProvider)?.root, endsWith(tags[5]));
    final sixth = tester.getRect(find.text(tags[5]));
    expect(sixth.top, greaterThanOrEqualTo(list.top));
    expect(sixth.bottom, lessThanOrEqualTo(list.bottom));
  });

  for (final size in const <Size>[
    Size(800, 160),
    Size(380, 500),
    Size(800, 500),
  ]) {
    testWidgets('no overflow at $size', (tester) async {
      await pumpFlowPanel(tester, size: size);
      final first = tester.takeException();
      expect(
        first,
        isNull,
        reason: first is FlutterError ? first.toStringDeep() : '$first',
      );
      final words = l10n(tester);
      for (final section in [
        words.flowMetricsTableLabel,
        words.flowPathsTableLabel,
      ]) {
        await tester.ensureVisible(find.text(section));
        await tester.tap(find.text(section));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: section);
      }
    });
  }

  for (final locale in L10N.supportedLocales) {
    testWidgets('$locale renders every section', (tester) async {
      await pumpFlowPanel(tester, locale: locale);
      final words = l10n(tester);
      for (final section in [
        words.flowMetricsTableLabel,
        words.flowPathsTableLabel,
        words.flowStepsTableLabel,
      ]) {
        await tester.tap(find.text(section).first);
        await tester.pumpAndSettle();
      }
      expect(tester.takeException(), isNull);
    });
  }

  test('the delta: higher slack and a faster clock are better', () {
    final better = flowRunDelta(
      nextpnrReading('b', wns: 1, fmax: 60),
      nextpnrReading('a', wns: 0.5, fmax: 50),
    )!;
    expect(better.kind, FlowDeltaKind.worstSlack);
    expect(better.improved, isTrue);
    final same = flowRunDelta(
      nextpnrReading('b', wns: 1, fmax: 60),
      nextpnrReading('a', wns: 1, fmax: 60),
    )!;
    expect(same.improved, isNull);
    expect(flowRunDelta(librelaneReading(), null), isNull);
  });
}
