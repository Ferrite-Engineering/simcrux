// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A failed cocotb test says which assertion failed: the message is the
// `<failure>`'s `<type>: <message>` from results.xml, the log line is the one
// that carries it, and the row records the simulation time it failed at.
//
// The fixture (test/fixtures/cocotb_assertion) reproduces the counter case of
// the report: cocotb 2.1 on Icarus, `AssertionError: q is 2, expected 99`, the
// traceback header on log line 17 and the exception on line 20.
//
// MUTATION: make the driver skip the junit message, or make firstFailingLine
// return the traceback header again, and the tests below fail (see the
// commit message for the by-hand run).

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_mcp/crux_mcp.dart' show Confinement;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/interfaces/simulator_driver.dart';
import 'package:simcrux/domain/models/pass_fail_config.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/headless/sim_document.dart';
import 'package:simcrux/services/job_scheduler/failure_message.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart'
    show TestProcess;
import 'package:simcrux/services/remote/cxp/simulation_failure_time.dart';
import 'package:simcrux/services/result_store/streaming_result_row.dart';
import 'package:simcrux/services/simulator/cocotb_driver.dart';
import 'package:simcrux/services/simulator/cocotb_junit.dart';
import 'package:simcrux/services/simulator/python_traceback_reducer.dart';

const String _fixtures = 'test/fixtures/cocotb_assertion';

String _fixture(String name) =>
    File(p.join(_fixtures, name)).readAsStringSync();

const String _issueMessage = 'AssertionError: q is 2, expected 99';

class _Make implements TestProcess {
  @override
  Stream<String> get stdout => Stream<String>.fromIterable(
    _fixture('run.log').split('\n').where((l) => l.isNotEmpty),
  );

  @override
  Stream<String> get stderr => const Stream<String>.empty();

  @override
  Future<int> get exitCode async => 0;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

Future<TestExecutionFinished> _runDriver(
  Directory wd,
  String resultsXml,
) async {
  File(p.join(wd.path, 'results.xml')).writeAsStringSync(resultsXml);
  final driver = CocotbDriver(
    launcher:
        (
          executable,
          args, {
          environment,
          workingDirectory,
        }) async => _Make(),
  );
  final events = await driver
      .execute(
        ExecuteRequest(
          test: TestSpec(
            id: 'c/counts',
            name: 'counts',
            suiteName: 'c',
            simulatorId: 'cocotb',
            top: 'cnt',
            sources: const <String>[],
          ),
          workingDirectory: wd.path,
          compileResult: null,
          binaryConfig: const SimulatorBinaryConfig(simulatorId: 'cocotb'),
        ),
      )
      .toList();
  return events.whereType<TestExecutionFinished>().single;
}

String _suite(Object cases) {
  final body = cases is List ? cases.join() : cases;
  return '<testsuites><testsuite name="all">$body</testsuite></testsuites>';
}

void main() {
  const exitCode = ExitCodePassFailConfig();

  group('the fixture is the issue', () {
    test('header on line 17, the exception on line 20', () {
      final lines = _fixture('run.log').split('\n');
      expect(lines[16].trim(), 'Traceback (most recent call last):');
      expect(lines[19].trim(), _issueMessage);
    });
  });

  group('CocotbJunitReport.failureSummary', () {
    test('is `<type>: <message>` of the failure', () {
      final report = parseCocotbJunit(_fixture('results.xml'))!;
      expect(report.failureSummary, _issueMessage);
    });

    test('the first failing case in file order wins', () {
      final report = parseCocotbJunit(
        _suite(<String>[
          '<testcase classname="t" name="a"/>',
          '<testcase classname="t" name="b"><failure message="first" type="ValueError"/></testcase>',
          '<testcase classname="t" name="c"><failure message="second" type="KeyError"/></testcase>',
        ]),
      )!;
      expect(report.failureSummary, 'ValueError: first');
    });

    test('an error case counts, a skip and a pass do not', () {
      final report = parseCocotbJunit(
        _suite(<String>[
          '<testcase classname="t" name="a"><skipped message="why"/></testcase>',
          '<testcase classname="t" name="b"><error message="boom" type="RuntimeError"/></testcase>',
        ]),
      )!;
      expect(report.failureSummary, 'RuntimeError: boom');
      expect(
        parseCocotbJunit(
          _suite('<testcase classname="t" name="a"/>'),
        )!.failureSummary,
        isNull,
      );
    });

    test('only the first line of a multi-line message, no type is fine', () {
      final report = parseCocotbJunit(
        _suite(
          '<testcase classname="t" name="b"><failure message="deliberate failure&#10;assert False"/></testcase>',
        ),
      )!;
      expect(report.failureSummary, 'deliberate failure');
    });

    test('a message that already opens with the type is not doubled', () {
      final report = parseCocotbJunit(
        _suite(
          '<testcase classname="t" name="b"><failure message="AssertionError: x" type="AssertionError"/></testcase>',
        ),
      )!;
      expect(report.failureSummary, 'AssertionError: x');
    });

    test('a type alone, and nothing at all', () {
      expect(
        parseCocotbJunit(
          _suite(
            '<testcase classname="t" name="b"><failure type="TimeoutError"/></testcase>',
          ),
        )!.failureSummary,
        'TimeoutError',
      );
      expect(
        parseCocotbJunit(
          _suite('<testcase classname="t" name="b"><failure/></testcase>'),
        )!.failureSummary,
        isNull,
      );
    });

    test('is bounded', () {
      final report = parseCocotbJunit(
        _suite(
          '<testcase classname="t" name="b"><failure message="${'x' * 1000}" type="E"/></testcase>',
        ),
      )!;
      expect(report.failureSummary!.length, kDerivedFailureMessageMaxChars);
      expect(report.failureSummary, endsWith('…'));
    });
  });

  group('CocotbJunitReport.failureTime', () {
    test('is the failing case sim time in ns', () {
      final report = parseCocotbJunit(_fixture('results.xml'))!;
      expect(report.failureTime, '50ns');
    });

    // Cocotb (regression.py `_execute`) starts every test after the first that
    // runs one `Timer(1)` later and measures each duration from that test's
    // own start, so a sum of durations falls one simulator step short per
    // earlier test. results.xml does not record the step, so no sum is given.
    test('is absent when a case ran before it: durations do not add up', () {
      final report = parseCocotbJunit(
        _suite(<String>[
          '<testcase classname="t" name="a" sim_time_ns="10.0"/>',
          '<testcase classname="t" name="s" sim_time_ns="0.0"><skipped/></testcase>',
          '<testcase classname="t" name="b" sim_time_ns="20.5"><failure message="m" type="E"/></testcase>',
        ]),
      )!;
      expect(report.failureTime, isNull);
    });

    test('is its own time when only skipped cases come before it', () {
      final report = parseCocotbJunit(
        _suite(<String>[
          '<testcase classname="t" name="s" sim_time_ns="0.0"><skipped/></testcase>',
          '<testcase classname="t" name="b" sim_time_ns="20.5"><failure message="m" type="E"/></testcase>',
        ]),
      )!;
      expect(report.failureTime, '20.5ns');
    });

    test('is absent when the failing case has no time', () {
      final report = parseCocotbJunit(
        _suite(
          '<testcase classname="t" name="b"><failure message="m" type="E"/></testcase>',
        ),
      )!;
      expect(report.failureTime, isNull);
    });

    test('is absent when a case before it has none: no approximation', () {
      final report = parseCocotbJunit(
        _suite(<String>[
          '<testcase classname="t" name="a"/>',
          '<testcase classname="t" name="b" sim_time_ns="20.0"><failure message="m" type="E"/></testcase>',
        ]),
      )!;
      expect(report.failureTime, isNull);
    });

    test('is absent for a clean run', () {
      final report = parseCocotbJunit(
        _suite('<testcase classname="t" name="a" sim_time_ns="1.0"/>'),
      )!;
      expect(report.failureTime, isNull);
    });

    test('is always a CXP time with a unit', () {
      for (final ns in <String>['50.0', '30.000000000000004', '0.0', '1e-7']) {
        final report = parseCocotbJunit(
          _suite(
            '<testcase classname="t" name="b" sim_time_ns="$ns"><failure message="m" type="E"/></testcase>',
          ),
        )!;
        final time = report.failureTime;
        expect(time, isNotNull, reason: ns);
        final parsed = CxpTime.tryParse(time!);
        expect(parsed, isNotNull, reason: '$ns -> $time');
        expect(parsed!.isTicks, isFalse, reason: time);
      }
    });
  });

  group('CocotbDriver on the fixture run', () {
    late Directory wd;
    setUp(() => wd = Directory.systemTemp.createTempSync('simcrux_cocotb_92_'));
    tearDown(() => wd.deleteSync(recursive: true));

    test('the finished event carries the assertion and its time', () async {
      final finished = await _runDriver(wd, _fixture('results.xml'));
      expect(finished.status, TestStatus.fail);
      expect(finished.failureMessage, _issueMessage);
      expect(finished.metrics[kSimFailureTimeMetric], '50ns');
    });

    test('a clean run has neither', () async {
      final finished = await _runDriver(
        wd,
        _suite('<testcase classname="t" name="a" sim_time_ns="10.0"/>'),
      );
      expect(finished.status, TestStatus.pass);
      expect(finished.failureMessage, isNull);
      expect(finished.metrics.containsKey(kSimFailureTimeMetric), isFalse);
    });

    test('simulationFailureTimeFor returns the cocotb time', () async {
      final finished = await _runDriver(wd, _fixture('results.xml'));
      final result = TestResult(
        testId: 'c/counts',
        runId: 'r',
        status: TestStatus.fail,
        startedAt: DateTime.utc(2026, 12, 20),
        finishedAt: DateTime.utc(2026, 12, 20),
        failureMessage: finished.failureMessage,
        metrics: finished.metrics,
      );
      expect(simulationFailureTimeFor(result), CxpTime.tryParse('50ns'));
    });
  });

  group('firstFailingLine, the traceback rule', () {
    test('the exception line wins over the header on the fixture log', () {
      expect(
        firstFailingLine(
          config: exitCode,
          stdout: _fixture('run.log'),
          stderr: '',
        ),
        _issueMessage,
      );
    });

    test('flush-left traceback: the exception line', () {
      expect(
        firstFailingLine(
          config: exitCode,
          stdout:
              'hello\nTraceback (most recent call last):\n'
              '  File "x.py", line 1, in <module>\n'
              'ValueError: bad value\nbye',
          stderr: '',
        ),
        'ValueError: bad value',
      );
    });

    test('the header stays when no exception line follows', () {
      expect(
        firstFailingLine(
          config: exitCode,
          stdout:
              'Traceback (most recent call last):\n'
              '  File "x.py", line 1, in <module>\n'
              'the log was cut here',
          stderr: '',
        ),
        'Traceback (most recent call last):',
      );
      expect(
        firstFailingLine(
          config: exitCode,
          stdout: 'Traceback (most recent call last):',
          stderr: '',
        ),
        'Traceback (most recent call last):',
      );
    });

    test('an exception line of a later, unrelated block is not taken', () {
      expect(
        firstFailingLine(
          config: exitCode,
          stdout:
              'Traceback (most recent call last):\n'
              'done\n'
              'ValueError: from somewhere else',
          stderr: '',
        ),
        'Traceback (most recent call last):',
      );
    });

    test('an earlier error line still wins over a later traceback', () {
      expect(
        firstFailingLine(
          config: exitCode,
          stdout:
              'ERROR: scoreboard mismatch\nTraceback (most recent call last):\n'
              'KeyError: x',
          stderr: '',
        ),
        'ERROR: scoreboard mismatch',
      );
    });
  });

  group('PythonTracebackReducer, EQY and RISCOF shapes as before', () {
    test('a flush-left traceback reduces to its terminal line', () {
      expect(
        PythonTracebackReducer.reduce(
          'INFO | running\n'
          'Traceback (most recent call last):\n'
          '  File "/venv/bin/eqy", line 8, in <module>\n'
          '    main()\n'
          "FileNotFoundError: [Errno 2] No such file: 'a.sby'\n"
          'trailing\n',
        ),
        "FileNotFoundError: [Errno 2] No such file: 'a.sby'",
      );
    });

    test('a column-indented traceback (a log record) reduces the same', () {
      expect(
        PythonTracebackReducer.reduce(
          '    Traceback (most recent call last):\n'
          '      File "x.py", line 1, in f\n'
          '        g()\n'
          '    AssertionError: nope\n',
        ),
        'AssertionError: nope',
      );
    });
  });

  group('the row points at the assertion', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('simcrux_row_92_'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('location.line is the log line that carries the message', () async {
      final log = File(p.join(dir.path, 'stdout.log'))
        ..writeAsStringSync(_fixture('run.log'));
      final row = StreamingResultRow(
        testId: 'c/counts',
        status: TestStatus.fail,
        runtime: Duration.zero,
        startedAt: DateTime.utc(2026, 12, 20),
        stdoutPath: log.path,
        failureMessage: _issueMessage,
        metrics: const <String, String>{kSimFailureTimeMetric: '50ns'},
      );
      final json = await testRowJson(
        row,
        runId: 'r',
        scope: SimReadScope(<Confinement>[Confinement(dir.path)]),
      );
      expect(json['failure_message'], _issueMessage);
      expect((json['location']! as Map)['line'], 20);
      expect((json['metrics']! as Map)[kSimFailureTimeMetric], '50ns');
    });
  });
}
