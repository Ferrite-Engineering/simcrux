// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/interfaces/job_scheduler.dart';
import 'package:simcrux/domain/interfaces/simulator_driver.dart';
import 'package:simcrux/domain/models/formal_config.dart';
import 'package:simcrux/domain/models/pass_fail_config.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/domain/models/regression_request.dart';
import 'package:simcrux/domain/models/sby_outcome.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/services/formal/sby_status_database.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/simulator/sby_driver.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

import '../../support/formal_fixture_checks.dart';

// The general `sby` driver against a scripted launcher: the command line,
// containment before spawn, the agreement rule end to end through the real
// scheduler, trace containment, the exit-code rule, and demo replay of the
// committed corpus. The live run against a real sby is
// test/integration/sby_driver_live_test.dart.

class _FakeProcess implements TestProcess {
  _FakeProcess({this.stdoutLines = const <String>[], this.exit = 0});

  final List<String> stdoutLines;
  final int exit;

  @override
  Stream<String> get stdout => Stream<String>.fromIterable(stdoutLines);

  @override
  Stream<String> get stderr => const Stream<String>.empty();

  @override
  Future<int> get exitCode async => exit;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

/// A process whose exit the test decides.
class _GatedProcess implements TestProcess {
  _GatedProcess({required this.stdoutLines, required this.exit});

  final List<String> stdoutLines;
  final Future<int> exit;

  @override
  Stream<String> get stdout => Stream<String>.fromIterable(stdoutLines);

  @override
  Stream<String> get stderr => const Stream<String>.empty();

  @override
  Future<int> get exitCode => exit;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

class _Recorder {
  _Recorder({this.process, this.missing = false, this.onSpawn});

  final TestProcess? process;
  final bool missing;

  /// Plays `sby`: writes what it would leave in the task directory.
  final void Function(List<String> args)? onSpawn;

  final List<({String executable, List<String> args, String? cwd})> spawns = [];

  Future<TestProcess> launch(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) async {
    spawns.add((executable: executable, args: args, cwd: workingDirectory));
    if (missing) {
      throw ProcessException(executable, args, 'No such file or directory', 2);
    }
    onSpawn?.call(args);
    return process ?? _FakeProcess();
  }
}

String get _corpus => p.absolute(kFormalFixtureRoot, 'sby', 'handshake_imm');

List<String> _capturedLog(String task) => const LineSplitter().convert(
  File(p.join(_corpus, 'captured', task, 'sby.log')).readAsStringSync(),
);

void main() {
  late Directory root;
  late Directory workDir;
  late String sbyFile;

  setUp(() {
    root = Directory.systemTemp.createTempSync('simcrux_sby_driver_');
    workDir = Directory(p.join(root.path, 'work'))..createSync();
    final project = Directory(p.join(root.path, 'project'))..createSync();
    for (final name in ['handshake_imm.sby', 'handshake_imm.sv']) {
      File(p.join(_corpus, name)).copySync(p.join(project.path, name));
    }
    sbyFile = p.join(project.path, 'handshake_imm.sby');
  });
  tearDown(() => root.deleteSync(recursive: true));

  TestSpec spec(FormalConfig formal, {PassFailConfig? passFail}) => TestSpec(
    id: 'formal/t',
    name: 't',
    suiteName: 'formal',
    simulatorId: SbyDriver.kId,
    top: 't',
    passFail: passFail ?? const ExitCodePassFailConfig(),
    formal: formal,
  );

  ExecuteRequest request(
    FormalConfig formal, {
    SimulatorBinaryConfig binary = const SimulatorBinaryConfig(
      simulatorId: SbyDriver.kId,
    ),
  }) => ExecuteRequest(
    test: spec(formal),
    workingDirectory: workDir.path,
    compileResult: null,
    binaryConfig: binary,
  );

  Future<TestExecutionFinished> finished(
    SbyDriver driver,
    ExecuteRequest req,
  ) async => (await driver.execute(req).toList())
      .whereType<TestExecutionFinished>()
      .single;

  /// Copies the captured prove_bug trace where `sby` would have written it.
  void writeTrace(List<String> args) {
    final taskDir = args[args.indexOf('-d') + 1];
    final to = File(p.join(taskDir, 'engine_0', 'trace.vcd'));
    to.parent.createSync(recursive: true);
    File(
      p.join(_corpus, 'captured', 'prove_bug', 'engine_0', 'trace.vcd'),
    ).copySync(to.path);
  }

  group('identity', () {
    test('claims the bare `sby` id and declares no HDL languages', () {
      final driver = SbyDriver();
      expect(driver.id, 'sby');
      expect(driver.capabilities.supportedLanguages, isEmpty);
      expect(driver.capabilities.requiresSeparateCompileStep, isFalse);
    });
  });

  group('the command line', () {
    test(
      'is `sby -f -d <work>/<task> --live jsonl <file.sby> <task>`',
      () async {
        final recorder = _Recorder(
          process: _FakeProcess(stdoutLines: _capturedLog('prove')),
        );
        await finished(
          SbyDriver(launcher: recorder.launch),
          request(FormalConfig(sbyFile: sbyFile, task: 'prove')),
        );
        final spawn = recorder.spawns.single;
        expect(spawn.executable, 'sby');
        expect(spawn.args, [
          '-f',
          '-d',
          p.join(workDir.path, 'prove'),
          '--live',
          'jsonl',
          sbyFile,
          'prove',
        ]);
        expect(spawn.cwd, p.dirname(sbyFile), reason: 'runs beside the .sby');
      },
    );

    test('tool overrides and extra args go before the job file', () async {
      final recorder = _Recorder(process: _FakeProcess());
      await finished(
        SbyDriver(launcher: recorder.launch),
        request(
          FormalConfig(
            sbyFile: sbyFile,
            task: 'prove',
            tools: const {'yosys': '/opt/y', 'smtbmc': '/opt/s'},
            extraArgs: const ['-j', '2'],
          ),
        ),
      );
      final args = recorder.spawns.single.args;
      expect(
        args.sublist(args.indexOf('jsonl') + 1),
        [
          '--yosys',
          '/opt/y',
          '--smtbmc',
          '/opt/s',
          '-j',
          '2',
          sbyFile,
          'prove',
        ],
      );
    });

    test(
      'Settings > Engines binary path is used when the file names none',
      () async {
        final recorder = _Recorder(process: _FakeProcess());
        await finished(
          SbyDriver(launcher: recorder.launch),
          request(
            FormalConfig(sbyFile: sbyFile, task: 'prove'),
            binary: const SimulatorBinaryConfig(
              simulatorId: SbyDriver.kId,
              source: SimulatorBinarySource.custom,
              customPath: '/opt/oss-cad-suite/bin',
            ),
          ),
        );
        expect(
          recorder.spawns.single.executable,
          p.join('/opt/oss-cad-suite/bin', 'sby'),
        );
      },
    );

    test('no task: the job file basename names the directory', () async {
      final recorder = _Recorder(process: _FakeProcess());
      await finished(
        SbyDriver(launcher: recorder.launch),
        request(FormalConfig(sbyFile: sbyFile)),
      );
      final args = recorder.spawns.single.args;
      expect(args[2], p.join(workDir.path, 'handshake_imm'));
      expect(args.last, sbyFile);
    });
  });

  group('containment: refused before anything is spawned', () {
    for (final task in ['..', 'a/b', r'a\b', '/etc', r'C:\x', 'C:x', '']) {
      test('task "$task"', () async {
        final recorder = _Recorder(process: _FakeProcess());
        final done = await finished(
          SbyDriver(launcher: recorder.launch),
          request(FormalConfig(sbyFile: sbyFile, task: task)),
        );
        expect(recorder.spawns, isEmpty);
        expect(done.status, TestStatus.fail);
        expect(done.failureMessage, contains('task directory'));
      });
    }

    for (final arg in [
      '-d',
      '--prefix',
      '--prefix=/tmp',
      '-d/tmp',
      '-f',
      '-t',
    ]) {
      test('extra arg "$arg" may not choose the work directory', () async {
        final recorder = _Recorder(process: _FakeProcess());
        final done = await finished(
          SbyDriver(launcher: recorder.launch),
          request(
            FormalConfig(sbyFile: sbyFile, task: 'prove', extraArgs: [arg]),
          ),
        );
        expect(recorder.spawns, isEmpty);
        expect(done.status, TestStatus.fail);
        expect(done.failureMessage, contains('work directory'));
      });
    }
  });

  group('the verdict comes from the log, never the exit code', () {
    test(
      'a counterexample: FAIL, trace attached, properties recorded',
      () async {
        final recorder = _Recorder(
          process: _FakeProcess(
            stdoutLines: _capturedLog('prove_bug'),
            exit: 2,
          ),
          onSpawn: writeTrace,
        );
        final done = await finished(
          SbyDriver(launcher: recorder.launch),
          request(FormalConfig(sbyFile: sbyFile, task: 'prove_bug')),
        );
        expect(done.status, TestStatus.fail);
        expect(done.exitCode, 2);
        expect(done.metrics['formal.verdict'], 'FAIL');
        expect(done.metrics['formal.process_exit_code'], '2');
        expect(done.metrics['formal.task'], 'prove_bug');
        expect(done.metrics['formal.mode'], 'prove');
        expect(done.metrics['formal.engine'], 'smtbmc');
        expect(done.metrics['formal.solver'], 'yices');
        expect(done.metrics['formal.properties'], '3');
        expect(done.metrics['formal.properties_failed'], '1');
        expect(done.metrics['formal.verdict_disagreement'], '0');
        expect(
          done.waveformPath,
          p.join(workDir.path, 'prove_bug', 'engine_0', 'trace.vcd'),
        );
        final failing = [
          for (var n = 0; n < 3; n++)
            if (done.metrics['formal.property.$n.status'] == 'counterexample')
              n,
        ].single;
        expect(
          done.metrics['formal.property.$failing.location'],
          'handshake_imm.sv:45.15-45.38',
          reason: 'no project root: as sby spelled it',
        );
        expect(done.metrics['formal.property.$failing.step'], '6');
        expect(
          done.metrics['formal.property.$failing.trace'],
          'engine_0/trace.vcd',
        );
        expect(done.metrics['formal.property.$failing.label'], isNull);
      },
    );

    test(
      'exit 0 with no DONE line is NO_OUTCOME and the 0 is withheld',
      () async {
        final recorder = _Recorder(
          process: _FakeProcess(
            stdoutLines: ['SBY 1:00:00 [t] engine_0: smtbmc'],
          ),
        );
        final done = await finished(
          SbyDriver(launcher: recorder.launch),
          request(FormalConfig(sbyFile: sbyFile, task: 'prove')),
        );
        expect(done.status, TestStatus.fail);
        expect(done.exitCode, isNull);
        expect(done.metrics['formal.verdict'], 'NO_OUTCOME');
        expect(done.metrics['formal.process_exit_code'], '0');
      },
    );

    test('a missing sby names the remedy and offers no install', () async {
      final recorder = _Recorder(missing: true);
      final events = await SbyDriver(launcher: recorder.launch)
          .execute(request(FormalConfig(sbyFile: sbyFile, task: 'prove')))
          .handleError((Object _) {})
          .toList();
      final done = events.whereType<TestExecutionFinished>().single;
      expect(done.failureMessage, contains('Settings → Engines'));
      expect(done.failureMessage, contains('OSS CAD Suite'));
      expect(done.failureMessage, isNot(contains('No such file')));
      expect(
        done.failureMessage!.toLowerCase(),
        isNot(contains('simcrux will')),
      );
      expect(done.failureMessage!.toLowerCase(), isNot(contains('download')));
    });

    test('status.sqlite in the task directory is read after exit', () async {
      // A log with no status stream: the per-property facts come from the
      // database sby left in the task directory.
      final log = _capturedLog(
        'prove_bug',
      ).where((l) => !l.contains(' jsonl: ')).toList();
      final recorder = _Recorder(
        process: _FakeProcess(stdoutLines: log, exit: 2),
        onSpawn: (args) {
          writeTrace(args);
          File(p.join(_corpus, 'captured', 'status.sqlite')).copySync(
            p.join(args[args.indexOf('-d') + 1], 'status.sqlite'),
          );
        },
      );
      final done = await finished(
        SbyDriver(launcher: recorder.launch),
        request(FormalConfig(sbyFile: sbyFile, task: 'prove_bug')),
      );
      expect(done.metrics['formal.properties'], '3');
      expect(done.metrics['formal.properties_failed'], '1');
      final left = Directory(
        p.join(workDir.path, 'prove_bug'),
      ).listSync().map((e) => p.basename(e.path)).toSet();
      expect(left, isNot(contains('status.sqlite-shm')));
      expect(left, isNot(contains('status.sqlite-wal')));
    });

    test('a leftover -wal makes the database unreadable: the verdict is '
        'from the log and the stream, and the reason is logged', () async {
      final log = _capturedLog(
        'prove_bug',
      ).where((l) => !l.contains(' jsonl: ')).toList();
      final recorder = _Recorder(
        process: _FakeProcess(stdoutLines: log, exit: 2),
        onSpawn: (args) {
          writeTrace(args);
          final taskDir = args[args.indexOf('-d') + 1];
          File(
            p.join(_corpus, 'captured', 'status.sqlite'),
          ).copySync(p.join(taskDir, 'status.sqlite'));
          File(
            p.join(taskDir, 'status.sqlite-wal'),
          ).writeAsBytesSync(const <int>[1, 2, 3]);
        },
      );
      final events = await SbyDriver(launcher: recorder.launch)
          .execute(request(FormalConfig(sbyFile: sbyFile, task: 'prove_bug')))
          .toList();
      final done = events.whereType<TestExecutionFinished>().single;
      expect(done.metrics['formal.verdict'], 'FAIL');
      expect(
        done.metrics.containsKey('formal.properties'),
        isFalse,
        reason: 'no rows were guessed from a file that was not read',
      );
      expect(
        events.whereType<TestLogLine>().map((l) => l.line),
        contains(contains('status.sqlite is unreadable (not_checkpointed)')),
      );
      final left = Directory(
        p.join(workDir.path, 'prove_bug'),
      ).listSync().map((e) => p.basename(e.path)).toSet();
      expect(left, isNot(contains('status.sqlite-shm')));
    });

    group('the id of an unlabelled property', () {
      Future<Map<String, String>> ids() async {
        final recorder = _Recorder(
          process: _FakeProcess(
            stdoutLines: _capturedLog('prove_bug'),
            exit: 2,
          ),
          onSpawn: writeTrace,
        );
        final done = await finished(
          SbyDriver(launcher: recorder.launch),
          request(FormalConfig(sbyFile: sbyFile, task: 'prove_bug')),
        );
        return <String, String>{
          for (final e in done.metrics.entries)
            if (RegExp(r'^formal\.property\.\d+\.id$').hasMatch(e.key))
              e.key: e.value,
        };
      }

      test('is the same in two runs of one design', () async {
        final first = await ids();
        expect(first, isNotEmpty);
        expect(
          first.values.every((v) => RegExp(r'^[0-9a-f]{16}$').hasMatch(v)),
          isTrue,
          reason: '$first',
        );
        expect(await ids(), first);
      });

      test('changes when the property text changes', () async {
        final before = await ids();
        final sv = File(p.join(p.dirname(sbyFile), 'handshake_imm.sv'));
        // Every property line gains a term; line numbers stay put.
        sv.writeAsStringSync(
          sv.readAsStringSync().replaceAll('assert (', "assert (1'b1 && "),
        );
        final after = await ids();
        expect(after.keys, before.keys);
        expect(
          after.entries.any((e) => e.value != before[e.key]),
          isTrue,
          reason: 'no assert line in the source was rewritten',
        );
      });
    });

    test('a run that is still going never opens status.sqlite', () async {
      final exit = Completer<int>();
      final opened = <bool>[];
      final process = _GatedProcess(
        stdoutLines: const ['SBY 1:00:00 [/w/other] DONE (PASS, rc=0)'],
        exit: exit.future,
      );
      final recorder = _Recorder(process: process);
      final driver = SbyDriver(
        launcher: recorder.launch,
        statusReader: (path, {task}) async {
          opened.add(exit.isCompleted);
          return const SbyStatusRead.refused(SbyStatusUnreadable.missing);
        },
      );
      final done = driver
          .execute(request(FormalConfig(sbyFile: sbyFile, task: 'other')))
          .firstWhere((e) => e is TestExecutionFinished);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(opened, isEmpty, reason: 'sby has not exited');
      exit.complete(0);
      await done;
      expect(opened, [true], reason: 'read once, after the exit');
    });

    test('a PASS whose status.sqlite lists no checked property records zero '
        'properties, so it is never shown as a proof', () async {
      final recorder = _Recorder(
        process: _FakeProcess(
          stdoutLines: const ['SBY 1:00:00 [/w/other] DONE (PASS, rc=0)'],
        ),
        onSpawn: (args) {
          final taskDir = Directory(args[args.indexOf('-d') + 1])
            ..createSync(recursive: true);
          File(
            p.join(_corpus, 'captured', 'status.sqlite'),
          ).copySync(p.join(taskDir.path, 'status.sqlite'));
        },
      );
      final done = await finished(
        SbyDriver(launcher: recorder.launch),
        request(FormalConfig(sbyFile: sbyFile, task: 'other')),
      );
      expect(done.metrics['formal.verdict'], 'PASS');
      expect(done.metrics['formal.properties'], '0');
      expect(done.metrics.containsKey('formal.verdict_disagreement'), isFalse);
    });

    test(
      'a PASS with no status data at all claims no property count',
      () async {
        final recorder = _Recorder(
          process: _FakeProcess(
            stdoutLines: const ['SBY 1:00:00 [/w/other] DONE (PASS, rc=0)'],
          ),
        );
        final done = await finished(
          SbyDriver(launcher: recorder.launch),
          request(FormalConfig(sbyFile: sbyFile, task: 'other')),
        );
        expect(done.metrics.containsKey('formal.properties'), isFalse);
      },
    );

    test(
      'a task that reads with -noassert records formal.assertions_disabled',
      () async {
        File(sbyFile).writeAsStringSync(
          '[tasks]\nquiet\nloud\n\n[options]\nmode prove\n\n[engines]\nsmtbmc\n'
          '\n[script]\nquiet: read -formal -noassert handshake_imm.sv\n'
          'loud: read -formal handshake_imm.sv\nprep -top handshake_imm\n',
        );
        Future<Map<String, String>> run(String task) async => (await finished(
          SbyDriver(
            launcher: _Recorder(
              process: _FakeProcess(
                stdoutLines: ['SBY 1:00:00 [/w/$task] DONE (PASS, rc=0)'],
              ),
            ).launch,
          ),
          request(FormalConfig(sbyFile: sbyFile, task: task)),
        )).metrics;
        expect((await run('quiet'))['formal.assertions_disabled'], 'noassert');
        expect(
          (await run('loud')).containsKey('formal.assertions_disabled'),
          isFalse,
        );
      },
    );
  });

  group('the agreement rule, through the real scheduler', () {
    Future<TestResult> runThroughScheduler(List<String> log) async {
      final recorder = _Recorder(process: _FakeProcess(stdoutLines: log));
      final scheduler = LocalJobScheduler(
        driverRegistry: SimulatorDriverRegistry({
          SbyDriver.kId: SbyDriver(launcher: recorder.launch),
        }),
        config: RegressionConfig(
          projectFilePath: '/fake/simcrux.yaml',
          schemaVersion: '1',
          suites: const [],
          simulatorBinaries: const {},
        ),
        runRoot: workDir.path,
      );
      final events = await scheduler
          .submit(
            RegressionRequest(
              runId: 'r1',
              tests: [
                spec(
                  FormalConfig(sbyFile: sbyFile, task: 'prove'),
                  // What a formal importer emits: keyed on the pass marker.
                  passFail: const StringMatchPassFailConfig(
                    passString: SbyLogReader.kPassMarker,
                  ),
                ),
              ],
            ),
          )
          .toList();
      return events.whereType<TestFinished>().single.result;
    }

    const job = 'SBY 1:00:00 [/w/prove]';
    String record(String engine, String status, int depth) =>
        '$job jsonl: {"time": 0.1, "task_name": "prove", "mode": "prove", '
        '"engine": "$engine", "name": "top.a_x", "location": "a.sv:3.1-3.9", '
        '"kind": "ASSERT", "status": "$status", "depth": $depth}';

    test(
      'DONE (PASS) with a failing property is a fail, never a pass',
      () async {
        final result = await runThroughScheduler([
          record('engine_0', 'FAIL', 2),
          '$job DONE (PASS, rc=0)',
        ]);
        expect(result.status, TestStatus.fail);
        expect(result.metrics['formal.verdict'], 'FAIL');
        expect(result.metrics['formal.verdict_disagreement'], '1');
        expect(result.failureMessage, contains('more conservative'));
        expect(result.exitCode, isNull, reason: 'the 0 is withheld');
      },
    );

    test('DONE (PASS) with every property proved is a pass', () async {
      final result = await runThroughScheduler([
        record('task_status', 'PASS', 11),
        '$job DONE (PASS, rc=0)',
      ]);
      expect(result.status, TestStatus.pass);
      expect(result.metrics['formal.verdict_disagreement'], '0');
    });
  });

  // simcrux#75. In `prove` mode the base case fails at step 6 while the
  // induction engine logs steps up to the bound, so the deepest step reached
  // (19) is not where the property broke.
  group('a counterexample names the step that failed', () {
    Future<TestResult> runThroughScheduler(List<String> log) async {
      final scheduler = LocalJobScheduler(
        driverRegistry: SimulatorDriverRegistry({
          SbyDriver.kId: SbyDriver(
            launcher: _Recorder(
              process: _FakeProcess(stdoutLines: log, exit: 2),
            ).launch,
          ),
        }),
        config: RegressionConfig(
          projectFilePath: '/fake/simcrux.yaml',
          schemaVersion: '1',
          suites: const [],
          simulatorBinaries: const {},
        ),
        runRoot: workDir.path,
      );
      final events = await scheduler
          .submit(
            RegressionRequest(
              runId: 'r1',
              tests: [spec(FormalConfig(sbyFile: sbyFile, task: 'prove'))],
            ),
          )
          .toList();
      return events.whereType<TestFinished>().single.result;
    }

    const job = 'SBY 1:00:00 [/w/prove]';

    const failed =
        '$job jsonl: {"time": 0.3, "task_name": "prove", "mode": "prove", '
        '"engine": "engine_0", "name": "top.a_resp", '
        '"location": "a.sv:38.11-38.89", "kind": "ASSERT", '
        '"status": "FAIL", "depth": 6}';

    test("in prove mode, the failing property's step, not the induction "
        'depth', () async {
      final result = await runThroughScheduler([
        '$job engine_0.basecase: ##   0:00:00  Checking assertions in step 6..',
        failed,
        '$job engine_0.induction: ##   0:00:00  Trying induction in step 19..',
        '$job DONE (FAIL, rc=2)',
      ]);
      expect(result.metrics['formal.depth_reached'], '19');
      expect(result.metrics['formal.property.0.step'], '6');
      expect(
        result.failureMessage,
        startsWith('property violated at step 6:'),
      );
    });

    test('in prove mode with no property step, no step is named', () async {
      final result = await runThroughScheduler([
        '$job engine_0.induction: ##   0:00:00  Trying induction in step 19..',
        '$job DONE (FAIL, rc=2)',
      ]);
      expect(
        result.failureMessage,
        startsWith('property violated: SymbiYosys found a counterexample'),
      );
    });

    test('a bmc run, which stops at the failure, may fall back to the '
        'deepest step', () async {
      File(sbyFile).writeAsStringSync(
        '[tasks]\nprove\n\n[options]\nmode bmc\ndepth 12\n\n[engines]\n'
        'smtbmc\n\n[script]\nread -formal handshake_imm.sv\n'
        'prep -top handshake_imm\n\n[files]\nhandshake_imm.sv\n',
      );
      final result = await runThroughScheduler([
        '$job engine_0: ##   0:00:00  Checking assertions in step 4..',
        '$job DONE (FAIL, rc=2)',
      ]);
      expect(
        result.failureMessage,
        startsWith('property violated at step 4:'),
      );
    });
  });

  group("the configured depth is the task's own", () {
    // Three tasks, as sby reads them: `prove` takes the unscoped depth 20,
    // `cover` its own `cover: depth 40` (the log shows
    // `yosys-smtbmc ... -t 40`), and `prove_pdr` runs abc pdr, which has no
    // bound and never reads depth.
    const sby =
        '[tasks]\nprove\ncover\nprove_pdr\n\n'
        '[options]\nprove: mode prove\ndepth 20\ncover: mode cover\n'
        'cover: depth 40\nprove_pdr: mode prove\n\n'
        '[engines]\nprove: smtbmc\ncover: smtbmc\nprove_pdr: abc pdr\n\n'
        '[script]\nread -formal handshake_imm.sv\nprep -top handshake_imm\n\n'
        '[files]\nhandshake_imm.sv\n';

    Future<String?> depthOf(String task) async {
      File(sbyFile).writeAsStringSync(sby);
      final recorder = _Recorder(
        process: _FakeProcess(
          stdoutLines: ['SBY 1:00:00 [handshake_imm_$task] DONE (PASS, rc=0)'],
        ),
      );
      final done = await finished(
        SbyDriver(launcher: recorder.launch),
        request(FormalConfig(sbyFile: sbyFile, task: task)),
      );
      return done.metrics[SbyDriver.kMetricDepthConfigured];
    }

    test('prove reports 20', () async {
      expect(await depthOf('prove'), '20');
    });

    test('cover reports its own 40, not the first depth in the file', () async {
      expect(await depthOf('cover'), '40');
    });

    test('abc pdr reports no depth', () async {
      expect(await depthOf('prove_pdr'), isNull);
    });
  });

  group("with no mode in the records, the task's own mode decides", () {
    // `prove: mode prove` comes first, so the file's first mode is prove;
    // sby runs the `cover` task in cover mode, where only covers count. The
    // records name no mode and there is no status.sqlite, so the .sby is all
    // the reconciliation has.
    const sby =
        '[tasks]\nprove\ncover\n\n'
        '[options]\nprove: mode prove\ncover: mode cover\n\n'
        '[engines]\nsmtbmc\n\n'
        '[script]\nread -formal handshake_imm.sv\nprep -top handshake_imm\n\n'
        '[files]\nhandshake_imm.sv\n';
    const job = 'SBY 1:00:00 [handshake_imm_cover]';
    String record(String kind, String location, String status) =>
        '$job jsonl: {"time": 0.1, "task_name": "cover", '
        '"engine": "engine_0", "name": "top.p", "location": "$location", '
        '"kind": "$kind", "status": "$status", "depth": 3}';

    test('a reached cover with an unchecked assert is a pass', () async {
      File(sbyFile).writeAsStringSync(sby);
      final done = await finished(
        SbyDriver(
          launcher: _Recorder(
            process: _FakeProcess(
              stdoutLines: [
                record('COVER', 'handshake_imm.sv:10.1-10.9', 'PASS'),
                // Declared in the cover task too, and never checked there.
                record('ASSERT', 'handshake_imm.sv:12.1-12.9', 'UNKNOWN'),
                '$job DONE (PASS, rc=0)',
              ],
            ),
          ).launch,
        ),
        request(FormalConfig(sbyFile: sbyFile, task: 'cover')),
      );
      expect(done.status, TestStatus.pass);
      expect(done.metrics[SbyDriver.kMetricMode], 'cover');
      expect(done.metrics['formal.verdict'], 'PASS');
      expect(done.metrics['formal.properties'], '1');
      expect(done.metrics['formal.verdict_disagreement'], '0');
    });
  });

  group('trace containment', () {
    test('an announced trace outside the task directory is refused', () async {
      final outside = File(p.join(root.path, 'secret.vcd'))
        ..writeAsStringSync('x');
      final recorder = _Recorder(
        process: _FakeProcess(
          stdoutLines: [
            'SBY 1:00:00 [t] summary: counterexample trace: ${outside.path}',
            'SBY 1:00:00 [t] DONE (FAIL, rc=2)',
          ],
          exit: 2,
        ),
      );
      final events =
          await SbyDriver(
                launcher: recorder.launch,
              )
              .execute(request(FormalConfig(sbyFile: sbyFile, task: 'prove')))
              .toList();
      final done = events.whereType<TestExecutionFinished>().single;
      expect(done.waveformPath, isNull);
      expect(done.metrics['formal.trace_unresolved'], outside.path);
      // A driver fault reaches the run log (and stderr), never only
      // developer.log, which a release build does not show.
      expect(
        events.whereType<TestLogLine>().where(
          (l) => l.fromStderr && l.line.startsWith('sby: trace '),
        ),
        hasLength(1),
      );
    });

    test('a symlink in the task directory that points out is refused', () async {
      final outside = File(p.join(root.path, 'secret.vcd'))
        ..writeAsStringSync('x');
      final recorder = _Recorder(
        process: _FakeProcess(
          stdoutLines: [
            'SBY 1:00:00 [t] summary: counterexample trace: engine_0/trace.vcd',
            'SBY 1:00:00 [t] DONE (FAIL, rc=2)',
          ],
          exit: 2,
        ),
        onSpawn: (args) {
          final taskDir = args[args.indexOf('-d') + 1];
          Directory(p.join(taskDir, 'engine_0')).createSync(recursive: true);
          Link(
            p.join(taskDir, 'engine_0', 'trace.vcd'),
          ).createSync(outside.path);
        },
      );
      final done = await finished(
        SbyDriver(launcher: recorder.launch),
        request(FormalConfig(sbyFile: sbyFile, task: 'prove')),
      );
      expect(done.waveformPath, isNull);
      expect(done.metrics['formal.trace_unresolved'], 'engine_0/trace.vcd');
    });

    test('a .yw witness maps to the VCD beside it', () {
      final taskDir = Directory(p.join(workDir.path, 'prove'))..createSync();
      writeTrace(['-d', taskDir.path]);
      expect(
        SbyDriver().resolveTrace('x/engine_0/trace.yw', taskDir.path),
        p.join(taskDir.path, 'engine_0', 'trace.vcd'),
      );
    });
  });

  group('demo mode replays a capture through the same readers', () {
    String demoCase({required String task, required int exit}) {
      final outputs = Directory(p.join(root.path, 'demo'))..createSync();
      final caseDir = Directory(p.join(outputs.path, 't'))..createSync();
      File(
        p.join(_corpus, 'captured', task, 'sby.log'),
      ).copySync(p.join(caseDir.path, 'sby.log'));
      File(
        p.join(_corpus, 'captured', 'status.sqlite'),
      ).copySync(p.join(caseDir.path, 'status.sqlite'));
      final trace = File(
        p.join(_corpus, 'captured', task, 'engine_0', 'trace.vcd'),
      );
      if (trace.existsSync()) {
        Directory(p.join(caseDir.path, 'engine_0')).createSync();
        trace.copySync(p.join(caseDir.path, 'engine_0', 'trace.vcd'));
      }
      File(p.join(caseDir.path, 'case.json')).writeAsStringSync(
        jsonEncode({
          'log': 'sby.log',
          'traces': [if (trace.existsSync()) 'engine_0/trace.vcd'],
          'status_db': 'status.sqlite',
          'exit_code': exit,
        }),
      );
      return outputs.path;
    }

    test('prove_bug replays to FAIL with its counterexample', () async {
      final recorder = _Recorder();
      final done = await finished(
        SbyDriver(launcher: recorder.launch),
        request(
          FormalConfig(
            task: 'prove_bug',
            mode: FormalRunMode.demo,
            demoOutputs: demoCase(task: 'prove_bug', exit: 2),
          ),
        ),
      );
      expect(recorder.spawns, isEmpty, reason: 'demo spawns nothing');
      expect(done.metrics['formal.run_mode'], 'demo');
      expect(done.metrics['formal.verdict'], 'FAIL');
      expect(done.metrics['formal.properties_failed'], '1');
      expect(done.waveformPath, endsWith(p.join('engine_0', 'trace.vcd')));
    });

    test('prove replays to PASS with every property proved', () async {
      final done = await finished(
        SbyDriver(),
        request(
          FormalConfig(
            task: 'prove',
            mode: FormalRunMode.demo,
            demoOutputs: demoCase(task: 'prove', exit: 0),
          ),
        ),
      );
      expect(done.status, TestStatus.pass);
      expect(done.metrics['formal.verdict'], 'PASS');
      expect(done.metrics['formal.properties'], '3');
      expect(done.metrics['formal.verdict_disagreement'], '0');
    });

    group('property locations match a real run (project-relative)', () {
      // The project keeps its source in `formal/` and the job file in `ci/`;
      // the job's [files] line `../formal/handshake_imm.sv` is what maps the
      // task-local copy name back to the project path, so the expected
      // location is derived from that line and the captured log's spelling
      // (`handshake_imm.sv:45.15-45.38`), not from the driver.
      late String ciSby;
      late String projectRoot;

      setUp(() {
        projectRoot = p.join(root.path, 'project');
        Directory(p.join(projectRoot, 'formal')).createSync();
        Directory(p.join(projectRoot, 'ci')).createSync();
        File(
          p.join(projectRoot, 'handshake_imm.sv'),
        ).renameSync(p.join(projectRoot, 'formal', 'handshake_imm.sv'));
        final text = File(sbyFile).readAsStringSync().replaceFirst(
          RegExp(r'\[files\]\s*handshake_imm\.sv\s*$'),
          '[files]\n../formal/handshake_imm.sv\n',
        );
        ciSby = p.join(projectRoot, 'ci', 'handshake_imm.sby');
        File(ciSby).writeAsStringSync(text);
        expect(text, contains('../formal/handshake_imm.sv'));
      });

      Future<TestExecutionFinished> replay({String? sby}) async {
        final recorder = _Recorder();
        final done = await finished(
          SbyDriver(launcher: recorder.launch),
          request(
            FormalConfig(
              sbyFile: sby,
              task: 'prove_bug',
              projectRoot: projectRoot,
              mode: FormalRunMode.demo,
              demoOutputs: demoCase(task: 'prove_bug', exit: 2),
            ),
          ),
        );
        expect(recorder.spawns, isEmpty);
        return done;
      }

      String failingLocation(TestExecutionFinished done) {
        final n = [
          for (var i = 0; i < 3; i++)
            if (done.metrics['formal.property.$i.status'] == 'counterexample')
              i,
        ].single;
        return done.metrics['formal.property.$n.location']!;
      }

      test('with the .sby present, the location is the project path', () async {
        final done = await replay(sby: ciSby);
        expect(failingLocation(done), 'formal/handshake_imm.sv:45.15-45.38');
      });

      test('demo and a real run record the same location', () async {
        final real = await finished(
          SbyDriver(
            launcher: _Recorder(
              process: _FakeProcess(
                stdoutLines: _capturedLog('prove_bug'),
                exit: 2,
              ),
              onSpawn: writeTrace,
            ).launch,
          ),
          request(
            FormalConfig(
              sbyFile: ciSby,
              task: 'prove_bug',
              projectRoot: projectRoot,
            ),
          ),
        );
        final demo = await replay(sby: ciSby);
        expect(failingLocation(demo), failingLocation(real));
      });

      test('with no .sby file, the task-local location is kept and '
          'the replay says so', () async {
        final lines = <String>[];
        final recorder = _Recorder();
        final events = await SbyDriver(launcher: recorder.launch)
            .execute(
              request(
                FormalConfig(
                  sbyFile: p.join(projectRoot, 'ci', 'missing.sby'),
                  task: 'prove_bug',
                  projectRoot: projectRoot,
                  mode: FormalRunMode.demo,
                  demoOutputs: demoCase(task: 'prove_bug', exit: 2),
                ),
              ),
            )
            .toList();
        for (final e in events.whereType<TestLogLine>()) {
          lines.add(e.line);
        }
        final done = events.whereType<TestExecutionFinished>().single;
        expect(failingLocation(done), 'handshake_imm.sv:45.15-45.38');
        expect(lines.any((l) => l.contains('[files]')), isTrue);
      });

      test('an unreadable .sby keeps the task-local location, never a path '
          'beside the .sby', () async {
        File(ciSby).setLastModifiedSync(DateTime.now());
        final chmod = Process.runSync('chmod', ['000', ciSby]);
        expect(chmod.exitCode, 0);
        addTearDown(() => Process.runSync('chmod', ['644', ciSby]));
        final done = await replay(sby: ciSby);
        expect(failingLocation(done), 'handshake_imm.sv:45.15-45.38');
      });
    });

    test('a demo case name that is a path is refused', () async {
      final done = await finished(
        SbyDriver(),
        request(
          FormalConfig(
            task: 'prove',
            mode: FormalRunMode.demo,
            demoOutputs: root.path,
            demoCase: '../work',
          ),
        ),
      );
      expect(done.status, TestStatus.fail);
      expect(done.failureMessage, contains('single directory name'));
    });
  });
}
