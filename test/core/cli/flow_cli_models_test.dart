// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// `simcrux flow models`: the cell-model generator on its own, for any library
// and any simulator. The unmodellable list is the fixture README's
// (test/fixtures/liberty_models/README.md), derived by hand.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/core/cli/flow_cli.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

const String _fixture = 'test/fixtures/liberty_models/cells.lib';

void main() {
  late Directory tmp;

  setUp(() => tmp = Directory.systemTemp.createTempSync('flow_models_'));
  tearDown(() => tmp.deleteSync(recursive: true));

  Future<({int code, List<String> out, List<String> err})> models(
    List<String> args,
  ) async {
    final out = <String>[];
    final err = <String>[];
    final code = await FlowCli(
      stdoutSink: out.add,
      stderrSink: err.add,
      driverRegistry: SimulatorDriverRegistry(const {}),
    ).run(<String>['models', ...args]);
    return (code: code, out: out, err: err);
  }

  test('writes the models, lists the cells it could not model and exits 1 '
      'when there are some', () async {
    final file = p.join(tmp.path, 'models.v');
    final r = await models(<String>[_fixture, '--out', file, '--json']);
    expect(r.code, 1);
    final json = jsonDecode(r.out.join('\n')) as Map<String, dynamic>;
    expect(json['schema'], 'simcrux-flow-models/1');
    expect(json['liberty'], 'cells.lib');
    expect(json['modelled'], 12);
    expect(
      <String, String>{
        for (final u
            in (json['unmodelled'] as List).cast<Map<String, dynamic>>())
          u['cell'] as String: u['reason'] as String,
      },
      <String, String>{
        'ICG_BAD': 'statetable_disagrees',
        'EDGE_ST': 'statetable_edge',
        'NOFUNC': 'no_function',
        'BANK': 'bank',
        'DFF_MS': 'master_slave',
        'DFF2': 'bank',
      },
    );
    expect(File(file).readAsStringSync(), contains('module NAND2 ('));
  });

  test('--physical names stubs and --power-define the supply switch', () async {
    final file = p.join(tmp.path, 'models.v');
    final r = await models(<String>[
      _fixture,
      '--out',
      file,
      '--physical',
      'FILL1',
      '--power-define',
      'PWR',
    ]);
    expect(r.code, 1);
    final text = File(file).readAsStringSync();
    expect(text, contains('module FILL1 (\n`ifdef PWR\n  VPWR, VGND\n'));
    expect(r.out.last, contains('12 cells, 6 not modeled'));
  });

  test('a library whose every cell is modelled exits 0', () async {
    final lib = File(p.join(tmp.path, 'and.lib'))
      ..writeAsStringSync('''
library (one) {
  cell (AND2) {
    pin (A) { direction : input ; }
    pin (B) { direction : input ; }
    pin (X) { direction : output ; function : "A&B" ; }
  }
}
''');
    final r = await models(<String>[
      lib.path,
      '--out',
      p.join(tmp.path, 'm.v'),
    ]);
    expect(r.code, 0);
  });

  // Exit codes are FlowExitCode's family contract (the flow usage block):
  // 64 usage, 65 an input that exists but cannot be converted, 2 could not
  // evaluate (here: the output could not be written).
  test('a Liberty that does not parse exits 65; a missing --out is a usage '
      'error', () async {
    final bad = File(p.join(tmp.path, 'bad.lib'))
      ..writeAsStringSync('library (x) { cell (');
    final r = await models(<String>[
      bad.path,
      '--out',
      p.join(tmp.path, 'm.v'),
    ]);
    expect(r.code, 65);
    expect(r.err.single, startsWith('simcrux flow models: '));
    final missing = await models(<String>[_fixture]);
    expect(missing.code, 64);
  });

  test('a Liberty path where nothing exists is a usage error (64)', () async {
    final r = await models(<String>[
      p.join(tmp.path, 'absent.lib'),
      '--out',
      p.join(tmp.path, 'm.v'),
    ]);
    expect(r.code, 64);
    expect(r.err.join('\n'), contains('no Liberty file at'));
  });

  test('an --out that cannot be written exits 2 with a message, not an '
      'uncaught exception', () async {
    final out = p.join(tmp.path, 'no', 'such', 'm.v');
    final r = await models(<String>[_fixture, '--out', out]);
    expect(r.code, 2);
    expect(r.err.single, startsWith('simcrux flow models: cannot write $out'));
    expect(r.out, isEmpty);
  });
}
