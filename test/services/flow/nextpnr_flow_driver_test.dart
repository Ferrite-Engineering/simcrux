// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crux_flow/crux_flow.dart';
import 'package:crux_yosys/crux_yosys.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/interfaces/simulator_driver.dart';
import 'package:simcrux/domain/models/flow_config.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/services/flow/flow_metric_keys.dart';
import 'package:simcrux/services/flow/flow_process_driver.dart';
import 'package:simcrux/services/flow/flow_run_importer.dart';
import 'package:simcrux/services/flow/nextpnr_flow_driver.dart';

import 'flow_fakes.dart';

/// The nextpnr driver against scripted processes: the verdict is the
/// report's (a fixture report the fake nextpnr leaves), never the exit code;
/// the run directory is fresh and inside the project; nothing is deleted.
void main() {
  const fixtures = 'verification/fixtures/flow/nextpnr';
  late Directory project;
  late Directory work;

  setUp(() {
    project = Directory.systemTemp.createTempSync('flow_nextpnr_proj_');
    work = Directory.systemTemp.createTempSync('flow_nextpnr_work_');
  });
  tearDown(() {
    project.deleteSync(recursive: true);
    work.deleteSync(recursive: true);
  });

  FlowEntry entry({
    NextpnrFamily family = NextpnrFamily.ice40,
    String device = 'up5k',
    String? package = 'sg48',
    String? constraints,
    double? freq = 12,
    bool detailed = false,
    FlowFusesocConfig? fusesoc,
    List<String> includeDirs = const <String>[],
    Map<String, String> defines = const <String, String>{},
  }) => FlowEntry(
    name: 'adder',
    kind: FlowKind.nextpnr,
    family: fusesoc == null ? family : null,
    device: fusesoc == null ? device : null,
    package: fusesoc == null ? package : null,
    constraints: constraints,
    top: fusesoc == null ? 'path_adder' : null,
    sources: fusesoc == null
        ? <String>[p.join(project.path, 'path_adder.v')]
        : const <String>[],
    freqMhz: fusesoc == null ? freq : null,
    detailedTiming: detailed,
    fusesoc: fusesoc,
    includeDirs: includeDirs,
    defines: defines,
    projectRoot: project.resolveSymbolicLinksSync(),
  );

  TestSpec specFor(FlowEntry e) => const FlowRunImporter().specFor(e);

  NextpnrFlowDriver driver(
    FlowSpawnRecorder recorder, {
    YosysRunResult? synth,
    FakeYosysRunner? yosys,
  }) {
    final runner =
        yosys ??
        FakeYosysRunner(
          synth ??
              const YosysRunSuccess(
                rawJson: '{"modules": {}}',
                stdout: '',
                stderr: '',
              ),
        );
    return NextpnrFlowDriver(
      launcher: recorder.launch,
      yosysRunnerFor: (_) => runner,
      clock: () => DateTime.utc(2026, 10, 21, 12),
    );
  }

  /// Plays nextpnr: copies a fixture's report and log into the run
  /// directory (its working directory), then exits with [exit].
  FakeFlowProcess Function(FlowSpawn) nextpnrLeaving(
    String? fixture, {
    int exit = 0,
  }) => (spawn) {
    if (fixture != null) {
      for (final name in const ['report.json', 'pnr.log']) {
        File(
          '$fixtures/$fixture/$name',
        ).copySync(p.join(spawn.cwd!, name));
      }
    }
    return FakeFlowProcess(exit: exit);
  };

  Future<TestExecutionFinished> runOnce(
    NextpnrFlowDriver d,
    TestSpec spec, {
    SimulatorBinaryConfig? config,
  }) async {
    final binary =
        config ?? const SimulatorBinaryConfig(simulatorId: 'nextpnr');
    final compiled = await d.compile(
      CompileRequest(
        test: spec,
        workingDirectory: work.path,
        binaryConfig: binary,
      ),
    );
    expect(compiled.success, isTrue);
    return await finishedOf(
      d.execute(
        ExecuteRequest(
          test: spec,
          workingDirectory: work.path,
          compileResult: compiled,
          binaryConfig: binary,
        ),
      ),
    );
  }

  group('verdict from the report, never the exit code', () {
    test('exit 1 with a violated report is violated', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_violated', exit: 1),
      );
      final finished = await runOnce(driver(recorder), specFor(entry()));
      expect(finished.metrics[FlowMetricKeys.verdict], 'violated');
      expect(finished.status, TestStatus.fail);
      expect(finished.metrics[FlowMetricKeys.processExitCode], '1');
      expect(finished.failureMessage, contains('findings, not signoff'));
    });

    test('exit 0 with a met report is met', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      final finished = await runOnce(driver(recorder), specFor(entry()));
      expect(finished.metrics[FlowMetricKeys.verdict], 'met');
      expect(finished.status, TestStatus.pass);
      expect(finished.metrics[FlowMetricKeys.wnsPs], isNotNull);
      expect(finished.metrics[FlowMetricKeys.fmaxMhz], isNotNull);
    });

    test('exit 0 with no report is notRun', () async {
      final recorder = FlowSpawnRecorder(onSpawn: nextpnrLeaving(null));
      final finished = await runOnce(driver(recorder), specFor(entry()));
      expect(finished.metrics[FlowMetricKeys.verdict], 'not_run');
      expect(finished.status, TestStatus.fail);
    });

    test('exit 1 with a met report is still met', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met', exit: 1),
      );
      final finished = await runOnce(driver(recorder), specFor(entry()));
      expect(finished.metrics[FlowMetricKeys.verdict], 'met');
    });
  });

  group('the command line', () {
    test('ice40: device, package, pcf, json, freq, report, write, log', () {
      const job = NextpnrJob(runDir: '/r', tag: 't');
      expect(
        NextpnrFlowDriver.nextpnrArgs(
          entry(constraints: '/p/board.pcf', detailed: true),
          job,
        ),
        <String>[
          '--up5k',
          '--package',
          'sg48',
          '--pcf',
          '/p/board.pcf',
          '--json',
          job.netlist,
          '--freq',
          '12',
          '--report',
          job.report,
          '--detailed-timing-report',
          '--write',
          job.post,
          '--log',
          job.log,
        ],
      );
    });

    test('ecp5 takes an lpf; gowin and gatemate go through himbaechel', () {
      const job = NextpnrJob(runDir: '/r', tag: 't');
      expect(
        NextpnrFlowDriver.nextpnrArgs(
          entry(
            family: NextpnrFamily.ecp5,
            device: '25k',
            package: 'CABGA256',
            constraints: '/p/b.lpf',
          ),
          job,
        ).take(5),
        ['--25k', '--package', 'CABGA256', '--lpf', '/p/b.lpf'],
      );
      expect(
        NextpnrFlowDriver.nextpnrArgs(
          entry(
            family: NextpnrFamily.gowin,
            device: 'GW1NR-LV9QN88PC6/I5',
            package: null,
            constraints: '/p/b.cst',
          ),
          job,
        ).take(4),
        ['--device', 'GW1NR-LV9QN88PC6/I5', '--vopt', 'cst=/p/b.cst'],
      );
      expect(NextpnrFamily.gatemate.binary, 'nextpnr-himbaechel');
      expect(
        NextpnrFlowDriver.synthCommand(entry(family: NextpnrFamily.gatemate)),
        'synth_gatemate -top path_adder -luttree',
      );
    });

    test('synthesis is synth_<family> through the Yosys runner', () async {
      final yosys = FakeYosysRunner(
        const YosysRunSuccess(rawJson: '{}', stdout: '', stderr: ''),
      );
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      await runOnce(driver(recorder, yosys: yosys), specFor(entry()));
      final request = yosys.requests.single;
      expect(request.extraCommands, ['synth_ice40 -top path_adder']);
      expect(request.topModule, 'path_adder');
      expect(request.includePaths, isEmpty);
      expect(request.defines, isEmpty);
      expect(recorder.spawns.single.executable, 'nextpnr-ice40');
    });

    test(
      "synthesis reads the entry's include directories and defines",
      () async {
        final yosys = FakeYosysRunner(
          const YosysRunSuccess(rawJson: '{}', stdout: '', stderr: ''),
        );
        final recorder = FlowSpawnRecorder(
          onSpawn: nextpnrLeaving('path_ice40_met'),
        );
        final hdl = p.join(project.path, 'hdl');
        final spaced = p.join(project.path, 'hdl', 'arith dir');
        await runOnce(
          driver(recorder, yosys: yosys),
          specFor(
            entry(
              includeDirs: [hdl, spaced],
              defines: const {'WIDTH': '24', 'CORE': 'hazard3', 'EMPTY': ''},
            ),
          ),
        );
        final request = yosys.requests.single;
        // In declaration order; a directory with a space is passed as it is
        // and crux_yosys reaches it through a link.
        expect(request.includePaths, [hdl, spaced]);
        // `NAME=VALUE`, as the simulators get them; an empty value defines the
        // name with an empty body (`-D EMPTY=`), which Yosys reads as it reads
        // `-D EMPTY` (measured, Yosys 0.70).
        expect(request.defines, ['WIDTH=24', 'CORE=hazard3', 'EMPTY=']);
      },
    );

    test('the Yosys script carries -I and -D for them on every read', () {
      // The script crux_yosys builds from the request the driver makes:
      // `-I` and `-D` belong on each read_verilog, Verilog and SystemVerilog.
      final script = YosysRunner.buildScript(
        NextpnrFlowDriver.synthesisRequest(
          entry(
            includeDirs: const ['/p/hdl'],
            defines: const {'WIDTH': '24'},
          ).copyWith(sources: const ['/p/a.v', '/p/b.sv']),
        ),
        jsonOutputPath: '/r/synth.json',
      );
      expect(script, contains('read_verilog -I /p/hdl -D WIDTH=24 "/p/a.v"'));
      expect(
        script,
        contains('read_verilog -sv -I /p/hdl -D WIDTH=24 "/p/b.sv"'),
      );
    });

    test('synthesis runs Yosys under the environment nextpnr gets: the '
        "project's extra_env and a per-job XDG_DATA_HOME", () async {
      final yosys = FakeYosysRunner(
        const YosysRunSuccess(rawJson: '{}', stdout: '', stderr: ''),
      );
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      await runOnce(
        driver(recorder, yosys: yosys),
        specFor(entry()),
        config: const SimulatorBinaryConfig(
          simulatorId: 'nextpnr',
          extraEnv: <String, String>{'SIMCRUX_FLOW_PROBE': '1'},
        ),
      );
      final env = yosys.environments.single;
      expect(env, isNotNull, reason: 'a Finder-launched app needs one');
      expect(env!['SIMCRUX_FLOW_PROBE'], '1');
      final xdg = env['XDG_DATA_HOME'];
      if ((Platform.environment['XDG_DATA_HOME'] ?? '').isEmpty) {
        expect(xdg, p.join(work.path, 'xdg'));
      }
    });
  });

  group('the run directory', () {
    test('is runs/<entry>/<prefix>-<UTC stamp> inside the project, '
        'holding the netlist and the report', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      final finished = await runOnce(driver(recorder), specFor(entry()));
      final runDir = finished.metrics[FlowMetricKeys.runDir]!;
      expect(
        runDir,
        p.join(
          project.resolveSymbolicLinksSync(),
          'runs',
          'adder',
          'simcrux-20261021T120000Z',
        ),
      );
      expect(File(p.join(runDir, 'synth.json')).existsSync(), isTrue);
      expect(File(p.join(runDir, 'report.json')).existsSync(), isTrue);
      expect(recorder.spawns.single.cwd, runDir);
      expect(finished.metrics[FlowMetricKeys.tag], 'simcrux-20261021T120000Z');
    });

    test('a second run never reuses or overwrites the first', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      final d = driver(recorder);
      final first = await runOnce(d, specFor(entry()));
      final firstReport = File(
        p.join(first.metrics[FlowMetricKeys.runDir]!, 'report.json'),
      );
      final before = firstReport.readAsStringSync();
      final second = await runOnce(d, specFor(entry()));
      expect(
        second.metrics[FlowMetricKeys.runDir],
        isNot(first.metrics[FlowMetricKeys.runDir]),
      );
      expect(second.metrics[FlowMetricKeys.tag], 'simcrux-20261021T120000Z-2');
      expect(firstReport.readAsStringSync(), before);
    });

    test('a runs directory that links out of the project is refused, and '
        'nothing is spawned', () async {
      final outside = Directory.systemTemp.createTempSync('flow_outside_');
      addTearDown(() => outside.deleteSync(recursive: true));
      Link(p.join(project.path, 'runs')).createSync(outside.path);
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      final finished = await runOnce(driver(recorder), specFor(entry()));
      expect(finished.metrics[FlowMetricKeys.verdict], 'not_run');
      expect(recorder.spawns, isEmpty);
      expect(outside.listSync(), isEmpty);
    }, testOn: '!windows');

    test('XDG_DATA_HOME is set to the work directory when absent', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      final d = driver(recorder);
      // The driver honours a host XDG_DATA_HOME; assert the absent case on
      // the helper with an empty host environment, and that the spawn
      // carries one either way.
      final env = FlowProcessDriver.flowEnvironment(
        work.path,
        const <String, String>{},
        hostEnvironment: const <String, String>{},
      );
      expect(env['XDG_DATA_HOME'], p.join(work.path, 'xdg'));
      expect(Directory(p.join(work.path, 'xdg')).existsSync(), isTrue);
      await runOnce(d, specFor(entry()));
      final spawned = recorder.spawns.single.environment ?? const {};
      expect(
        spawned['XDG_DATA_HOME'] ?? Platform.environment['XDG_DATA_HOME'],
        isNotNull,
      );
    });
  });

  group('when a step or tool fails', () {
    test(
      'a failed synthesis is stopped at synthesis; nextpnr never runs',
      () async {
        final recorder = FlowSpawnRecorder();
        final finished = await runOnce(
          driver(
            recorder,
            synth: const YosysRunFailure(
              kind: YosysFailureKind.nonZeroExit,
              exitCode: 1,
              stdout: '',
              stderr:
                  'ERROR: Module `missing` referenced in module `top` not '
                  'defined',
            ),
          ),
          specFor(entry()),
        );
        expect(finished.metrics[FlowMetricKeys.verdict], 'stopped');
        expect(finished.metrics[FlowMetricKeys.stoppedStep], 'synthesis');
        expect(recorder.spawns, isEmpty);
      },
    );

    group('the reason a failed synthesis quotes', () {
      Future<String> reasonFor({String stderr = '', String stdout = ''}) async {
        final finished = await runOnce(
          driver(
            FlowSpawnRecorder(),
            synth: YosysRunFailure(
              kind: YosysFailureKind.nonZeroExit,
              exitCode: 1,
              stdout: stdout,
              stderr: stderr,
            ),
          ),
          specFor(entry()),
        );
        return finished.failureMessage ?? '';
      }

      test('is the ERROR line, not the warning before it', () async {
        final reason = await reasonFor(
          stderr:
              'Warning: Replacing memory \\mem with list of registers.\n'
              'Warning: wire \\x is used but has no driver.\n'
              'ERROR: Module `missing` referenced in module `top` not defined.\n'
              'tail line\n',
        );
        expect(
          reason,
          contains(
            'synthesis failed: ERROR: Module `missing` referenced in module '
            '`top` not defined.',
          ),
        );
        expect(reason, isNot(contains('Replacing memory')));
      });

      test('keeps the location prefix of an ERROR line', () async {
        final reason = await reasonFor(
          stderr:
              'Warning: something odd\n'
              'rtl/core.sv:12: ERROR: syntax error, unexpected }\n',
        );
        expect(
          reason,
          contains('synthesis failed: rtl/core.sv:12: ERROR: syntax error'),
        );
      });

      test('looks in stdout when stderr has no ERROR', () async {
        final reason = await reasonFor(
          stderr: 'Warning: noisy\n',
          stdout: 'ERROR: Cannot open include file "x.vh".\n',
        );
        expect(reason, contains('synthesis failed: ERROR: Cannot open'));
      });

      test('prefers stderr over stdout when both carry an ERROR', () async {
        final reason = await reasonFor(
          stderr: 'ERROR: from stderr\n',
          stdout: 'ERROR: from stdout\n',
        );
        expect(reason, contains('synthesis failed: ERROR: from stderr'));
      });

      test('skips a lowercase GHDL warning before the error', () async {
        final reason = await reasonFor(
          stderr:
              'top.vhd:3:1:warning: x hides y\n'
              'top.vhd:9:5: no declaration for "z"\n',
        );
        expect(
          reason,
          contains('synthesis failed: top.vhd:9:5: no declaration for "z"'),
        );
      });

      test('is the last non-empty line when there is no ERROR', () async {
        final reason = await reasonFor(
          stderr: 'Warning: first\nWarning: second\nkilled by signal\n\n',
        );
        expect(reason, contains('synthesis failed: killed by signal'));
      });

      test('is bounded in length', () async {
        final reason = await reasonFor(stderr: 'ERROR: ${'x' * 500}\n');
        expect(reason, contains('...'));
        expect(reason.length, lessThan(450));
      });

      test('says Yosys printed nothing when both streams are empty', () async {
        final reason = await reasonFor();
        expect(reason, contains('synthesis failed: Yosys printed nothing'));
      });
    });

    test('a missing Yosys is notRun and names yosys', () async {
      final finished = await runOnce(
        driver(
          FlowSpawnRecorder(),
          synth: const YosysRunFailure(
            kind: YosysFailureKind.launch,
            exitCode: -1,
            stdout: '',
            stderr: 'Could not run the executable "yosys"',
          ),
        ),
        specFor(entry()),
      );
      expect(finished.metrics[FlowMetricKeys.verdict], 'not_run');
      expect(finished.metrics[FlowDriverMetricKeys.toolMissing], 'yosys');
    });

    test('a missing nextpnr is notRun and names nextpnr', () async {
      final finished = await runOnce(
        driver(FlowSpawnRecorder(missing: const {'nextpnr-ice40'})),
        specFor(entry()),
      );
      expect(finished.metrics[FlowMetricKeys.verdict], 'not_run');
      expect(finished.metrics[FlowDriverMetricKeys.toolMissing], 'nextpnr');
      expect(finished.status, TestStatus.fail);
    });

    test('cancel during synthesis stops Yosys', () async {
      final yosys = FakeYosysRunner(
        const YosysRunSuccess(rawJson: '{}', stdout: '', stderr: ''),
        hangUntilCancelled: true,
      );
      final recorder = FlowSpawnRecorder();
      final d = driver(recorder, yosys: yosys);
      final spec = specFor(entry());
      final compiling = d.compile(
        CompileRequest(
          test: spec,
          workingDirectory: work.path,
          binaryConfig: const SimulatorBinaryConfig(simulatorId: 'nextpnr'),
        ),
      );
      await Future<void>.delayed(Duration.zero);
      d.cancel(spec.id);
      final compiled = await compiling;
      final finished = await finishedOf(
        d.execute(
          ExecuteRequest(
            test: spec,
            workingDirectory: work.path,
            compileResult: compiled,
            binaryConfig: const SimulatorBinaryConfig(simulatorId: 'nextpnr'),
          ),
        ),
      );
      expect(finished.metrics[FlowMetricKeys.verdict], 'stopped');
      expect(recorder.spawns, isEmpty);
    });

    test('cancel during place and route terminates the tree', () async {
      final process = FakeFlowProcess(hang: true);
      final recorder = FlowSpawnRecorder(onSpawn: (_) => process);
      final reaper = RecordingReaper(recorder.launch);
      final d = NextpnrFlowDriver(
        reaper: reaper,
        killGrace: const Duration(milliseconds: 10),
        yosysRunnerFor: (_) => FakeYosysRunner(
          const YosysRunSuccess(rawJson: '{}', stdout: '', stderr: ''),
        ),
      );
      final spec = specFor(entry());
      const binary = SimulatorBinaryConfig(simulatorId: 'nextpnr');
      final compiled = await d.compile(
        CompileRequest(
          test: spec,
          workingDirectory: work.path,
          binaryConfig: binary,
        ),
      );
      final done = finishedOf(
        d.execute(
          ExecuteRequest(
            test: spec,
            workingDirectory: work.path,
            compileResult: compiled,
            binaryConfig: binary,
          ),
        ),
      );
      while (recorder.spawns.isEmpty) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      // Let the driver register the live process before cancelling it.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      d.cancel(spec.id);
      final finished = await done;
      expect(reaper.terminated, hasLength(1));
      expect(process.signals, isNotEmpty);
      expect(finished.metrics[FlowMetricKeys.verdict], 'not_run');
    });
  });

  test('a FuseSoC entry runs fusesoc and reads the log Edalize left', () async {
    final recorder = FlowSpawnRecorder(
      onSpawn: (spawn) {
        // Plays Edalize: a build tree with nextpnr's log and no report.
        final buildRoot = spawn.args[spawn.args.indexOf('--build-root') + 1];
        final dir = Directory(
          p.join(buildRoot, 'servant_1.4.0', 'icebreaker-icestorm'),
        )..createSync(recursive: true);
        File(
          'verification/fixtures/flow/fusesoc/build/next.log',
        ).copySync(p.join(dir.path, 'next.log'));
        return FakeFlowProcess();
      },
    );
    final finished = await runOnce(
      driver(recorder),
      specFor(
        entry(
          fusesoc: const FlowFusesocConfig(
            core: 'award-winning:serv:servant',
            target: 'icebreaker',
          ),
        ),
      ),
    );
    final spawn = recorder.spawns.single;
    expect(spawn.executable, 'fusesoc');
    expect(spawn.args.first, 'run');
    expect(spawn.args, contains('--target=icebreaker'));
    expect(spawn.args.last, 'award-winning:serv:servant');
    expect(spawn.cwd, project.resolveSymbolicLinksSync());
    expect(finished.metrics[FlowMetricKeys.reader], FlowReaderIds.nextpnrLog);
    expect(finished.metrics[FlowMetricKeys.verdict], 'met');
  });

  test('detectVersion asks one nextpnr binary for its version', () async {
    final recorder = FlowSpawnRecorder(
      versions: const {'nextpnr-ice40': 'nextpnr-ice40 0.9'},
    );
    final version = await driver(recorder).detectVersion(
      const SimulatorBinaryConfig(simulatorId: 'nextpnr'),
    );
    expect(version, 'nextpnr-ice40 0.9');
    expect(recorder.versionProbes.single.args, ['--version']);
  });

  test('detectVersion finds a machine with only nextpnr-himbaechel', () async {
    final recorder = FlowSpawnRecorder(
      missing: const {'nextpnr-ice40', 'nextpnr-ecp5'},
      versions: const {'nextpnr-himbaechel': 'nextpnr-himbaechel 0.11.1-91'},
    );
    final version = await driver(recorder).detectVersion(
      const SimulatorBinaryConfig(simulatorId: 'nextpnr'),
    );
    expect(version, 'nextpnr-himbaechel 0.11.1-91');
    expect(
      recorder.versionProbes.map((s) => s.executable),
      ['nextpnr-ice40', 'nextpnr-ecp5', 'nextpnr-himbaechel'],
    );
  });

  group('the version each run records', () {
    test('a GateMate run is probed on nextpnr-himbaechel, and Yosys', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_gatemate_met'),
        versions: const {
          'nextpnr-himbaechel': 'nextpnr-himbaechel 0.11.1-91',
          'nextpnr-ice40': 'nextpnr-ice40 0.1.0-wrong-binary',
          'yosys': 'Yosys 0.70+186',
        },
      );
      final finished = await runOnce(
        driver(recorder),
        specFor(
          entry(
            family: NextpnrFamily.gatemate,
            device: 'CCGM1A1',
            package: null,
          ),
        ),
      );
      expect(
        finished.metrics[FlowMetricKeys.toolVersion],
        'nextpnr-himbaechel 0.11.1-91',
      );
      expect(finished.metrics[FlowMetricKeys.yosysVersion], 'Yosys 0.70+186');
      expect(
        recorder.versionProbes.map((s) => s.executable),
        ['nextpnr-himbaechel', 'yosys'],
      );
    });

    test('a binary that does not answer leaves the keys off', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
      );
      final finished = await runOnce(driver(recorder), specFor(entry()));
      expect(finished.metrics.containsKey(FlowMetricKeys.toolVersion), isFalse);
      expect(
        finished.metrics.containsKey(FlowMetricKeys.yosysVersion),
        isFalse,
      );
    });

    // The banner a nextpnr built outside a git checkout prints, verbatim from
    // Homebrew's nextpnr-ice40 0.11.1.
    const emptyBanner =
        '"nextpnr-ice40" -- Next Generation Place and Route (Version )';

    test('an empty version is never recorded as an empty version', () async {
      final recorder = FlowSpawnRecorder(
        onSpawn: nextpnrLeaving('path_ice40_met'),
        versions: const {'nextpnr-ice40': emptyBanner},
      );
      final finished = await runOnce(driver(recorder), specFor(entry()));
      final version = finished.metrics[FlowMetricKeys.toolVersion]!;
      expect(version, isNot(contains('(Version )')));
      expect(version, startsWith('"nextpnr-ice40" -- Next Generation'));
    });

    test('a Homebrew build gets its package version, said to be the '
        "package's", () {
      expect(
        NextpnrFlowDriver.nextpnrVersionLabel(
          emptyBanner,
          installedAt:
              '/opt/homebrew/Cellar/nextpnr-ice40/0.11.1_2/bin/nextpnr-ice40',
        ),
        '"nextpnr-ice40" -- Next Generation Place and Route (Version 0.11.1_2 '
        'of the Homebrew package nextpnr-ice40; the binary reports none)',
      );
    });

    test('anywhere else the label says the build reports none', () {
      expect(
        NextpnrFlowDriver.nextpnrVersionLabel(
          emptyBanner,
          installedAt: '/usr/local/bin/nextpnr-ice40',
        ),
        '"nextpnr-ice40" -- Next Generation Place and Route '
        '(Version not reported by this build)',
      );
    });

    test('a banner with a version is kept as nextpnr printed it', () {
      const banner =
          '"nextpnr-ice40" -- Next Generation Place and Route '
          '(Version nextpnr-0.7-42-g1234abcd)';
      expect(
        NextpnrFlowDriver.nextpnrVersionLabel(banner),
        banner,
      );
      expect(NextpnrFlowDriver.nextpnrVersionLabel(null), isNull);
    });
  });
}
