// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/core/app_info/build_info.dart';
import 'package:simcrux/core/cli/ci_retention.dart';
import 'package:simcrux/core/cli/simcrux_cli.dart';
import 'package:simcrux/headless/sim_commands.dart';

import '../../headless/support/spec_scheduler.dart';

/// A binary that embeds [SimcruxCli] under another name (the Pro binary) names
/// itself on every stderr prefix and usage line, and open core's default is
/// unchanged.
void main() {
  late List<String> out;
  late List<String> err;

  setUp(() {
    out = <String>[];
    err = <String>[];
  });

  Future<int> run(SimcruxCli cli, List<String> args) =>
      cli.run(args, stdoutSink: out.add, stderrSink: err.add);

  test('a diagnostic of results is prefixed with the binary name', () async {
    final code = await run(SimcruxCli(binaryName: 'other-bin'), <String>[
      'results',
      '/nonexistent/run/results.ndjson',
      '--json',
    ]);
    expect(code, isNot(0));
    expect(err, isNotEmpty);
    expect(err.any((l) => l.startsWith('other-bin results:')), isTrue);
    expect(err.any((l) => l.startsWith('simcrux')), isFalse);
  });

  test('the default binary name is simcrux', () async {
    await run(SimcruxCli(), <String>[
      'results',
      '/nonexistent/run/results.ndjson',
      '--json',
    ]);
    expect(err.any((l) => l.startsWith('simcrux results: error: ')), isTrue);
  });

  test('the nothing-to-do error and its usage name the binary', () async {
    final code = await run(SimcruxCli(binaryName: 'other-bin'), <String>[]);
    expect(code, 2);
    expect(err.first, startsWith('other-bin: nothing to do headless'));
    expect(err, contains(startsWith('Usage: other-bin <command>')));
    expect(err.join('\n'), isNot(contains('simcrux <command>')));
    expect(err.join('\n'), isNot(contains('simcrux --ci')));
  });

  test('--help and --version name the binary', () async {
    expect(
      await run(SimcruxCli(binaryName: 'other-bin'), <String>['--help']),
      0,
    );
    expect(out.join('\n'), contains('Usage: other-bin <command>'));
    out.clear();
    expect(
      await run(SimcruxCli(binaryName: 'other-bin'), <String>['--version']),
      0,
    );
    expect(out, <String>['other-bin ${SimCruxBuildInfo.productVersion}']);
  });

  test('a command --help names the binary on its usage line', () async {
    final cli = SimcruxCli(binaryName: 'other-bin');
    expect(await run(cli, <String>['results', '--help']), 0);
    expect(out.join('\n'), contains('Usage: other-bin results '));
    expect(out.join('\n'), isNot(contains('Usage: simcrux ')));
  });

  test('the mcp usage errors name the binary', () async {
    final code = await run(SimcruxCli(binaryName: 'other-bin'), <String>[
      'mcp',
      'stray',
    ]);
    expect(code, isNot(0));
    expect(err.first, startsWith('other-bin mcp: '));
    out.clear();
    await run(SimcruxCli(binaryName: 'other-bin'), <String>['mcp', '--help']);
    expect(out.join('\n'), contains('Usage: other-bin mcp '));
  });

  test('a rejected argument names the binary', () async {
    final code = await run(SimcruxCli(binaryName: 'other-bin'), <String>[
      '--ci',
      'p.yaml',
      '--bogus',
    ]);
    expect(code, 2);
    expect(err.single, startsWith('other-bin: '));
    expect(err.single, isNot(startsWith('simcrux:')));
  });

  test('retention notices carry the binary name', () {
    final lines = <String>[];
    final policy = ciDumpRetentionPolicy(
      keepFailures: 1,
      log: lines.add,
      binaryName: 'other-bin',
    );
    policy.onPruned!(<String>['/tmp/a', '/tmp/b']);
    expect(lines, isNotEmpty);
    expect(lines.where((l) => l.startsWith('other-bin: ')), isNotEmpty);
    expect(lines.where((l) => l.startsWith('simcrux')), isEmpty);
  });

  test('a run writes no simcrux-prefixed line under another name', () async {
    final tmp = Directory.systemTemp.createTempSync('simcrux_bin_name_');
    addTearDown(() => tmp.deleteSync(recursive: true));
    final root = p.join(tmp.path, 'root');
    File(p.join(root, 'rtl', 'alu.v'))
      ..createSync(recursive: true)
      ..writeAsStringSync('module alu; endmodule\n');
    final config = File(p.join(root, 'simcrux.yaml'))
      ..writeAsStringSync(
        "version: '1'\n"
        'defaults:\n  simulator: scripted\n  pass_fail:\n    type: exit_code\n'
        'suites:\n  smoke:\n    sources:\n      - rtl/alu.v\n'
        '    tests:\n      - name: a_fail\n        top: alu\n',
      );
    final cli = SimcruxCli(
      binaryName: 'other-bin',
      runSchedulerFactory: (_) => SpecScheduler(root: root),
      runRoot: p.join(tmp.path, 'scratch'),
      mcpTelemetry: () => null,
    );
    final exec = await cli.executeRun(
      SimRunRequest(configPath: config.path),
      log: err.add,
    );
    expect(exec, isNotNull);
    expect(
      err.any((l) => l.startsWith('other-bin: 1 tests')),
      isTrue,
      reason: err.join('\n'),
    );
    expect(err.where((l) => l.startsWith('simcrux')), isEmpty);
  });
}
