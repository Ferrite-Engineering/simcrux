// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/enums/waveform_capture_policy.dart';
import 'package:simcrux/domain/interfaces/job_scheduler.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/domain/models/regression_request.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/domain/models/waveform_policy.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/simulator/cocotb_driver.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

// A Cocotb row points at the dump the simulator wrote and at its logs.
//
// Cocotb with `WAVES=1` on Icarus writes `sim_build/<toplevel>.fst` inside
// the folder `make` runs in, which is the test's work folder. Before, the
// driver never looked for it: every Cocotb row had no waveform, a passing
// test's work folder (dump included) was removed, and the row named no log.

/// A `make` that writes a passing `results.xml` and, when [dump] is set, the
/// dump Cocotb's Icarus support writes, then exits 0.
class _Make implements TestProcess {
  _Make(this.workingDirectory, {required this.dump});

  final String workingDirectory;
  final String? dump;

  @override
  Stream<String> get stdout =>
      Stream<String>.fromIterable(const ['** TESTS=1 PASS=1 FAIL=0 SKIP=0 **']);

  @override
  Stream<String> get stderr => const Stream<String>.empty();

  @override
  Future<int> get exitCode async {
    File(p.join(workingDirectory, 'results.xml')).writeAsStringSync(
      '<testsuites name="results">\n'
      '<testsuite name="all" package="all">\n'
      '<testcase name="test_reset" classname="test_uart" sim_time_ns="10.0"/>\n'
      '</testsuite>\n'
      '</testsuites>\n',
    );
    final dump = this.dump;
    if (dump != null) {
      File(p.join(workingDirectory, dump))
        ..parent.createSync(recursive: true)
        ..writeAsStringSync('fst');
    }
    return 0;
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

void main() {
  late Directory runRoot;

  setUp(() {
    runRoot = Directory.systemTemp.createTempSync('simcrux_cocotb_waves_');
  });

  tearDown(() {
    if (runRoot.existsSync()) runRoot.deleteSync(recursive: true);
  });

  Future<TestResult> run({
    required WaveformCapturePolicy capture,
    String? dump,
  }) async {
    final driver = CocotbDriver(
      launcher:
          (
            executable,
            args, {
            environment,
            workingDirectory,
          }) async => _Make(workingDirectory!, dump: dump),
    );
    final scheduler = LocalJobScheduler(
      driverRegistry: SimulatorDriverRegistry({driver.id: driver}),
      config: RegressionConfig(
        projectFilePath: '/fake/simcrux.yaml',
        schemaVersion: '1',
        suites: const [],
        simulatorBinaries: const {},
      ),
      runRoot: runRoot.path,
    );
    final events = await scheduler
        .submit(
          RegressionRequest(
            runId: 'r1',
            tests: [
              TestSpec(
                id: 'cocotb/uart',
                name: 'uart',
                suiteName: 'cocotb',
                simulatorId: 'cocotb',
                top: 'uart',
                waveform: WaveformPolicy(capture: capture),
                timeout: const Duration(seconds: 30),
              ),
            ],
          ),
        )
        .toList();
    return events.whereType<TestFinished>().single.result;
  }

  test('capture: always keeps the dump in sim_build and the logs', () async {
    final result = await run(
      capture: WaveformCapturePolicy.always,
      dump: 'sim_build/uart.fst',
    );
    expect(result.status, TestStatus.pass);
    expect(result.waveformPath, isNotNull);
    expect(p.basename(result.waveformPath!), 'uart.fst');
    expect(File(result.waveformPath!).existsSync(), isTrue);
    expect(result.stdoutPath, isNotNull);
    expect(File(result.stdoutPath!).existsSync(), isTrue);
    expect(result.stderrPath, isNotNull);
    expect(File(result.stderrPath!).existsSync(), isTrue);
  });

  test('a dump at the top of the work folder is found too', () async {
    final result = await run(
      capture: WaveformCapturePolicy.always,
      dump: 'dump.vcd',
    );
    expect(p.basename(result.waveformPath!), 'dump.vcd');
    expect(File(result.waveformPath!).existsSync(), isTrue);
  });

  test('capture: never names no dump, even when one was written', () async {
    final result = await run(
      capture: WaveformCapturePolicy.never,
      dump: 'sim_build/uart.fst',
    );
    expect(result.waveformPath, isNull);
  });

  test('no dump written names none rather than a guess', () async {
    final result = await run(capture: WaveformCapturePolicy.always);
    expect(result.status, TestStatus.pass);
    expect(result.waveformPath, isNull);
  });

  group('locateCocotbWaveform', () {
    test('a staged source with a dump extension is not taken', () {
      final wd = Directory(p.join(runRoot.path, 'wd'))..createSync();
      File(p.join(wd.path, 'golden.vcd')).writeAsStringSync('x');
      expect(
        locateCocotbWaveform(
          workingDirectory: wd.path,
          policy: WaveformCapturePolicy.always,
          startedAt: DateTime.now().toUtc().subtract(const Duration(hours: 1)),
          stagedSources: const {'golden.vcd'},
        ),
        isNull,
      );
    });

    test('a dump older than the run is not taken', () {
      final wd = Directory(p.join(runRoot.path, 'wd'))..createSync();
      File(p.join(wd.path, 'old.fst'))
        ..writeAsStringSync('x')
        ..setLastModifiedSync(DateTime.now().subtract(const Duration(days: 1)));
      expect(
        locateCocotbWaveform(
          workingDirectory: wd.path,
          policy: WaveformCapturePolicy.always,
          startedAt: DateTime.now().toUtc(),
        ),
        isNull,
      );
    });
  });
}
