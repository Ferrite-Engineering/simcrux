// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/hdl_language.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/enums/waveform_capture_policy.dart';
import 'package:simcrux/domain/interfaces/job_scheduler.dart';
import 'package:simcrux/domain/interfaces/simulator_driver.dart';
import 'package:simcrux/domain/models/formal_config.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/domain/models/regression_request.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/domain/models/waveform_policy.dart';
import 'package:simcrux/headless/sim_document.dart';
import 'package:simcrux/services/job_scheduler/dump_retention.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/result_store/streaming_result_row.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

// Under `waveform.capture: always` a passing test keeps its work folder
// exactly as a failing test does, whether or not it wrote a waveform, and its
// result names its log (simcrux#91). A passing SymbiYosys `prove` writes no
// trace, and before this its folder was swept with the only evidence of the
// proof: `stdout_path` and `location.file` came back null.
//
// The expected log content below is SymbiYosys's own output format for the
// issue's c.sv / c.sby (prove + cover, smtbmc z3, depth 10), as `sby` 0.70
// prints it: the `summary: successful proof by k-induction.` line of a
// passing prove, `DONE (PASS, rc=0)`, and the `logfile.txt` and `status`
// files it leaves in the task directory given by `-d`.

/// Passes every test without writing a waveform, printing one line.
class _PassNoWaveDriver implements SimulatorDriver {
  @override
  String get id => 'fake';

  @override
  String get displayName => 'Fake';

  @override
  SimulatorCapabilities get capabilities => SimulatorCapabilities(
    supportedLanguages: const {HdlLanguage.verilog},
    supportsVcd: true,
    supportsFst: false,
    supportsCocotb: false,
    requiresSeparateCompileStep: false,
    emitsStructuredOutput: false,
  );

  @override
  Future<String?> detectVersion(SimulatorBinaryConfig config) async => 'fake';

  @override
  Future<CompileResult> compile(CompileRequest request) async =>
      const CompileResult(
        success: true,
        artifactPath: 'noop',
        stdout: '',
        stderr: '',
      );

  @override
  Stream<TestExecutionEvent> execute(ExecuteRequest request) async* {
    final started = DateTime.now().toUtc();
    yield TestLogLine(
      line: 'all checks passed',
      fromStderr: false,
      timestamp: started,
    );
    yield TestExecutionFinished(
      status: TestStatus.pass,
      exitCode: 0,
      startedAt: started,
      finishedAt: DateTime.now().toUtc(),
    );
  }

  @override
  void cancel(String testId) {}
}

/// Stands in for `sby -f -d <work>/<task> c.sby <task>` on the issue's
/// design: writes the task directory SymbiYosys leaves (its `logfile.txt`
/// and `status`, and for `cover` the trace) and streams the same log.
class _SbyShapedDriver implements SimulatorDriver {
  @override
  String get id => 'sby';

  @override
  String get displayName => 'SymbiYosys (fake)';

  @override
  SimulatorCapabilities get capabilities => SimulatorCapabilities(
    supportedLanguages: const {HdlLanguage.systemVerilog},
    supportsVcd: true,
    supportsFst: false,
    supportsCocotb: false,
    requiresSeparateCompileStep: false,
    emitsStructuredOutput: false,
  );

  @override
  Future<String?> detectVersion(SimulatorBinaryConfig config) async => '0.70';

  @override
  Future<CompileResult> compile(CompileRequest request) async =>
      const CompileResult(
        success: true,
        artifactPath: null,
        stdout: '',
        stderr: '',
      );

  static const String _proveLog = '''
SBY 16:00:00 [c_prove] Copy 'c.sv' to 'c_prove/src/c.sv'.
SBY 16:00:00 [c_prove] engine_0.basecase: starting process "cd c_prove; yosys-smtbmc -s z3 --presat -t 10 model/design_smt2.smt2"
SBY 16:00:01 [c_prove] engine_0.basecase: finished (returncode=0)
SBY 16:00:01 [c_prove] engine_0.induction: finished (returncode=0)
SBY 16:00:01 [c_prove] engine_0: Status returned by engine for induction: pass
SBY 16:00:01 [c_prove] summary: Elapsed clock time [H:MM:SS (secs)]: 0:00:01 (1)
SBY 16:00:01 [c_prove] summary: engine_0 (smtbmc z3) returned pass for induction
SBY 16:00:01 [c_prove] summary: engine_0 (smtbmc z3) returned pass for basecase
SBY 16:00:01 [c_prove] summary: successful proof by k-induction.
SBY 16:00:01 [c_prove] DONE (PASS, rc=0)''';

  static const String _coverLog = '''
SBY 16:00:02 [c_cover] engine_0: ##   0:00:00  Reached cover statement at c.sv:6.25-6.40 (c_two) in step 2.
SBY 16:00:02 [c_cover] engine_0: ##   0:00:00  Writing trace to VCD file: engine_0/trace0.vcd
SBY 16:00:02 [c_cover] summary: engine_0 (smtbmc z3) returned pass
SBY 16:00:02 [c_cover] DONE (PASS, rc=0)''';

  static List<String> logFor(String task) =>
      (task == 'prove' ? _proveLog : _coverLog).split('\n');

  @override
  Stream<TestExecutionEvent> execute(ExecuteRequest request) async* {
    final started = DateTime.now().toUtc();
    final task = request.test.formal!.task!;
    final taskDir = Directory(p.join(request.workingDirectory, task))
      ..createSync(recursive: true);
    final lines = logFor(task);
    File(p.join(taskDir.path, 'logfile.txt')).writeAsStringSync(
      '${lines.join('\n')}\n',
    );
    File(p.join(taskDir.path, 'status')).writeAsStringSync('PASS 0 1\n');
    String? trace;
    if (task == 'cover') {
      trace = p.join(taskDir.path, 'engine_0', 'trace0.vcd');
      File(trace)
        ..createSync(recursive: true)
        ..writeAsStringSync(r'$enddefinitions $end');
    }
    for (final line in lines) {
      yield TestLogLine(line: line, fromStderr: false, timestamp: started);
    }
    yield TestExecutionFinished(
      status: TestStatus.pass,
      exitCode: 0,
      startedAt: started,
      finishedAt: DateTime.now().toUtc(),
      waveformPath: trace,
    );
  }

  @override
  void cancel(String testId) {}
}

RegressionConfig _config() => RegressionConfig(
  projectFilePath: '/fake/simcrux.yaml',
  schemaVersion: '1',
  suites: const [],
  simulatorBinaries: const {},
);

TestSpec _spec(
  String id, {
  WaveformCapturePolicy capture = WaveformCapturePolicy.always,
  String simulator = 'fake',
  FormalConfig? formal,
}) => TestSpec(
  id: id,
  name: id.split('/').last,
  suiteName: id.split('/').first,
  simulatorId: simulator,
  top: 'c',
  timeout: const Duration(seconds: 30),
  waveform: WaveformPolicy(capture: capture),
  formal: formal,
);

/// The row `--export json`, `results.ndjson` readers and the MCP `run` /
/// `test` documents build from [result].
StreamingResultRow _rowOf(TestResult result, TestSpec spec) =>
    StreamingResultRow(
      testId: result.testId,
      testName: spec.name,
      suiteName: spec.suiteName,
      simulatorId: spec.simulatorId,
      status: result.status,
      runtime: Duration.zero,
      startedAt: result.startedAt,
      finishedAt: result.finishedAt,
      exitCode: result.exitCode,
      waveformPath: result.waveformPath,
      stdoutPath: result.stdoutPath,
      stderrPath: result.stderrPath,
      failureMessage: result.failureMessage,
    );

void main() {
  late Directory runRoot;

  setUp(() {
    runRoot = Directory.systemTemp.createTempSync('simcrux_capture_always_');
  });
  tearDown(() {
    if (runRoot.existsSync()) runRoot.deleteSync(recursive: true);
  });

  LocalJobScheduler scheduler(
    SimulatorDriver driver, {
    DumpRetentionPolicy policy = DumpRetentionPolicy.unbounded,
  }) => LocalJobScheduler(
    driverRegistry: SimulatorDriverRegistry({driver.id: driver}),
    config: _config(),
    runRoot: runRoot.path,
    dumpRetentionPolicy: policy,
  );

  Future<List<TestResult>> run(
    LocalJobScheduler s,
    String runId,
    List<TestSpec> specs,
  ) async {
    final events = await s
        .submit(RegressionRequest(runId: runId, tests: specs))
        .toList();
    return events.whereType<TestFinished>().map((e) => e.result).toList();
  }

  Directory workDir(String runId, String segment) =>
      Directory(p.join(runRoot.path, 'runs', runId, segment));

  group('capture: always, a passing test with no waveform', () {
    test('keeps its work folder and names its log', () async {
      final result = (await run(scheduler(_PassNoWaveDriver()), 'r1', [
        _spec('s/a'),
      ])).single;
      expect(result.status, TestStatus.pass);
      expect(result.waveformPath, isNull);
      expect(workDir('r1', 's_a').existsSync(), isTrue);
      expect(result.stdoutPath, isNotNull);
      expect(
        result.stdoutPath,
        p.join(workDir('r1', 's_a').path, LocalJobScheduler.kStdoutLogName),
      );
      expect(
        File(result.stdoutPath!).readAsStringSync(),
        contains('all checks passed'),
      );
      expect(result.stderrPath, isNotNull);
      expect(
        File(
          p.join(workDir('r1', 's_a').path, kRetainedPassingMarker),
        ).existsSync(),
        isTrue,
        reason: 'a kept passing folder is marked so it ranks behind failures',
      );
    });

    test('under on_failure is swept and names no log (unchanged)', () async {
      final result = (await run(scheduler(_PassNoWaveDriver()), 'r1', [
        _spec('s/b', capture: WaveformCapturePolicy.onFailure),
      ])).single;
      expect(result.status, TestStatus.pass);
      expect(workDir('r1', 's_b').existsSync(), isFalse);
      expect(result.stdoutPath, isNull);
      expect(result.stderrPath, isNull);
    });

    test('under never is swept and names no log (unchanged)', () async {
      final result = (await run(scheduler(_PassNoWaveDriver()), 'r1', [
        _spec('s/c', capture: WaveformCapturePolicy.never),
      ])).single;
      expect(workDir('r1', 's_c').existsSync(), isFalse);
      expect(result.stdoutPath, isNull);
    });
  });

  group("the issue's c.sby: prove and cover under capture: always", () {
    final prove = _spec(
      'f/p',
      simulator: 'sby',
      formal: const FormalConfig(sbyFile: 'c.sby', task: 'prove'),
    );
    final cover = _spec(
      'f/v',
      simulator: 'sby',
      formal: const FormalConfig(sbyFile: 'c.sby', task: 'cover'),
    );

    test('both keep their folders; the proof keeps logfile.txt and status, '
        "and its row's log holds the summary line", () async {
      final results = await run(scheduler(_SbyShapedDriver()), 'r1', [
        prove,
        cover,
      ]);
      final p0 = results.singleWhere((r) => r.testId == 'f/p');
      final v0 = results.singleWhere((r) => r.testId == 'f/v');
      expect(p0.status, TestStatus.pass);
      expect(v0.status, TestStatus.pass);

      // The proof: no trace, but its folder and SymbiYosys's own files stay.
      expect(p0.waveformPath, isNull);
      final proveDir = workDir('r1', 'f_p');
      expect(proveDir.existsSync(), isTrue);
      final logfile = File(p.join(proveDir.path, 'prove', 'logfile.txt'));
      expect(logfile.existsSync(), isTrue);
      expect(
        logfile.readAsStringSync(),
        contains('summary: successful proof by k-induction.'),
      );
      expect(
        File(p.join(proveDir.path, 'prove', 'status')).existsSync(),
        isTrue,
      );
      expect(p0.stdoutPath, isNotNull);
      expect(
        File(p0.stdoutPath!).readAsStringSync(),
        contains('summary: successful proof by k-induction.'),
      );

      // The cover keeps its folder and trace, as before.
      expect(v0.waveformPath, isNotNull);
      expect(File(v0.waveformPath!).existsSync(), isTrue);
      expect(v0.stdoutPath, isNotNull);

      // The row a document builds names the proof's log in `stdout_path`
      // and `location.file`.
      final row = await testRowJson(
        _rowOf(p0, prove),
        runId: 'r1',
        scope: SimReadScope.unlimited(),
      );
      expect(row['status'], 'pass');
      expect(row['stdout_path'], p0.stdoutPath);
      final location = row['location']! as Map<String, Object?>;
      expect(location['file'], p0.stdoutPath);
      expect(
        File(location['file']! as String).readAsStringSync(),
        contains('successful proof by k-induction'),
      );
    });

    test('under on_failure the passing proof is swept (unchanged)', () async {
      final results = await run(scheduler(_SbyShapedDriver()), 'r1', [
        _spec(
          'f/p',
          simulator: 'sby',
          capture: WaveformCapturePolicy.onFailure,
          formal: const FormalConfig(sbyFile: 'c.sby', task: 'prove'),
        ),
      ]);
      expect(results.single.status, TestStatus.pass);
      expect(workDir('r1', 'f_p').existsSync(), isFalse);
      expect(results.single.stdoutPath, isNull);
    });
  });

  group('kept passing folders never evict failing ones', () {
    /// An earlier run's failure folder, a day old.
    void earlierFailure(String runId, String testId) {
      final dir = workDir(runId, testId)..createSync(recursive: true);
      File(
        p.join(dir.parent.path, kRunProjectMarker),
      ).writeAsStringSync(projectKeyFor('/fake/simcrux.yaml'));
      File(p.join(dir.path, 'trace.vcd'))
        ..writeAsStringSync('FAIL')
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
    }

    test("a run's passing folders do not push an earlier failure past "
        '--keep-failures', () async {
      earlierFailure('old', 'x');
      earlierFailure('old', 'y');
      final results = await run(
        scheduler(
          _PassNoWaveDriver(),
          policy: const DumpRetentionPolicy(keepLastNFailures: 2),
        ),
        'now',
        [for (var i = 0; i < 3; i++) _spec('s/t$i')],
      );
      for (final r in results) {
        expect(File(r.stdoutPath!).existsSync(), isTrue);
      }
      expect(workDir('old', 'x').existsSync(), isTrue);
      expect(workDir('old', 'y').existsSync(), isTrue);
    });

    test("an earlier run's passing folders go before any failure", () async {
      final s = scheduler(
        _PassNoWaveDriver(),
        policy: const DumpRetentionPolicy(keepLastNFailures: 2),
      );
      // Earlier: two failures (older) and then two kept passes (newer).
      earlierFailure('old', 'x');
      earlierFailure('old', 'y');
      await run(s, 'mid', [_spec('s/p0'), _spec('s/p1')]);
      // A third run: its own passes are protected; the cap of 2 is filled
      // by the two failures, so the middle run's passes are removed even
      // though they are newer than the failures.
      await run(s, 'now', [_spec('s/q0')]);
      expect(workDir('old', 'x').existsSync(), isTrue);
      expect(workDir('old', 'y').existsSync(), isTrue);
      expect(workDir('mid', 's_p0').existsSync(), isFalse);
      expect(workDir('mid', 's_p1').existsSync(), isFalse);
      expect(workDir('now', 's_q0').existsSync(), isTrue);
    });
  });

  group('pruneRetainedDumpsAcrossRuns ranks passing folders last', () {
    late Directory runsRoot;
    setUp(() => runsRoot = runsRootFor(runRoot.path));

    void folder(
      String runId,
      String testId,
      int ageSeconds, {
      bool passing = false,
    }) {
      final dir = Directory(p.join(runsRoot.path, runId, testId))
        ..createSync(recursive: true);
      if (passing) markRetainedPassing(dir);
      for (final f in dir.listSync().whereType<File>()) {
        f.setLastModifiedSync(
          DateTime.now().subtract(Duration(seconds: ageSeconds)),
        );
      }
      File(p.join(dir.path, 'out.log'))
        ..writeAsStringSync('XXXX')
        ..setLastModifiedSync(
          DateTime.now().subtract(Duration(seconds: ageSeconds)),
        );
    }

    test('count: newer passing folders are removed before older failures', () {
      folder('r', 'fail_old', 100);
      folder('r', 'fail_older', 200);
      folder('r', 'pass_new', 1, passing: true);
      folder('r', 'pass_newer', 0, passing: true);
      final deleted = pruneRetainedDumpsAcrossRuns(
        runsRoot,
        const DumpRetentionPolicy(keepLastNFailures: 3),
      );
      expect(deleted, 1);
      final left = Directory(
        p.join(runsRoot.path, 'r'),
      ).listSync().map((e) => p.basename(e.path)).toSet();
      expect(left, {'fail_old', 'fail_older', 'pass_newer'});
    });

    test(
      'bytes: a passing folder never takes a failure out of the ceiling',
      () {
        folder('r', 'fail_a', 100);
        folder('r', 'fail_b', 200);
        folder('r', 'pass_a', 0, passing: true);
        final deleted = pruneRetainedDumpsAcrossRuns(
          runsRoot,
          // Room for two folders' logs (4 bytes each); the marker is empty.
          const DumpRetentionPolicy(maxTotalBytes: 8),
        );
        expect(deleted, 1);
        expect(
          Directory(p.join(runsRoot.path, 'r', 'pass_a')).existsSync(),
          isFalse,
        );
        expect(
          Directory(p.join(runsRoot.path, 'r', 'fail_a')).existsSync(),
          isTrue,
        );
        expect(
          Directory(p.join(runsRoot.path, 'r', 'fail_b')).existsSync(),
          isTrue,
        );
      },
    );

    test('a protected passing folder survives without evicting a failure', () {
      folder('done', 'pass_a', 0, passing: true);
      folder('done', 'pass_b', 0, passing: true);
      folder('earlier', 'fail_a', 100);
      final deleted = pruneRetainedDumpsAcrossRuns(
        runsRoot,
        const DumpRetentionPolicy(keepLastNFailures: 1),
        protectRunIds: const {'done'},
      );
      expect(deleted, 0);
      expect(
        Directory(p.join(runsRoot.path, 'earlier', 'fail_a')).existsSync(),
        isTrue,
      );
    });

    test('a marker below the test folder does not make it passing', () {
      folder('r', 'fail_new', 0);
      File(
          p.join(runsRoot.path, 'r', 'fail_new', 'sub', kRetainedPassingMarker),
        )
        ..createSync(recursive: true)
        ..setLastModifiedSync(
          DateTime.now().subtract(const Duration(seconds: 1)),
        );
      folder('r', 'pass_old', 100, passing: true);
      folder('r', 'fail_old', 200);
      pruneRetainedDumpsAcrossRuns(
        runsRoot,
        const DumpRetentionPolicy(keepLastNFailures: 2),
      );
      expect(
        Directory(p.join(runsRoot.path, 'r', 'fail_new')).existsSync(),
        isTrue,
      );
      expect(
        Directory(p.join(runsRoot.path, 'r', 'fail_old')).existsSync(),
        isTrue,
      );
      expect(
        Directory(p.join(runsRoot.path, 'r', 'pass_old')).existsSync(),
        isFalse,
      );
    });
  });
}
