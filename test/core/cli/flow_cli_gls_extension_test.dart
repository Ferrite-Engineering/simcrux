// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/core/cli/flow_cli.dart';
import 'package:simcrux/core/cli/gls_cli_extension.dart';
import 'package:simcrux/domain/interfaces/job_scheduler.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/services/flow/gate_level/gls_result.dart';
import 'package:simcrux/services/flow/gate_level/gls_run_info.dart';
import 'package:simcrux/services/flow/gate_level/gls_runner.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

import '../../support/gls_support.dart';

/// An edition's `flow gls` extension, scripted: records each call.
class _Extension implements GlsCliExtension {
  _Extension({this.refuse, this.delayFile});

  final int? refuse;
  final String? delayFile;
  final List<String> calls = <String>[];
  List<GlsResultView> reported = const <GlsResultView>[];

  @override
  void addOptions(ArgParser parser) =>
      parser.addFlag('extra', negatable: false);

  @override
  bool appliesTo(ArgResults results) => results.flag('extra');

  @override
  Future<int?> admit(ArgResults results) async {
    calls.add('admit');
    return refuse;
  }

  @override
  Future<GlsCliPrepared> prepare(
    ArgResults results,
    GlsRunInfo info,
    GlsOptions options,
  ) async {
    calls.add('prepare');
    return GlsCliPrepared.run(
      GlsOptions(
        netlist: options.netlist,
        strictX: options.strictX,
        clock: options.clock,
        tests: options.tests,
        delayFile: delayFile,
      ),
    );
  }

  @override
  JobScheduler wrapInner(JobScheduler inner) {
    calls.add('wrap');
    return inner;
  }

  @override
  Future<int> report({
    required ArgResults results,
    required GlsRunInfo info,
    required List<TestResult> finished,
    required List<GlsResultView> views,
    int? interrupted,
  }) async {
    calls.add('report');
    reported = views;
    return 42;
  }
}

void main() {
  late Directory tmp;
  late String run;
  late String project;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('flow_gls_ext_');
    run = p.join(tmp.path, 'run');
    Directory(run).createSync();
    final mac = p.absolute('$kGlFixtures/mac');
    project = p.join(tmp.path, 'simcrux.yaml');
    File(project).writeAsStringSync('''
version: "1"
suites:
  mac:
    tests:
      - name: plain
        simulator: icarus
        top: tb
        sources: [$mac/dut.v, $mac/tb.v]
        defines: {OUT: '"mac.txt"'}
''');
    writeMacRun(run: run, pdkParent: tmp.path);
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<({int code, FakeGlsInner inner, List<String> out})> gls(
    _Extension? extension,
    List<String> args,
  ) async {
    final out = <String>[];
    final inner = FakeGlsInner(
      (_) => glsPass(),
      onRun: glsVcdWriter(rtl: 'rtl_x', gate: 'gate_x'),
    );
    final code =
        await FlowCli(
          stdoutSink: out.add,
          stderrSink: (_) {},
          driverRegistry: SimulatorDriverRegistry(const {}),
          schedulerFactory: (_) => inner,
          glsScratchRoot: () => p.join(tmp.path, 'scratch'),
          environment: () => <String, String>{'HOME': tmp.path},
          glsExtension: extension,
        ).run(<String>[
          'gls',
          run,
          '--project',
          project,
          '--test',
          'plain',
          ...args,
        ]);
    return (code: code, inner: inner, out: out);
  }

  test('without its flag the extension is never called and the functional '
      'simulation runs as it does without one', () async {
    final extension = _Extension();
    final r = await gls(extension, <String>['--json']);
    expect(r.code, 0);
    expect(extension.calls, isEmpty);
    expect(r.inner.submitted.last.extraCompileArgs, isEmpty);
  });

  test('with its flag: admitted, prepared, wrapped and reported, in that '
      'order, and the options it prepared are the ones that run', () async {
    final sdf = p.join(run, 'final', 'sdf', 'nom', 'dut__nom.sdf');
    Directory(p.dirname(sdf)).createSync(recursive: true);
    File(sdf).writeAsStringSync('(DELAYFILE)\n');
    final extension = _Extension(delayFile: sdf);
    final r = await gls(extension, <String>['--extra']);
    expect(r.code, 42);
    expect(extension.calls, <String>['admit', 'prepare', 'wrap', 'report']);
    expect(
      r.inner.submitted.last.extraCompileArgs,
      GlsPlanner.delayCompileArgs,
    );
    expect(extension.reported.single.annotated, isTrue);
    expect(r.out, isEmpty, reason: 'the extension writes its own report');
  });

  test('a refusal at admission ends the command with its code before any '
      'project, run or engine work', () async {
    final extension = _Extension(refuse: 77);
    final r = await gls(extension, <String>['--extra']);
    expect(r.code, 77);
    expect(extension.calls, <String>['admit']);
    expect(r.inner.submitted, isEmpty);
  });

  test('--models liberty meeting the delay-file extension is a usage error, '
      'before anything runs', () async {
    final extension = _Extension(delayFile: p.join(run, 'x.sdf'));
    final r = await gls(extension, <String>['--extra', '--models', 'liberty']);
    expect(r.code, 64);
    expect(extension.calls, isNot(contains('prepare')));
    expect(r.inner.submitted, isEmpty);
  });

  test(
    '--models liberty on a run that records no Liberty: not run, '
    'models_missing, and the JSON says which models were asked for',
    () async {
      final r = await gls(null, <String>['--models', 'liberty', '--json']);
      expect(r.code, 2);
      final json = jsonDecode(r.out.join('\n')) as Map<String, dynamic>;
      final t = (json['tests'] as List).single as Map<String, dynamic>;
      expect(t['outcome'], 'not_run');
      expect(t['reason'], 'models_missing');
      expect(t['reason_detail'], 'liberty_not_recorded');
      expect(t['models'], 'liberty');
      expect(r.inner.submitted, isEmpty);
    },
  );

  test('the text line names the closed detail beside models_missing', () async {
    final r = await gls(null, <String>['--models', 'liberty']);
    expect(r.code, 2);
    expect(
      r.out,
      contains('gls/mac/plain: not_run (models_missing: liberty_not_recorded)'),
    );
  });

  test('with two LibreLane entries and no --entry, the run takes the gls: '
      'block of the entry whose runs/ holds it (simcrux#69)', () async {
    final mac = p.absolute('$kGlFixtures/mac');
    final owned = p.join(tmp.path, 'librelane', 'runs', 'drive-1');
    Directory(owned).createSync(recursive: true);
    writeMacRun(run: owned, pdkParent: tmp.path);
    File(
      p.join(tmp.path, 'librelane', 'config.yaml'),
    ).writeAsStringSync('DESIGN_NAME: dut\n');
    File(
        p.join(tmp.path, 'other', 'config.yaml'),
      )
      ..createSync(recursive: true)
      ..writeAsStringSync('DESIGN_NAME: dut\n');
    final two = p.join(tmp.path, 'two.simcrux.yaml');
    File(two).writeAsStringSync('''
version: "1"
suites:
  mac:
    tests:
      - name: plain
        simulator: icarus
        top: tb
        sources: [$mac/dut.v, $mac/tb.v]
        defines: {OUT: '"mac.txt"'}
flow:
  entries:
    - name: other_entry
      kind: librelane
      config: other/config.yaml
      gls:
        tests: [nothing_by_this_name]
    - name: adder_sky130
      kind: librelane
      config: librelane/config.yaml
      tag_prefix: drive
      gls:
        tests: [plain]
''');
    final inner = FakeGlsInner(
      (_) => glsPass(),
      onRun: glsVcdWriter(rtl: 'rtl_x', gate: 'gate_x'),
    );
    final code = await FlowCli(
      stdoutSink: (_) {},
      stderrSink: (_) {},
      driverRegistry: SimulatorDriverRegistry(const {}),
      schedulerFactory: (_) => inner,
      glsScratchRoot: () => p.join(tmp.path, 'scratch'),
      environment: () => <String, String>{'HOME': tmp.path},
    ).run(<String>['gls', owned, '--project', two, '--json']);
    expect(code, 0);
    expect(inner.submitted, isNotEmpty);
  });

  test(
    'a malformed line is usage, 64, before the extension is asked',
    () async {
      final extension = _Extension(refuse: 77);
      final r = await gls(extension, <String>['--extra', '--bogus']);
      expect(r.code, 64);
      expect(extension.calls, isEmpty);
    },
  );
}
