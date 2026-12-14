// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Where `run` keeps a run's work folders, waveforms and logs. Over MCP (a
// call always carries the server's root) they go to the project's own
// `.simcrux/scratch`, which ignores itself, so a waveform the run reports
// is inside the root and a server held to the same root can open it. A run
// without a root keeps SimCrux's own scratch, and a project's prune never
// reaches another project's folder.
//
// The run is a real scheduler over a scripted cocotb `make`; the expected
// paths are the project layout written here, not read from the code.

@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:crux_mcp/crux_mcp.dart' hide HeadlessTelemetry;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/core/cli/simcrux_cli.dart';
import 'package:simcrux/headless/sim_commands.dart';
import 'package:simcrux/services/job_scheduler/dump_retention.dart';
import 'package:simcrux/services/scratch/simcrux_scratch.dart';

import 'support/scripted_cocotb.dart';

void main() {
  late String tmp;
  late String root;

  SimcruxCli cli() => SimcruxCli(
    driverRegistry: scriptedCocotbRegistry(),
    mcpTelemetry: () => null,
  );

  Future<Map<String, Object?>> call(Map<String, Object?> arguments) async {
    final line = await cli()
        .server(root: root, log: (_) {})
        .handleLine(
          jsonEncode(<String, Object?>{
            'jsonrpc': '2.0',
            'id': 1,
            'method': 'tools/call',
            'params': <String, Object?>{'name': 'run', 'arguments': arguments},
          }),
        );
    final result =
        (jsonDecode(line!) as Map<String, Object?>)['result']!
            as Map<String, Object?>;
    return jsonDecode(
          ((result['content']! as List<Object?>).single!
                  as Map<String, Object?>)['text']!
              as String,
        )
        as Map<String, Object?>;
  }

  List<Map<String, Object?>> rows(Map<String, Object?> doc) =>
      ((doc['body']! as Map<String, Object?>)['tests']! as List<Object?>)
          .cast<Map<String, Object?>>();

  String runIdOf(Map<String, Object?> doc) =>
      ((doc['body']! as Map<String, Object?>)['run']!
              as Map<String, Object?>)['id']!
          as String;

  void write(String path, String text) => File(path)
    ..createSync(recursive: true)
    ..writeAsStringSync(text);

  setUp(() {
    tmp = Directory.systemTemp
        .createTempSync('simcrux_project_scratch_')
        .resolveSymbolicLinksSync();
    root = p.join(tmp, 'root');
  });

  tearDown(() {
    if (Directory(tmp).existsSync()) Directory(tmp).deleteSync(recursive: true);
  });

  test('over MCP the waveform and logs are in the project, which the '
      'scratch folder ignores, and the root confines them', () async {
    writeScriptedCocotbProject(root);
    write(p.join(root, '.gitignore'), 'build/\n');
    write(p.join(root, '.simcrux', 'regression-baseline.json'), '{}\n');

    final doc = await call(<String, Object?>{'config': 'simcrux.yaml'});

    expect(doc['outcome'], 'completed', reason: jsonEncode(doc));
    final row = rows(doc).single;
    expect(row['status'], 'pass');
    final runs = p.join(root, '.simcrux', 'scratch', 'runs', runIdOf(doc));
    for (final key in <String>['waveform_path', 'stdout_path', 'stderr_path']) {
      final path = row[key]! as String;
      expect(p.isWithin(runs, path), isTrue, reason: '$key $path');
      expect(File(path).existsSync(), isTrue, reason: '$key $path');
      // What a server held to the same root (WaveCrux's) checks.
      expect(Confinement(root).confine(path), isA<ConfinedPath>());
    }
    expect(p.basename(row['waveform_path']! as String), 'cnt.fst');
    // The folder ignores itself; the project's own files are untouched.
    expect(
      File(
        p.join(root, '.simcrux', 'scratch', '.gitignore'),
      ).readAsStringSync(),
      '*\n',
    );
    expect(File(p.join(root, '.gitignore')).readAsStringSync(), 'build/\n');
    expect(File(p.join(root, '.simcrux', '.gitignore')).existsSync(), isFalse);
    expect(
      File(
        p.join(root, '.simcrux', 'regression-baseline.json'),
      ).readAsStringSync(),
      '{}\n',
    );
    // And nothing of the run went to SimCrux's own scratch.
    expect(
      Directory(
        p.join(SimcruxScratch.jobs(), 'runs', runIdOf(doc)),
      ).existsSync(),
      isFalse,
    );
  });

  test('a project in a folder of the root keeps its scratch beside its '
      'simcrux.yaml', () async {
    writeScriptedCocotbProject(p.join(root, 'sim'));
    final doc = await call(<String, Object?>{'config': 'sim/simcrux.yaml'});
    final wave = rows(doc).single['waveform_path']! as String;
    expect(
      p.isWithin(p.join(root, 'sim', '.simcrux', 'scratch'), wave),
      isTrue,
    );
    expect(Directory(p.join(root, '.simcrux')).existsSync(), isFalse);
  });

  test('without a root a run keeps SimCrux scratch and writes nothing into '
      'the project', () async {
    final config = writeScriptedCocotbProject(root);
    expect(cli().workRootFor(SimRunRequest(configPath: config)), isNull);

    final out = <String>[];
    final code = await cli().run(
      <String>['run', config, '--json'],
      stdoutSink: out.add,
      stderrSink: (_) {},
    );
    final doc = jsonDecode(out.join('\n')) as Map<String, Object?>;
    final runDir = p.join(SimcruxScratch.jobs(), 'runs', runIdOf(doc));
    addTearDown(() {
      if (Directory(runDir).existsSync()) {
        Directory(runDir).deleteSync(recursive: true);
      }
    });
    expect(code, 0);
    final wave = rows(doc).single['waveform_path']! as String;
    expect(p.isWithin(runDir, wave), isTrue, reason: wave);
    expect(Directory(p.join(root, '.simcrux')).existsSync(), isFalse);
  });

  test("a project's prune never reaches another project's folder", () async {
    final a = writeScriptedCocotbProject(
      p.join(root, 'a'),
      tests: const <String>['bad'],
    );
    final b = writeScriptedCocotbProject(
      p.join(root, 'b'),
      tests: const <String>['bad'],
    );
    final old = DateTime.utc(2026, 2, 2);
    // A failure folder of an earlier run of a, then 50 of b: one more
    // failure of b goes past the 50 kept, so b's run must prune. a's folder
    // is the oldest of all and even names b as its project; b's prune still
    // never sees it, because it is not in b's scratch.
    String plant(String config, String runId, Duration age) {
      final runDir = p.join(
        p.dirname(config),
        '.simcrux',
        'scratch',
        'runs',
        runId,
      );
      final log = File(p.join(runDir, 'c_bad', 'stdout.log'))
        ..createSync(recursive: true)
        ..writeAsStringSync('FAIL\n')
        ..setLastModifiedSync(old.add(age));
      markRunProject(Directory(runDir), projectKeyFor(b));
      return log.parent.path;
    }

    final aFolder = plant(a, 'a-old', Duration.zero);
    final bOldest = plant(b, 'b-old-00', const Duration(hours: 1));
    for (var i = 1; i < 50; i++) {
      plant(b, 'b-old-${'$i'.padLeft(2, '0')}', Duration(hours: 1 + i));
    }

    final doc = await call(<String, Object?>{'config': 'b/simcrux.yaml'});

    expect(rows(doc).single['status'], 'fail');
    expect(Directory(bOldest).existsSync(), isFalse, reason: 'b pruned');
    expect(Directory(aFolder).existsSync(), isTrue);
  });

  test('a scratch folder that is a symbolic link is refused, and nothing is '
      'written through it', () async {
    writeScriptedCocotbProject(root);
    final elsewhere = Directory(p.join(tmp, 'elsewhere'))..createSync();
    Directory(p.join(root, '.simcrux')).createSync();
    Link(p.join(root, '.simcrux', 'scratch')).createSync(elsewhere.path);

    final doc = await call(<String, Object?>{'config': 'simcrux.yaml'});

    expect(doc['outcome'], 'engine_error');
    expect(jsonEncode(doc), contains('symbolic link'));
    expect(elsewhere.listSync(), isEmpty);
  }, testOn: '!windows');
}
