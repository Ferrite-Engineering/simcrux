// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_ide_layout/crux_ide_layout_testing.dart';
import 'package:crux_io/crux_io.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/regression_trigger.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/enums/waveform_capture_policy.dart';
import 'package:simcrux/domain/interfaces/job_scheduler.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/formal_result_summary.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/suite.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/features/dashboard/providers/dashboard_providers.dart';
import 'package:simcrux/features/dashboard/providers/regression_runner.dart';
import 'package:simcrux/features/inspector/dialogs/log_viewer_dialog.dart';
import 'package:simcrux/features/inspector/providers/selected_test_provider.dart';
import 'package:simcrux/features/inspector/services/editor_launcher.dart';
import 'package:simcrux/features/inspector/services/editor_launcher_provider.dart';
import 'package:simcrux/features/inspector/widgets/inspector_actions.dart';
import 'package:simcrux/features/remote/services/debug_in_wavecrux_dispatcher.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

import '../../../support/answered_telemetry.dart';
import '../../../support/cxp_fake_dispatcher.dart';
import '../../../support/cxp_test_overrides.dart';

TestSpec _spec() {
  return TestSpec(
    id: 'smoke/pass_basic',
    name: 'pass_basic',
    suiteName: 'smoke',
    simulatorId: 'icarus',
    top: 'tb_pass_basic',
    sources: const ['/proj/tb_pass_basic.v'],
  );
}

SelectedTest _selection({TestSpec? spec, String? waveformPath}) {
  final result = TestResult(
    testId: 'smoke/pass_basic',
    runId: 'r1',
    status: TestStatus.pass,
    startedAt: DateTime.utc(2026, 5),
    finishedAt: DateTime.utc(2026, 5).add(const Duration(milliseconds: 50)),
    exitCode: 0,
    waveformPath: waveformPath,
  );
  return SelectedTest(
    row: DashboardRow(
      result: result,
      suiteName: 'smoke',
      simulatorId: 'icarus',
      testName: 'pass_basic',
    ),
    spec: spec,
  );
}

RegressionConfig _config(TestSpec spec) {
  return RegressionConfig(
    projectFilePath: '/proj/simcrux.yaml',
    schemaVersion: '1',
    suites: [
      Suite(name: 'smoke', tests: [spec]),
      // A second suite: re-running one test must not run this one.
      Suite(
        name: 'nightly',
        tests: [
          TestSpec(
            id: 'nightly/soak',
            name: 'soak',
            suiteName: 'nightly',
            simulatorId: 'icarus',
            top: 'tb_soak',
          ),
        ],
      ),
    ],
    simulatorBinaries: const {
      'icarus': SimulatorBinaryConfig(simulatorId: 'icarus'),
    },
  );
}

Future<void> _pump(
  WidgetTester tester,
  SelectedTest selection, {
  List<Override> overrides = const [],
  Locale locale = const Locale('en'),
  double? width,
}) async {
  Widget actions = InspectorActions(selection: selection);
  if (width != null) {
    actions = Align(
      alignment: Alignment.topLeft,
      child: SizedBox(width: width, child: actions),
    );
  }
  await tester.pumpWidget(
    ProviderScope(
      overrides: [...answeredTelemetryOverrides(), ...overrides],
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: const [
          L10N.delegate,
          cruxMaterialLocalizationsDelegate,
          GlobalWidgetsLocalizations.delegate,
          cruxCupertinoLocalizationsDelegate,
        ],
        supportedLocales: L10N.supportedLocales,
        home: Scaffold(body: actions),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

CruxButton _buttonWithLabel(WidgetTester tester, String label) {
  return tester.widget<CruxButton>(
    findCruxButton(label),
  );
}

SelectedTest _formal(Map<String, String> metrics, {String? waveformPath}) {
  final result = TestResult(
    testId: 'proofs/alu',
    runId: 'r1',
    status: TestStatus.fail,
    startedAt: DateTime.utc(2026, 10),
    finishedAt: DateTime.utc(2026, 10),
    waveformPath: waveformPath,
    metrics: metrics,
  );
  return SelectedTest(
    row: DashboardRow(
      result: result,
      suiteName: 'proofs',
      simulatorId: metrics['formal.tool'] ?? 'sby',
      testName: 'alu',
    ),
  );
}

void main() {
  group('formal hand-offs', () {
    testWidgets('an EQY row offers one WaveCrux hand-off per failing '
        'partition, and no Show in NetCrux', (tester) async {
      await _pump(
        tester,
        _formal(<String, String>{
          'formal.tool': 'eqy',
          'formal.verdict': 'FAIL',
          'formal.property.0.kind': 'partition',
          'formal.property.0.label': 'alu.r',
          'formal.property.0.status': 'counterexample',
          'formal.property.0.trace': 'strategies/alu.r/sby/alu.r/trace.vcd',
          'formal.property.1.kind': 'partition',
          'formal.property.1.label': 'alu.y',
          'formal.property.1.status': 'proved',
          'formal.property.2.kind': 'partition',
          'formal.property.2.label': 'alu.z',
          'formal.property.2.status': 'counterexample',
          'formal.property.2.trace': 'strategies/alu.z/sby/alu.z/trace.vcd',
        }, waveformPath: '/w/strategies/alu.r/sby/alu.r/trace.vcd'),
      );
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      expect(
        findCruxButton(l10n.inspectorActionDebugPartitionInWavecrux('alu.r')),
        findsOneWidget,
      );
      expect(
        findCruxButton(l10n.inspectorActionDebugPartitionInWavecrux('alu.z')),
        findsOneWidget,
      );
      expect(
        findCruxButton(l10n.inspectorActionDebugPartitionInWavecrux('alu.y')),
        findsNothing,
      );
      expect(findCruxButton(l10n.inspectorActionShowInNetcrux), findsNothing);
    });

    testWidgets('an sby row with a failing property offers Show in NetCrux, '
        'free and without a badge', (tester) async {
      await _pump(
        tester,
        _formal(<String, String>{
          'formal.tool': 'sby',
          'formal.verdict': 'FAIL',
          'formal.property.0.kind': 'ASSERT',
          'formal.property.0.location': 'fifo.sv:38.3-38.9',
          'formal.property.0.status': 'counterexample',
          'formal.property.0.reads': 'fifo.count,fifo.rst',
        }),
      );
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      expect(findCruxButton(l10n.inspectorActionShowInNetcrux), findsOneWidget);
      expect(find.text('Pro'), findsNothing);
    });

    group('Show in NetCrux when a signal exists only under ifdef FORMAL', () {
      // SymbiYosys reads the source with FORMAL defined, so the failing
      // property reads `f_wait`; NetCrux reads it without, so its netlist has
      // no `f_wait` and declines it. The click used to stop there.
      const notInDesign = 'the element was not found in the open design';
      final failing = <String, String>{
        'formal.tool': 'sby',
        'formal.verdict': 'FAIL',
        'formal.property.0.kind': 'ASSERT',
        'formal.property.0.location': 'handshake_imm.sv:45.15-45.38',
        'formal.property.0.status': 'counterexample',
        'formal.property.0.reads':
            'handshake_imm.f_wait,handshake_imm.valid,handshake_imm.ready',
      };

      List<String> sentPaths(FakeCrossProbeDispatcher fake) => <String>[
        for (final (_, selection) in fake.sent)
          '${selection!.candidates.single.kind.name}:${selection.candidates.single.path}',
      ];

      testWidgets('selects the next signal NetCrux has, and stops there', (
        tester,
      ) async {
        final fake = FakeCrossProbeDispatcher(
          answer: (selection) =>
              selection!.candidates.single.path == 'handshake_imm.valid'
              ? const CrossProbeOutcome(CrossProbeOutcomeKind.sent)
              : const CrossProbeOutcome(
                  CrossProbeOutcomeKind.refused,
                  reason: notInDesign,
                ),
        );
        await _pump(
          tester,
          _formal(failing),
          overrides: <Override>[
            ...simcruxCxpTestOverrides(
              running: true,
              peers: <PeerIdentity>[cxpTestPeer('netcrux')],
            ),
            cxpFakeDispatcherOverride(fake),
          ],
        );
        final l10n = L10N.of(tester.element(find.byType(Scaffold)));
        await tester.tap(findCruxButton(l10n.inspectorActionShowInNetcrux));
        await tester.pumpAndSettle();

        expect(sentPaths(fake), <String>[
          'signal:handshake_imm.f_wait',
          'signal:handshake_imm.valid',
        ]);
        expect(find.byKey(const ValueKey('crossProbeOutcome')), findsNothing);
      });

      testWidgets('with none of them, offers the property and, when that is '
          'declined too, says the signals are not in the design', (
        tester,
      ) async {
        final fake = FakeCrossProbeDispatcher(
          kind: CrossProbeOutcomeKind.refused,
          reason: notInDesign,
        );
        await _pump(
          tester,
          _formal(<String, String>{
            ...failing,
            'formal.property.0.reads':
                'handshake_imm.f_wait,handshake_imm.f_done,'
                'handshake_imm.f_idle,handshake_imm.f_last',
          }),
          overrides: <Override>[
            ...simcruxCxpTestOverrides(
              running: true,
              peers: <PeerIdentity>[cxpTestPeer('netcrux')],
            ),
            cxpFakeDispatcherOverride(fake),
          ],
        );
        final l10n = L10N.of(tester.element(find.byType(Scaffold)));
        await tester.tap(findCruxButton(l10n.inspectorActionShowInNetcrux));
        await tester.pumpAndSettle();

        expect(sentPaths(fake), <String>[
          'signal:handshake_imm.f_wait',
          'signal:handshake_imm.f_done',
          'signal:handshake_imm.f_idle',
          'signal:handshake_imm.f_last',
          'property:handshake_imm.sv:45',
        ]);
        final message = tester.widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('crossProbeOutcome')),
            matching: find.byType(Text),
          ),
        );
        expect(
          message.data,
          'Cross-probe to NetCrux: '
          '${l10n.inspectorShowInNetcruxNoneInDesign('handshake_imm.f_wait, handshake_imm.f_done, handshake_imm.f_idle, \u2026')}',
        );
        expect(message.data, contains('ifdef FORMAL'));
        expect(message.data, isNot(contains(notInDesign)));
      });

      testWidgets('the property is offered when no signal was recorded, and '
          "its decline is NetCrux's own words", (tester) async {
        final fake = FakeCrossProbeDispatcher(
          kind: CrossProbeOutcomeKind.refused,
          reason: 'the property reads no signal here',
        );
        await _pump(
          tester,
          _formal(
            <String, String>{...failing}..remove('formal.property.0.reads'),
          ),
          overrides: <Override>[
            ...simcruxCxpTestOverrides(
              running: true,
              peers: <PeerIdentity>[cxpTestPeer('netcrux')],
            ),
            cxpFakeDispatcherOverride(fake),
          ],
        );
        final l10n = L10N.of(tester.element(find.byType(Scaffold)));
        await tester.tap(findCruxButton(l10n.inspectorActionShowInNetcrux));
        await tester.pumpAndSettle();

        expect(sentPaths(fake), <String>['property:handshake_imm.sv:45']);
        expect(
          find.text(
            'Cross-probe to NetCrux: the property reads no signal here',
          ),
          findsOneWidget,
        );
      });
    });

    testWidgets('a simulation row offers neither', (tester) async {
      await _pump(tester, _selection(spec: _spec()));
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      expect(findCruxButton(l10n.inspectorActionShowInNetcrux), findsNothing);
      expect(
        findCruxButton(l10n.inspectorActionDebugInWavecrux),
        findsOneWidget,
      );
    });
  });

  group('InspectorActions', () {
    testWidgets('renders every localized action button', (tester) async {
      await _pump(tester, _selection(spec: _spec()));
      expect(tester.takeException(), isNull);
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      expect(findCruxButton(l10n.inspectorActionOpenFullLog), findsOneWidget);
      expect(findCruxButton(l10n.inspectorActionRerun), findsOneWidget);
      expect(
        findCruxButton(l10n.inspectorActionRerunWithWaveform),
        findsOneWidget,
      );
      expect(findCruxButton(l10n.inspectorActionOpenSource), findsOneWidget);
      expect(
        findCruxButton(l10n.inspectorActionDebugInWavecrux),
        findsOneWidget,
      );
    });

    testWidgets('in a narrow panel every label stays on one line, and a cut '
        'label has its full text as a tooltip', (tester) async {
      final selection = _selection(spec: _spec());
      await _pump(tester, selection, width: 800);
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      final labels = <String>[
        l10n.inspectorActionOpenFullLog,
        l10n.inspectorActionRerun,
        l10n.inspectorActionRerunWithWaveform,
        l10n.inspectorActionOpenSource,
        l10n.inspectorActionDebugInWavecrux,
      ];
      final oneLine = <String, double>{
        for (final label in labels)
          label: tester.getSize(findCruxButton(label)).height,
      };
      final tooltipsWhenWide = find.byType(Tooltip).evaluate().length;

      await _pump(tester, selection, width: 150);
      expect(tester.takeException(), isNull);
      for (final label in labels) {
        expect(
          tester.getSize(findCruxButton(label)).height,
          oneLine[label],
          reason: '$label wrapped',
        );
      }
      expect(
        find.byType(Tooltip).evaluate().length,
        greaterThan(tooltipsWhenWide),
        reason: 'a cut label carries its full text',
      );
      expect(
        find.byTooltip(l10n.inspectorActionRerunWithWaveform),
        findsOneWidget,
      );
    });

    testWidgets('disables Open Source when the selection has no spec', (
      tester,
    ) async {
      await _pump(tester, _selection());
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      expect(
        _buttonWithLabel(tester, l10n.inspectorActionOpenSource).onPressed,
        isNull,
      );
      // With a spec the same button is wired up.
      await _pump(tester, _selection(spec: _spec()));
      expect(
        _buttonWithLabel(tester, l10n.inspectorActionOpenSource).onPressed,
        isNotNull,
      );
    });

    testWidgets('a failed Open Source names the editor command to fix', (
      tester,
    ) async {
      // It used to fail silently, which looked like a dead button.
      await _pump(
        tester,
        _selection(spec: _spec()),
        overrides: [
          editorLauncherProvider.overrideWithValue(
            EditorLauncher(
              template: 'emacsclient -n +{line}:{column} {file}',
              processStarter: (executable, args) => throw ProcessException(
                executable,
                args,
                'not found',
                2,
              ),
              spawnHost: const SpawnHost(windows: false, exists: _noFile),
              extraSearchDirs: const <String>[],
            ),
          ),
        ],
      );
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      await tester.tap(findCruxButton(l10n.inspectorActionOpenSource));
      await tester.pump();
      expect(
        find.text(l10n.inspectorOpenSourceFailed('emacsclient')),
        findsOneWidget,
      );
    });

    testWidgets('Open full log opens the log viewer dialog', (tester) async {
      await _pump(tester, _selection(spec: _spec()));
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      await tester.tap(findCruxButton(l10n.inspectorActionOpenFullLog));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byType(LogViewerDialog), findsOneWidget);
      // No result store is published in this test, so the dialog shows
      // its localized empty state.
      expect(find.text(l10n.logViewerEmpty), findsOneWidget);
    });

    testWidgets(
      'Debug in WaveCrux without a captured waveform shows the '
      'no-waveform snackbar',
      (tester) async {
        await _pump(tester, _selection(spec: _spec()));
        final l10n = L10N.of(tester.element(find.byType(Scaffold)));
        await tester.tap(findCruxButton(l10n.inspectorActionDebugInWavecrux));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(find.byType(SnackBar), findsOneWidget);
        expect(find.text(l10n.debugInWavecruxNoWaveform), findsOneWidget);
        // Let the snackbar's dismissal timer elapse so the test ends
        // without pending timers.
        await tester.pump(const Duration(seconds: 6));
        await tester.pumpAndSettle();
      },
    );

    testWidgets('Debug in WaveCrux on a SymbiYosys row suggests the design '
        'scope of the trace, not the task name', (tester) async {
      final dir = Directory.systemTemp.createTempSync('simcrux_dbg_');
      addTearDown(() => dir.deleteSync(recursive: true));
      final trace = File('${dir.path}/trace.vcd')
        ..writeAsStringSync(
          '\$var event 1 " smt_clock \$end\n'
          '\$scope module handshake_slang \$end\n'
          '\$var wire 1 # ack \$end\n'
          '\$upscope \$end\n'
          '\$enddefinitions \$end\n',
        );
      final dispatcher = _RecordingDispatcher();
      // The importer's `top:` for the task `prove_bug`.
      final spec = TestSpec(
        id: 'ack_handshake/prove_bug',
        name: 'prove_bug',
        suiteName: 'ack_handshake',
        simulatorId: 'sby',
        top: 'prove_bug',
      );
      final selection = SelectedTest(
        row: DashboardRow(
          result: TestResult(
            testId: 'ack_handshake/prove_bug',
            runId: 'r1',
            status: TestStatus.fail,
            startedAt: DateTime.utc(2026, 11),
            finishedAt: DateTime.utc(2026, 11),
            waveformPath: trace.path,
            metrics: const <String, String>{
              'formal.tool': 'sby',
              'formal.verdict': 'FAIL',
            },
          ),
          suiteName: 'ack_handshake',
          simulatorId: 'sby',
          testName: 'prove_bug',
        ),
        spec: spec,
      );
      await _pump(
        tester,
        selection,
        overrides: [
          debugInWaveCruxDispatcherProvider.overrideWith(dispatcher.bind),
        ],
      );
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      // The trace header is read from disk, which fake async never completes.
      await tester.runAsync(() async {
        await tester.tap(findCruxButton(l10n.inspectorActionDebugInWavecrux));
        await Future<void>.delayed(const Duration(milliseconds: 300));
      });
      await tester.pump();
      expect(dispatcher.suggestedSignals, <String>['handshake_slang.*']);
      expect(dispatcher.topModule, 'handshake_slang');
      await tester.pump(const Duration(seconds: 6));
      await tester.pumpAndSettle();
    });

    testWidgets('Re-run submits only the selected test, not every suite', (
      tester,
    ) async {
      final spec = _spec();
      final runner = _RecordingRunner();
      await _pump(
        tester,
        _selection(spec: spec),
        overrides: [
          activeConfigProvider.overrideWith(
            () => _StubActiveConfigNotifier(_config(spec)),
          ),
          regressionRunnerProvider.overrideWith(() => runner),
        ],
      );
      final l10n = L10N.of(tester.element(find.byType(Scaffold)));
      await tester.tap(findCruxButton(l10n.inspectorActionRerun));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(
        runner.started,
        isEmpty,
        reason:
            'start() submits every suite and replaces the active config; '
            'a one-test re-run must not go through it',
      );
      expect(runner.submitted, hasLength(1));
      expect(runner.concurrencies, [1]);
      final submitted = runner.submitted.single;
      expect(submitted.map((t) => t.id), ['smoke/pass_basic']);
      expect(
        submitted.single.waveform.capture,
        spec.waveform.capture,
        reason: 'plain re-run must not alter the waveform policy',
      );
    });

    testWidgets(
      'Re-run with waveform forces the always-capture policy',
      (tester) async {
        final spec = _spec();
        final runner = _RecordingRunner();
        await _pump(
          tester,
          _selection(spec: spec),
          overrides: [
            activeConfigProvider.overrideWith(
              () => _StubActiveConfigNotifier(_config(spec)),
            ),
            regressionRunnerProvider.overrideWith(() => runner),
          ],
        );
        final l10n = L10N.of(tester.element(find.byType(Scaffold)));
        await tester.tap(findCruxButton(l10n.inspectorActionRerunWithWaveform));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(runner.started, isEmpty);
        final rerunSpec = runner.submitted.single.single;
        expect(rerunSpec.id, 'smoke/pass_basic');
        expect(rerunSpec.waveform.capture, WaveformCapturePolicy.always);
        expect(rerunSpec.waveform.format, spec.waveform.format);
      },
    );

    testWidgets('locale sweep renders without exceptions', (tester) async {
      for (final locale in const [
        Locale('en'),
        Locale('zh', 'CN'),
        Locale('zh'),
        Locale('ja'),
        Locale('ko'),
      ]) {
        await _pump(tester, _selection(spec: _spec()), locale: locale);
        expect(tester.takeException(), isNull, reason: '$locale');
      }
    });
  });
}

/// Records what the inspector hands the dispatcher instead of opening a
/// socket to a peer.
class _RecordingDispatcher {
  List<String>? suggestedSignals;
  String? topModule;

  DebugInWaveCruxDispatcher bind(Ref ref) =>
      _BoundDispatcher(ref: ref, owner: this);
}

class _BoundDispatcher extends DebugInWaveCruxDispatcher {
  _BoundDispatcher({required super.ref, required this.owner});

  final _RecordingDispatcher owner;

  @override
  Future<DebugInWaveCruxResult> dispatch({
    required String? waveformPath,
    String? displayName,
    List<String> suggestedSignals = const <String>[],
    String? designId,
    String? topModule,
    TestResult? result,
    FormalPartitionRow? partition,
    Duration ackTimeout = const Duration(seconds: 5),
  }) async {
    owner
      ..suggestedSignals = suggestedSignals
      ..topModule = topModule;
    return DebugInWaveCruxResult(
      outcome: DebugInWaveCruxOutcome.dispatched,
      waveformPath: waveformPath,
    );
  }
}

/// [ActiveConfigNotifier] stub that materializes with a fixed config
/// so the re-run action can find the suite to replace.
class _StubActiveConfigNotifier extends ActiveConfigNotifier {
  _StubActiveConfigNotifier(this._config);
  final RegressionConfig? _config;

  @override
  RegressionConfig? build() => _config;
}

/// [RegressionRunner] stub that records `start` and `submitSpecs`
/// invocations instead of scheduling real simulator jobs.
class _RecordingRunner extends RegressionRunner {
  final List<RegressionConfig> started = <RegressionConfig>[];
  final List<List<TestSpec>> submitted = <List<TestSpec>>[];
  final List<int> concurrencies = <int>[];

  @override
  Future<void> start(
    RegressionConfig config, {
    int concurrency = 4,
    RegressionTrigger trigger = RegressionTrigger.manual,
  }) async {
    started.add(config);
    concurrencies.add(concurrency);
  }

  @override
  Future<void> submitSpecs(
    List<TestSpec> specs, {
    int concurrency = 4,
    RegressionTrigger trigger = RegressionTrigger.manual,
    JobScheduler Function(JobScheduler inner)? wrapScheduler,
  }) async {
    submitted.add(specs);
    concurrencies.add(concurrency);
  }
}

bool _noFile(String _) => false;
