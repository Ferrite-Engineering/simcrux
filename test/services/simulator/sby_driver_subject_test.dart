// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/interfaces/job_scheduler.dart';
import 'package:simcrux/domain/models/formal_config.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/domain/models/regression_request.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/simulator/sby_driver.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

// simcrux#105: a failure message names its subject by the job's mode, never
// "the proof" for a bounded check. With a task it names the task; without
// one it names the mode and the file's name (never its path).
//
// Mutation record (rule 8, a verdict to its wording): mapping `bmc` to
// 'the proof' in SbyJob.subjectFor fails 'bmc: the bounded check, not the
// proof' and 'a bmc failure or inconclusive result never says "proof"'.

class _FakeProcess implements TestProcess {
  _FakeProcess(this.stdoutLines, this.exit);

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

void main() {
  late Directory root;
  late Directory workDir;
  late String sbyFile;

  setUp(() {
    root = Directory.systemTemp.createTempSync('simcrux_sby_subject_');
    workDir = Directory(p.join(root.path, 'work'))..createSync();
    final project = Directory(p.join(root.path, 'project'))..createSync();
    sbyFile = p.join(project.path, 'x.sby');
  });
  tearDown(() => root.deleteSync(recursive: true));

  void writeSby(String mode, {bool tasks = false}) {
    File(sbyFile).writeAsStringSync(
      '${tasks ? '[tasks]\nt1\n\n' : ''}[options]\nmode $mode\ndepth 12\n\n'
      '[engines]\nsmtbmc\n\n[script]\nread -formal x.sv\nprep -top x\n\n'
      '[files]\nx.sv\n',
    );
  }

  Future<TestResult> run(
    List<String> log, {
    String? task,
    int exit = 2,
  }) async {
    final scheduler = LocalJobScheduler(
      driverRegistry: SimulatorDriverRegistry({
        SbyDriver.kId: SbyDriver(
          launcher:
              (
                executable,
                args, {
                environment,
                workingDirectory,
              }) async => _FakeProcess(log, exit),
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
            tests: [
              TestSpec(
                id: 'formal/t',
                name: 't',
                suiteName: 'formal',
                simulatorId: SbyDriver.kId,
                top: 't',
                formal: FormalConfig(sbyFile: sbyFile, task: task),
              ),
            ],
          ),
        )
        .toList();
    return events.whereType<TestFinished>().single.result;
  }

  const job = 'SBY 1:00:00 [/w/x]';
  List<String> fail() => [
    '$job engine_0: ##   0:00:00  Checking assertions in step 4..',
    '$job DONE (FAIL, rc=2)',
  ];

  group('no formal.task: the mode and the file name the subject', () {
    test('bmc: the bounded check, not the proof', () async {
      writeSby('bmc');
      final result = await run(fail());
      expect(
        result.failureMessage,
        'property violated at step 4: SymbiYosys found a counterexample '
        'for the bounded check in `x.sby`',
      );
    });

    test('prove: the proof in the file', () async {
      writeSby('prove');
      final result = await run(fail());
      expect(
        result.failureMessage,
        'property violated: SymbiYosys found a counterexample '
        'for the proof in `x.sby`',
      );
    });

    test('cover: the cover check in the file', () async {
      writeSby('cover');
      final result = await run(fail());
      expect(result.failureMessage, contains('of the cover check in `x.sby`'));
    });

    test('an unknown mode: the check in the file', () async {
      writeSby('live');
      final result = await run(fail());
      expect(result.failureMessage, endsWith('for the check in `x.sby`'));
    });

    test('never a path', () async {
      writeSby('bmc');
      final result = await run(fail());
      expect(result.failureMessage, isNot(contains(root.path)));
    });

    test('a bmc failure or inconclusive result never says "proof"', () async {
      writeSby('bmc');
      for (final log in <List<String>>[
        fail(),
        ['$job DONE (UNKNOWN, rc=4)'],
        ['$job DONE (TIMEOUT, rc=8)'],
        ['$job DONE (ERROR, rc=16)'],
        <String>[],
      ]) {
        final result = await run(log);
        expect(result.failureMessage, isNotNull);
        expect(
          result.failureMessage!.toLowerCase(),
          isNot(contains('proof')),
          reason: log.join('\n'),
        );
        expect(result.failureMessage, isNot(contains('—')));
      }
    });
  });

  group('with formal.task: the task names the subject, any mode', () {
    test('a bmc task', () async {
      writeSby('bmc', tasks: true);
      final result = await run(fail(), task: 't1');
      expect(
        result.failureMessage,
        'property violated at step 4: SymbiYosys found a counterexample '
        'for task `t1`',
      );
    });

    test('a prove task', () async {
      writeSby('prove', tasks: true);
      final result = await run(fail(), task: 't1');
      expect(result.failureMessage, endsWith('for task `t1`'));
    });
  });
}
