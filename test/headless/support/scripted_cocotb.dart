// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// A cocotb project whose `make` is scripted, for tests of where a real
/// scheduler puts a run's work folders, waveforms and logs.
///
/// The scripted `make` does what cocotb with `WAVES = 1` on Icarus does in
/// the folder it runs in (the test's work folder): it writes `results.xml`
/// and `sim_build/<toplevel>.fst`, and prints cocotb's summary line. A test
/// whose name holds `bad` fails.
library;

import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/simulator/cocotb_driver.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

/// The driver registry of a scripted cocotb.
SimulatorDriverRegistry scriptedCocotbRegistry() {
  final driver = CocotbDriver(
    launcher: (executable, args, {environment, workingDirectory}) async =>
        _Make(workingDirectory!),
  );
  return SimulatorDriverRegistry({driver.id: driver});
}

/// Writes a cocotb project into [dir]: `simcrux.yaml` with one suite `c`
/// holding a test for each of [tests], waveform capture [capture], and the
/// files each test names. Returns the `simcrux.yaml`'s path.
String writeScriptedCocotbProject(
  String dir, {
  List<String> tests = const <String>['counts'],
  String capture = 'always',
}) {
  void write(String name, String text) => File(p.join(dir, name))
    ..createSync(recursive: true)
    ..writeAsStringSync(text);
  write('cnt.v', 'module cnt; endmodule\n');
  write('test_cnt.py', 'import cocotb\n');
  write('Makefile', 'WAVES = 1\n');
  final config = p.join(dir, 'simcrux.yaml');
  write(
    'simcrux.yaml',
    "version: '1'\n"
        'defaults:\n'
        '  simulator: cocotb\n'
        '  pass_fail:\n'
        '    type: exit_code\n'
        '  waveform:\n'
        '    capture: $capture\n'
        'suites:\n'
        '  c:\n'
        '    tests:\n'
        '${tests.map((t) => '      - name: $t\n'
            '        top: cnt\n'
            '        parameters:\n'
            '          TOPLEVEL_LANG: verilog\n'
            '          MODULE: test_cnt\n'
            '        sources:\n'
            '          - cnt.v\n'
            '          - test_cnt.py\n'
            '          - Makefile\n').join()}',
  );
  return config;
}

class _Make implements TestProcess {
  _Make(this.workingDirectory);

  final String workingDirectory;

  bool get _fails => p.basename(workingDirectory).contains('bad');

  @override
  Stream<String> get stdout => Stream<String>.value(
    _fails
        ? '** TESTS=1 PASS=0 FAIL=1 SKIP=0 **'
        : '** TESTS=1 PASS=1 FAIL=0 SKIP=0 **',
  );

  @override
  Stream<String> get stderr => const Stream<String>.empty();

  @override
  Future<int> get exitCode async {
    final failure = _fails ? '<failure message="count is x"/>' : '';
    File(p.join(workingDirectory, 'results.xml')).writeAsStringSync(
      '<testsuites name="results">\n'
      '<testsuite name="all" package="all">\n'
      '<testcase name="t" classname="test_cnt" sim_time_ns="10.0">'
      '$failure</testcase>\n'
      '</testsuite>\n'
      '</testsuites>\n',
    );
    File(p.join(workingDirectory, 'sim_build', 'cnt.fst'))
      ..createSync(recursive: true)
      ..writeAsStringSync('fst');
    return _fails ? 1 : 0;
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}
