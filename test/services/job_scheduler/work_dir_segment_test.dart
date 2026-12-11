// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:crux_io/crux_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/interfaces/job_scheduler.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/domain/models/regression_request.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/job_scheduler/work_dir_segment.dart';
import 'package:simcrux/services/simulator/cocotb_driver.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

// A test id carries its parameter values, and the work folder is named after
// the id. A long value (an absolute RTL path) made a name over the 255-byte
// file-name limit, the folder could not be created, and every test of the
// run came back unknown.

/// A long absolute path, as a project passes its RTL directory.
final String _longPath =
    '/Users/someone/projects/${List.filled(12, 'a_rather_long_folder').join('/')}/rtl';

class _PassingMake implements TestProcess {
  @override
  Stream<String> get stdout =>
      Stream<String>.fromIterable(const ['** TESTS=1 PASS=1 FAIL=0 SKIP=0 **']);

  @override
  Stream<String> get stderr => const Stream<String>.empty();

  @override
  Future<int> get exitCode async => 0;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}

void main() {
  group('workDirSegmentFor', () {
    test('a short id is the id with separators replaced, as before', () {
      expect(workDirSegmentFor('cocotb/uart+seed=3'), 'cocotb_uart+seed_3');
      expect(workDirSegmentFor('a b'), 'a_b');
    });

    test('a long id is shortened, ending in the hash of the whole id', () {
      final id = 'cocotb/uart[RTL_DIR=$_longPath]';
      expect(id.length, greaterThan(255));
      final segment = workDirSegmentFor(id);
      expect(segment.length, lessThanOrEqualTo(kMaxWorkDirSegmentLength));
      expect(segment, endsWith('-${CruxSignature.compute([id], '')}'));
      expect(segment, startsWith('cocotb_uart_RTL_DIR__Users_someone'));
    });

    test('two long ids that share a prefix get two names', () {
      final a = workDirSegmentFor('cocotb/uart[RTL_DIR=$_longPath/a]');
      final b = workDirSegmentFor('cocotb/uart[RTL_DIR=$_longPath/b]');
      expect(a, isNot(b));
    });

    test('a name of dots cannot name the run folder or its parent', () {
      expect(workDirSegmentFor('..'), '__');
      expect(workDirSegmentFor('.'), '_');
      expect(workDirSegmentFor(''), '_');
    });
  });

  test('a test with a long parameter value runs', () async {
    final runRoot = Directory.systemTemp.createTempSync('simcrux_long_id_');
    addTearDown(() => runRoot.deleteSync(recursive: true));
    String? workDir;
    final driver = CocotbDriver(
      launcher: (executable, args, {environment, workingDirectory}) async {
        workDir = workingDirectory;
        return _PassingMake();
      },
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
      retainSuccessfulWorkDirs: true,
    );
    final events = await scheduler
        .submit(
          RegressionRequest(
            runId: 'r1',
            tests: [
              TestSpec(
                id: 'cocotb/uart[RTL_DIR=$_longPath]',
                name: 'uart',
                suiteName: 'cocotb',
                simulatorId: 'cocotb',
                top: 'uart',
                parameters: {'RTL_DIR': _longPath},
                timeout: const Duration(seconds: 30),
              ),
            ],
          ),
        )
        .toList();
    final result = events.whereType<TestFinished>().single.result;
    expect(result.failureMessage, isNull);
    expect(result.status, TestStatus.pass);
    expect(workDir, isNotNull);
    expect(Directory(workDir!).existsSync(), isTrue);
    expect(
      p.basename(workDir!).length,
      lessThanOrEqualTo(kMaxWorkDirSegmentLength),
    );
  });
}
