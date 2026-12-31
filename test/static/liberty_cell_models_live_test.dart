// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Live: the models generated from the hand-written fixture library
// (test/fixtures/liberty_models/cells.lib) simulated under the real Icarus
// against every truth table and sequence of the fixture's README.md, with and
// without the power define (test/fixtures/liberty_models/tb_cells.v holds the
// hand-derived expectations).
//
// Gated on the toolchain: OSS_CAD_SUITE (a directory holding bin/).
// FLOW_LIVE_REQUIRED=1 turns a missing tool into a failure. Tagged
// `oss-cad-live`, which the CI Test job excludes and flow-live.yml runs.

@Tags(['oss-cad-live'])
@Timeout(Duration(minutes: 20))
library;

import 'dart:io';

import 'package:crux_liberty/crux_liberty.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/services/flow/gate_level/liberty_cell_models.dart';

const String _dir = 'test/fixtures/liberty_models';

bool get _required => Platform.environment['FLOW_LIVE_REQUIRED'] == '1';

String? get _bin {
  final suite = Platform.environment['OSS_CAD_SUITE'];
  if (suite == null || suite.isEmpty) return null;
  return p.join(suite, 'bin');
}

String? _blocker() {
  final bin = _bin;
  if (bin == null) return 'OSS_CAD_SUITE is unset';
  for (final tool in const ['iverilog', 'vvp']) {
    if (!File(p.join(bin, tool)).existsSync()) return '$tool missing in $bin';
  }
  return null;
}

void main() {
  final blocker = _blocker();
  if (blocker != null && _required) {
    test('the live toolchain is installed', () => fail(blocker));
  }

  group('generated fixture models under Icarus', () {
    late Directory tmp;
    late String models;

    setUpAll(() {
      tmp = Directory.systemTemp.createTempSync('liberty_models_live_');
      models = p.join(tmp.path, 'cells_models.v');
      File(models).writeAsStringSync(
        LibertyCellModels.generate(
          LibertyParser.parseFile('$_dir/cells.lib'),
        ).text,
      );
    });
    tearDownAll(() => tmp.deleteSync(recursive: true));

    Future<String> simulate({required bool power}) async {
      final vvp = p.join(tmp.path, power ? 'power.vvp' : 'plain.vvp');
      final compile = await Process.run(p.join(_bin!, 'iverilog'), <String>[
        '-g2012',
        '-s',
        'tb',
        if (power) '-DUSE_POWER_PINS',
        '-o',
        vvp,
        models,
        p.absolute('$_dir/tb_cells.v'),
      ]);
      expect(
        compile.exitCode,
        0,
        reason: '${compile.stdout}\n${compile.stderr}',
      );
      final run = await Process.run(p.join(_bin!, 'vvp'), <String>['-n', vvp]);
      return '${run.stdout}${run.stderr}';
    }

    test('every README value, without the power define', () async {
      final out = await simulate(power: false);
      expect(out, contains('PASS'), reason: out);
      expect(out, isNot(contains('FAIL')), reason: out);
    });

    test('every README value, with the power define and the supply '
        'tied', () async {
      final out = await simulate(power: true);
      expect(out, contains('PASS'), reason: out);
      expect(out, isNot(contains('FAIL')), reason: out);
    });
  }, skip: blocker);

  // The PDK-model oracle of the design's acceptance rule, per cell, on the
  // three measured libraries: every generated module against the PDK's own
  // model (-DFUNCTIONAL) under Icarus, outputs required equal (x and z
  // included) after every input change: every input combination first for a
  // combinational cell of up to ten inputs, then a fixed pseudo-random walk
  // of single-input changes (clocks, data, scan, enables, clear and preset
  // alike, so each is asserted and released alone and in both orders against
  // the others). And the coverage rule: no cell of these libraries is
  // unmodellable.
  for (final lib in _libraries) {
    final found = lib.find();
    group('${lib.name}: generated models against the PDK models', () {
      late Directory tmp;
      late LibertyCellModelSet set;
      late LibertyLibrary library;

      setUpAll(() {
        tmp = Directory.systemTemp.createTempSync('liberty_oracle_');
        library = LibertyParser.parseFile(found!.liberty);
        set = LibertyCellModels.generate(library);
      });
      tearDownAll(() => tmp.deleteSync(recursive: true));

      test('coverage: every cell is modelled', () {
        expect(set.unmodelled.map((u) => u.label), isEmpty);
        expect(set.modelled.toSet(), <String>{
          for (final c in library.cells) c.name,
        });
      });

      // The Yosys oracle, for the combinational cells Yosys's read_liberty
      // (no -lib) models: the generated module proved equal to Yosys's by
      // equiv_make, equiv_simple and equiv_status -assert. Sequential cells
      // are decided by the PDK-model oracle below: Yosys proves over its own
      // $dffsr and $dlatch semantics and cannot judge an event-driven model.
      test(
        'every combinational cell proves equal to Yosys read_liberty',
        () async {
          final yosys = p.join(_bin!, 'yosys');
          if (!File(yosys).existsSync()) {
            markTestSkipped('yosys missing in $_bin');
            return;
          }
          final comb = <String>[];
          final modules = StringBuffer();
          final moduleText = RegExp(
            r'^module (\S+) \([\s\S]*?^endmodule\n',
            multiLine: true,
          );
          for (final m in moduleText.allMatches(set.text)) {
            final name = m.group(1)!;
            final text = m.group(0)!;
            final cell = library.cell(name);
            if (cell == null ||
                cell.storage != null ||
                cell.groups.any((g) => g.name == 'statetable') ||
                cell.pins.any((p) => p.threeState != null) ||
                !cell.pins.any(
                  (p) => p.direction == LibertyPinDirection.output,
                )) {
              continue;
            }
            comb.add(name);
            modules.write(
              text.replaceFirst('module $name (', 'module lcm_gen_$name ('),
            );
          }
          final gen = File(p.join(tmp.path, 'comb.v'))
            ..writeAsStringSync(modules.toString());
          final script = StringBuffer()
            ..writeln(
              'read_liberty -ignore_miss_func -ignore_miss_dir '
              '-ignore_miss_data_latch ${found!.liberty}',
            )
            ..writeln('read_verilog ${gen.path}');
          for (final name in comb) {
            script.writeln('equiv_make $name lcm_gen_$name lcm_eq_$name');
          }
          script
            ..writeln('select lcm_eq_*')
            ..writeln('equiv_simple')
            ..writeln('equiv_status -assert');
          final ys = File(p.join(tmp.path, 'oracle.ys'))
            ..writeAsStringSync(script.toString());
          final r = await Process.run(yosys, <String>['-q', '-s', ys.path]);
          expect(comb, isNotEmpty);
          expect(
            r.exitCode,
            0,
            reason: _tail('${r.stdout}\n${r.stderr}'),
          );
        },
      );

      test('every cell agrees with the PDK model after every input '
          'change', () async {
        final renamed = set.text.replaceAllMapped(
          RegExp(r'^module (\S+) \(', multiLine: true),
          (m) => 'module lcm_gen_${m.group(1)} (',
        );
        final gen = File(p.join(tmp.path, 'gen.v'))..writeAsStringSync(renamed);
        final tb = File(p.join(tmp.path, 'tb.v'))
          ..writeAsStringSync(_oracleBench(library));
        final vvp = p.join(tmp.path, 'oracle.vvp');
        final compile = await Process.run(p.join(_bin!, 'iverilog'), <String>[
          '-g2012',
          '-s',
          'tb',
          '-DFUNCTIONAL',
          '-DUNIT_DELAY=#1',
          '-o',
          vvp,
          ...found!.models,
          gen.path,
          tb.path,
        ]);
        expect(
          compile.exitCode,
          0,
          reason: _head('${compile.stdout}\n${compile.stderr}'),
        );
        final run = await Process.run(p.join(_bin!, 'vvp'), <String>[
          '-n',
          vvp,
        ]);
        final out = '${run.stdout}';
        final diffs = out.split('\n').where((l) => l.startsWith('DIFF'));
        expect(diffs.take(40).toList(), isEmpty);
        expect(out, contains('ORACLE DONE'));
      });
    }, skip: blocker ?? (found == null ? 'no ${lib.name} PDK found' : null));
  }
}

/// The last 4000 characters of [text].
String _tail(String text) =>
    text.length > 4000 ? text.substring(text.length - 4000) : text;

/// The first 4000 characters of [text].
String _head(String text) =>
    text.length > 4000 ? text.substring(0, 4000) : text;

/// One library the oracle runs on: its Liberty and the PDK's own models,
/// found under ciel's layout in PDK_ROOT or ~/.ciel.
final class _OracleLibrary {
  const _OracleLibrary(
    this.name,
    this.family,
    this.variant,
    this.lib,
    this.models,
  );
  final String name;
  final String family;
  final String variant;
  final String lib;
  final List<String> models;

  ({String liberty, List<String> models})? find() {
    final home = Platform.environment['HOME'] ?? '';
    for (final base in <String>[
      ?Platform.environment['PDK_ROOT'],
      p.join(home, '.ciel'),
    ]) {
      final versions = Directory(p.join(base, 'ciel', family, 'versions'));
      if (!versions.existsSync()) continue;
      for (final v in versions.listSync().whereType<Directory>()) {
        final root = p.join(v.path, variant, 'libs.ref', name);
        final liberty = p.join(root, 'lib', lib);
        final files = <String>[
          for (final m in models) p.join(root, 'verilog', m),
        ];
        if (File(liberty).existsSync() &&
            files.every((f) => File(f).existsSync())) {
          return (liberty: liberty, models: files);
        }
      }
    }
    return null;
  }
}

const List<_OracleLibrary> _libraries = <_OracleLibrary>[
  _OracleLibrary(
    'sky130_fd_sc_hd',
    'sky130',
    'sky130A',
    'sky130_fd_sc_hd__tt_025C_1v80.lib',
    <String>['primitives.v', 'sky130_fd_sc_hd.v'],
  ),
  _OracleLibrary(
    'gf180mcu_fd_sc_mcu7t5v0',
    'gf180mcu',
    'gf180mcuD',
    'gf180mcu_fd_sc_mcu7t5v0__tt_025C_5v00.lib',
    <String>['gf180mcu_fd_sc_mcu7t5v0.v', 'primitives.v'],
  ),
  _OracleLibrary(
    'sg13g2_stdcell',
    'ihp-sg13g2',
    'ihp-sg13g2',
    'sg13g2_stdcell_typ_1p20V_25C.lib',
    <String>['sg13g2_stdcell.v'],
  ),
];

/// A testbench instantiating, per cell of [library] with an output, the
/// generated module (`lcm_gen_<cell>`) and the PDK model side by side on
/// the same inputs, and printing `DIFF <cell> <step> <generated> <pdk>`
/// whenever their outputs differ ten time units after an input change.
String _oracleBench(LibertyLibrary library) {
  final b = StringBuffer()
    ..writeln('`timescale 1ns / 1ps')
    ..writeln('module tb;')
    ..writeln('  integer step;')
    ..writeln('  integer seed;');
  final cells =
      <({String name, List<String> ins, List<String> outs, bool comb})>[];
  final seen = <String>{};
  for (final cell in library.cells) {
    if (!seen.add(cell.name)) continue;
    final ins = <String>[];
    final outs = <String>[];
    var inout = false;
    for (final pin in cell.pins) {
      switch (pin.direction) {
        case LibertyPinDirection.input:
          ins.add(pin.name);
        case LibertyPinDirection.output:
          outs.add(pin.name);
        case LibertyPinDirection.inout:
          inout = true;
        case LibertyPinDirection.internal || null:
          break;
      }
    }
    if (outs.isEmpty || inout) continue;
    final comb =
        cell.storage == null && !cell.groups.any((g) => g.name == 'statetable');
    cells.add((name: cell.name, ins: ins, outs: outs, comb: comb));
  }
  for (var k = 0; k < cells.length; k++) {
    final c = cells[k];
    final n = c.ins.isEmpty ? 1 : c.ins.length;
    b
      ..writeln('  reg [${n - 1}:0] i$k;')
      ..writeln('  wire [${c.outs.length - 1}:0] g$k, p$k;');
    String conns(String bus) => <String>[
      for (var j = 0; j < c.ins.length; j++) '.${c.ins[j]}(i$k[$j])',
      for (var j = 0; j < c.outs.length; j++) '.${c.outs[j]}($bus$k[$j])',
    ].join(', ');
    b
      ..writeln('  lcm_gen_${c.name} ug$k (${conns('g')});')
      ..writeln('  ${c.name} up$k (${conns('p')});');
  }
  b
    ..writeln('  initial begin')
    ..writeln('    seed = 1;');
  for (var k = 0; k < cells.length; k++) {
    b.writeln('    i$k = 0;');
  }
  b
    ..writeln('    #10;')
    ..writeln('    for (step = 0; step < 1200; step = step + 1) begin');
  for (var k = 0; k < cells.length; k++) {
    final c = cells[k];
    final n = c.ins.isEmpty ? 1 : c.ins.length;
    if (c.comb && n <= 10) {
      b.writeln(
        '      if (step < ${1 << n}) i$k = step; '
        'else i$k = i$k ^ (1 << (\$unsigned(\$random(seed)) % $n));',
      );
    } else {
      b.writeln('      i$k = i$k ^ (1 << (\$unsigned(\$random(seed)) % $n));');
    }
  }
  b.writeln('      #10;');
  for (var k = 0; k < cells.length; k++) {
    b.writeln(
      '      if (g$k !== p$k) \$display("DIFF ${cells[k].name} %0d %b %b", '
      'step, g$k, p$k);',
    );
  }
  b
    ..writeln('    end')
    ..writeln(r'    $display("ORACLE DONE");')
    ..writeln(r'    $finish;')
    ..writeln('  end')
    ..writeln('endmodule');
  return b.toString();
}
