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
  // included) after every input change. A cell with storage or a state table
  // first takes the fixed sequences the fixture README writes by pin role
  // (capture and hold for every data value, each asynchronous input alone,
  // both released in each order, a release with the clock active, the clock
  // gates' enable and test pins through every value), then every single-pin
  // flip from every input combination. Then every cell takes a seeded
  // pseudo-random walk of single-input changes, after every input
  // combination for a combinational cell of up to ten inputs. And the
  // coverage rule: no cell of these libraries is unmodellable.
  for (final lib in _libraries) {
    final found = lib.find();
    // The measured status of the generated models rests on these oracles, so
    // where the live tests are required a PDK that is not found fails rather
    // than skips them.
    if (found == null && _required) {
      test(
        'the ${lib.name} PDK is installed',
        () => fail('no ${lib.name} PDK found'),
      );
    }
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

      // The Yosys oracle: every cell Yosys's read_liberty (no -lib) models,
      // which is every cell with an output except the clock gates (their
      // outputs have a state table, not a function), proved equal to the
      // generated module by equiv_make and equiv_status -assert. Three
      // groups: combinational cells by equiv_simple; three-state cells with
      // Yosys's $tribuf mapped to the same multiplexer onto z that the
      // generated assign gives, by equiv_simple -undef, so high impedance
      // must match as well as the driven value; cells with an `ff` or `latch`
      // by clk2fflogic, equiv_simple -seq 2 and equiv_induct, over the
      // generated module with only its storage block rewritten into a form
      // Yosys maps to $dffsr and $dlatch (_yosysStorageForm). The generated
      // event-driven block itself, and the clock gates, are decided by the
      // PDK-model oracle below: Yosys proves over its own $dffsr and $dlatch
      // semantics and cannot see an event-ordering error.
      group('Yosys read_liberty', () {
        final yosys = _bin == null ? '' : p.join(_bin!, 'yosys');

        test('every cell Yosys models falls in a proved group', () {
          final groups = _yosysGroups(library, set.text);
          expect(groups.problems, isEmpty);
          final cells = <String>{
            for (final c in _benchCells(library))
              if (!c.cell.groups.any((g) => g.name == 'statetable')) c.name,
          };
          expect(<String>{
            ...groups.comb.keys,
            ...groups.tri.keys,
            ...groups.seq.keys,
          }, cells);
          expect(groups.comb, isNotEmpty);
          expect(groups.seq, isNotEmpty);
        });

        test('every combinational cell proves equal', () async {
          final groups = _yosysGroups(library, set.text);
          final r = await _yosysProof(
            yosys,
            tmp,
            'comb',
            found!.liberty,
            groups.comb,
            const <String>['equiv_simple'],
          );
          expect(r.exitCode, 0, reason: r.log);
        });

        test('every three-state cell proves equal, high impedance '
            'included', () async {
          final groups = _yosysGroups(library, set.text);
          if (groups.tri.isEmpty) return;
          final map = File(p.join(tmp.path, 'tribuf_map.v'))
            ..writeAsStringSync(_tribufMap);
          final r = await _yosysProof(
            yosys,
            tmp,
            'tri',
            found!.liberty,
            groups.tri,
            const <String>['equiv_simple -undef'],
            beforeMake: <String>['techmap -map ${map.path} t:\$tribuf'],
          );
          expect(r.exitCode, 0, reason: r.log);
        });

        test('every flip-flop and latch cell proves equal by '
            'induction', () async {
          final groups = _yosysGroups(library, set.text);
          final r = await _yosysProof(
            yosys,
            tmp,
            'seq',
            found!.liberty,
            groups.seq,
            const <String>[
              'clk2fflogic',
              'equiv_simple -seq 2',
              'equiv_induct',
            ],
          );
          expect(r.exitCode, 0, reason: r.log);
        });
      }, skip: _yosysMissing());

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
        final lines = out.split('\n');
        final diffs = lines.where((l) => l.startsWith('DIFF'));
        expect(diffs.take(40).toList(), isEmpty);
        expect(lines.where((l) => l.startsWith('NOROLE')).toList(), isEmpty);
        // Every cell with storage or a state table ran its fixed sequence
        // to the end.
        final sequenced = <String>{
          for (final l in lines)
            if (l.startsWith('SEQ ')) l.split(' ')[1],
        };
        expect(sequenced, _sequentialBenchCells(library));
        expect(sequenced, isNotEmpty);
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

/// Why the Yosys oracle cannot run, or null.
String? _yosysMissing() {
  final bin = _bin;
  if (bin == null) return 'OSS_CAD_SUITE is unset';
  if (!File(p.join(bin, 'yosys')).existsSync()) return 'yosys missing in $bin';
  return null;
}

/// Yosys's `$tribuf` as the multiplexer onto z that a generated three-state
/// assign reads as, so both sides of the miter carry high impedance the same
/// way.
const String _tribufMap = r'''
module \$tribuf (A, EN, Y);
  parameter WIDTH = 1;
  input [WIDTH-1:0] A;
  input EN;
  output [WIDTH-1:0] Y;
  assign Y = EN ? A : {WIDTH{1'bz}};
endmodule
''';

/// Runs one Yosys miter: [liberty] read without `-lib`, the generated
/// [modules] (cell name to module text, each renamed `lcm_gen_<cell>`),
/// `proc`, [beforeMake], an `equiv_make` per cell, then [prove] on the
/// `lcm_eq_*` modules and `equiv_status -assert`.
Future<({int exitCode, String log})> _yosysProof(
  String yosys,
  Directory tmp,
  String tag,
  String liberty,
  Map<String, String> modules,
  List<String> prove, {
  List<String> beforeMake = const <String>[],
}) async {
  expect(modules, isNotEmpty);
  final gen = File(p.join(tmp.path, 'yosys_$tag.v'))
    ..writeAsStringSync(modules.values.join());
  final script = StringBuffer()
    ..writeln(
      'read_liberty -ignore_miss_func -ignore_miss_dir '
      '-ignore_miss_data_latch $liberty',
    )
    ..writeln('read_verilog ${gen.path}')
    ..writeln('proc');
  beforeMake.forEach(script.writeln);
  for (final name in modules.keys) {
    script.writeln('equiv_make $name lcm_gen_$name lcm_eq_$name');
  }
  script.writeln('select lcm_eq_*');
  prove.forEach(script.writeln);
  script.writeln('equiv_status -assert');
  final ys = File(p.join(tmp.path, 'yosys_$tag.ys'))
    ..writeAsStringSync(script.toString());
  final r = await Process.run(yosys, <String>['-q', '-s', ys.path]);
  return (exitCode: r.exitCode, log: _tail('${r.stdout}\n${r.stderr}'));
}

/// The generated modules of [text] that the Yosys oracle proves, by group
/// (cell name to module text renamed `lcm_gen_<cell>`), and the cells
/// Yosys models that no group can take, with why. Cells without an output
/// and the clock gates (a state table, which Yosys skips) are in none.
({
  Map<String, String> comb,
  Map<String, String> tri,
  Map<String, String> seq,
  List<String> problems,
})
_yosysGroups(LibertyLibrary library, String text) {
  final comb = <String, String>{};
  final tri = <String, String>{};
  final seq = <String, String>{};
  final problems = <String>[];
  final moduleText = RegExp(
    r'^module (\S+) \([\s\S]*?^endmodule\n',
    multiLine: true,
  );
  for (final m in moduleText.allMatches(text)) {
    final name = m.group(1)!;
    final cell = library.cell(name);
    if (cell == null ||
        cell.groups.any((g) => g.name == 'statetable') ||
        !cell.pins.any((p) => p.direction == LibertyPinDirection.output)) {
      continue;
    }
    final module = m
        .group(0)!
        .replaceFirst('module $name (', 'module lcm_gen_$name (');
    if (cell.storage != null) {
      final form = _yosysStorageForm(module, cell.storage!);
      if (form.problem != null) {
        problems.add('$name ${form.problem}');
      } else {
        seq[name] = form.text!;
      }
    } else if (cell.pins.any((p) => p.threeState != null)) {
      tri[name] = module;
    } else {
      comb[name] = module;
    }
  }
  return (comb: comb, tri: tri, seq: seq, problems: problems);
}

/// [module], a generated `ff` or `latch` module, with its event-driven
/// storage block replaced by one Yosys maps to `$dffsr` or `$dlatch`, for
/// the miter only: an `always` block on `posedge` of the clock, the set and
/// the reset for a flip-flop, `always @*` for a latch, one block per state
/// variable. Every other line (the ports, the generator's assigns of the
/// clock, next state, data, enable, clear and preset expressions, the
/// outputs) stays as generated. Both asynchronous inputs active set each
/// state variable to its `clear_preset_var` (`L` or `H`; IQN's absent value
/// is the complement of IQ's), as the Liberty Reference Manual says. A
/// storage group this form cannot say (no clock or enable, another
/// `clear_preset_var`, a second block) is returned as a problem.
({String? text, String? problem}) _yosysStorageForm(
  String module,
  LibertyStorage storage,
) {
  ({String? text, String? problem}) fail(String why) =>
      (text: null, problem: why);
  final plain = RegExp(r'^[A-Za-z_][A-Za-z0-9_$]*$');
  final names = storage.stateNames;
  if (names.isEmpty || names.length > 2 || !names.every(plain.hasMatch)) {
    return fail('state_names');
  }
  final ff = storage.kind == LibertyStorageKind.flipFlop;
  if (ff && (storage.clockedOn == null || storage.nextState == null)) {
    return fail('no_clock');
  }
  if (!ff && (storage.enable == null || storage.dataIn == null)) {
    return fail('no_enable');
  }
  final clear = storage.clear != null;
  final preset = storage.preset != null;
  String? v1;
  String? v2;
  if (clear && preset) {
    v1 = storage.clearPresetVar1?.trim().toUpperCase();
    v2 = storage.clearPresetVar2?.trim().toUpperCase();
    if (v1 != 'L' && v1 != 'H') return fail('clear_preset_var1');
    v2 ??= v1 == 'L' ? 'H' : 'L';
    if (v2 != 'L' && v2 != 'H') return fail('clear_preset_var2');
  }
  final blocks = RegExp(
    r'^  always @\([^\n]*\) begin\n[\s\S]*?^  end\n',
    multiLine: true,
  ).allMatches(module).toList();
  if (blocks.length != 1) return fail('storage_blocks');

  final out = StringBuffer();
  // One state variable: its reg, the value it captures, and the
  // asynchronous input that sets it (preset for IQ, clear for IQN).
  void variable(int i, String reg, String next, String? both) {
    final setBy = i == 0 ? 'lcm_pre' : 'lcm_clr';
    final resetBy = i == 0 ? 'lcm_clr' : 'lcm_pre';
    final hasSet = i == 0 ? preset : clear;
    final hasReset = i == 0 ? clear : preset;
    String? s;
    String? r;
    if (hasSet) {
      s = hasReset ? "$setBy & (~$resetBy | 1'b${both == 'H' ? 1 : 0})" : setBy;
    }
    if (hasReset) {
      r = hasSet ? "$resetBy & (~$setBy | 1'b${both == 'L' ? 1 : 0})" : resetBy;
    }
    if (s != null) out.writeln('  wire lcm_y_s$i = $s;');
    if (r != null) out.writeln('  wire lcm_y_r$i = $r;');
    final branches = StringBuffer();
    if (r != null) branches.write("if (lcm_y_r$i) $reg <= 1'b0; else ");
    if (s != null) branches.write("if (lcm_y_s$i) $reg <= 1'b1; else ");
    if (ff) {
      final events = <String>[
        'posedge lcm_ck',
        if (s != null) 'posedge lcm_y_s$i',
        if (r != null) 'posedge lcm_y_r$i',
      ];
      out.writeln(
        '  always @(${events.join(' or ')}) $branches$reg <= $next;',
      );
    } else {
      out.writeln('  always @* ${branches}if (lcm_en) $reg <= $next;');
    }
  }

  final ns = ff ? 'lcm_ns' : 'lcm_d';
  variable(0, names[0], ns, v1);
  if (names.length > 1) variable(1, names[1], '(~$ns)', v2);
  return (
    text: module
        .replaceRange(blocks.single.start, blocks.single.end, out.toString())
        .replaceFirst("  reg lcm_kick;\n  initial #0 lcm_kick = 1'b1;\n", '')
        .replaceFirst('  reg lcm_ck_q;\n', ''),
    problem: null,
  );
}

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

/// One cell the oracle bench instantiates.
typedef _BenchCell = ({
  String name,
  List<String> ins,
  List<String> outs,
  bool comb,
  LibertyCell cell,
});

/// The cells of [library] the oracle bench instantiates: every cell with an
/// output and no inout pin, in Liberty order.
List<_BenchCell> _benchCells(LibertyLibrary library) {
  final cells = <_BenchCell>[];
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
    cells.add((name: cell.name, ins: ins, outs: outs, comb: comb, cell: cell));
  }
  return cells;
}

/// The bench cells of [library] with storage or a state table.
Set<String> _sequentialBenchCells(LibertyLibrary library) => <String>{
  for (final c in _benchCells(library))
    if (!c.comb) c.name,
};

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
  final cells = _benchCells(library);
  for (var k = 0; k < cells.length; k++) {
    final c = cells[k];
    final n = c.ins.isEmpty ? 1 : c.ins.length;
    b
      ..writeln('  reg [${n - 1}:0] i$k;')
      ..writeln('  integer v$k, j$k;')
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
  // The fixed sequences of the fixture README ("The PDK-model oracle's fixed
  // sequences"), one fork branch per cell with storage or a state table,
  // from the all-zero inputs; then the random walk for every cell.
  b
    ..writeln('    #10;')
    ..writeln('    fork');
  for (var k = 0; k < cells.length; k++) {
    final c = cells[k];
    if (c.comb) continue;
    final name = c.name;
    final n = c.ins.length;
    String check(String step, [String args = '']) =>
        '      if (g$k !== p$k) \$display("DIFF $name $step %b %b"$args, '
        'g$k, p$k);';
    b.writeln('      begin');
    final seq = _fixedSequence(c.cell, c.ins);
    if (seq.problem != null) {
      b.writeln('      \$display("NOROLE $name ${seq.problem}");');
    } else {
      // From all zero to the first step, and back after the last, one pin at
      // a time: never two pins of different roles in one change.
      final steps = <int>[];
      var at = 0;
      void walk(int to) {
        for (var j = 0; j < n; j++) {
          if ((at ^ to) >> j & 1 == 1) {
            at ^= 1 << j;
            steps.add(at);
          }
        }
      }

      for (final v in seq.vectors) {
        if (steps.isEmpty) walk(v);
        if (v != at) steps.add(v);
        at = v;
      }
      walk(0);
      for (var s = 0; s < steps.length; s++) {
        b
          ..writeln("      i$k = $n'd${steps[s]}; #10;")
          ..writeln(check('F$s'));
      }
      if (n >= 1 && n <= 8) {
        // From every input combination, visited in Gray-code order, each
        // input flipped and restored: every change is one pin.
        b
          ..writeln(
            '      for (v$k = 0; v$k < ${1 << n}; v$k = v$k + 1) begin',
          )
          ..writeln('        i$k = v$k ^ (v$k >> 1); #10;')
          ..writeln(check('G%0d', ', v$k'))
          ..writeln('        for (j$k = 0; j$k < $n; j$k = j$k + 1) begin')
          ..writeln("          i$k = i$k ^ ($n'd1 << j$k); #10;")
          ..writeln(check('H%0d.%0d', ', v$k, j$k'))
          ..writeln("          i$k = i$k ^ ($n'd1 << j$k); #10;")
          ..writeln(check('R%0d.%0d', ', v$k, j$k'))
          ..writeln('        end')
          ..writeln('      end');
      }
      b.writeln('      \$display("SEQ $name ${steps.length}");');
    }
    b.writeln('      end');
  }
  b
    ..writeln('    join')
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

/// The names [text] (a Liberty expression) reads that are in [ins], or null
/// when it does not parse.
List<String>? _pinsOf(String? text, List<String> ins) {
  if (text == null) return const <String>[];
  final e = LibertyExpression.tryParse(text);
  if (e == null) return null;
  return <String>[
    for (final v in e.variables)
      if (ins.contains(v)) v,
  ];
}

/// The fixed oracle sequence of [cell] (whose input pins, in bus order, are
/// [ins]): the steps the fixture README writes by pin role for an `ff`, a
/// `latch` and a clock gate, each a value of the input bus. Empty for a
/// state table that is not a clock gate (the exhaustive flips cover it);
/// `problem` says why the roles could not be found.
({List<int> vectors, String? problem}) _fixedSequence(
  LibertyCell cell,
  List<String> ins,
) {
  ({List<int> vectors, String? problem}) fail(String why) =>
      (vectors: const <int>[], problem: why);
  int bit(String pin) => 1 << ins.indexOf(pin);
  int setPins(int v, List<String> pins, int a) {
    var w = v;
    for (var i = 0; i < pins.length; i++) {
      w = (a >> i) & 1 == 1 ? w | bit(pins[i]) : w & ~bit(pins[i]);
    }
    return w;
  }

  final out = <int>[];
  var cur = 0;
  void go(int v) {
    if (out.isEmpty || v != cur) out.add(v);
    cur = v;
  }

  final storage = cell.storage;
  if (storage == null) {
    final type = cell.attributes['clock_gating_integrated_cell'];
    if (type == null) return (vectors: const <int>[], problem: null);
    String? flagged(String attribute) {
      for (final pin in cell.pins) {
        final value = (pin.attributes[attribute] ?? '').trim().toLowerCase();
        if (value == 'true' && ins.contains(pin.name)) return pin.name;
      }
      return null;
    }

    final clock = flagged('clock_gate_clock_pin');
    final enable = flagged('clock_gate_enable_pin');
    final test = flagged('clock_gate_test_pin');
    if (clock == null || enable == null) return fail('clock_gate_pins');
    final controls = <String>[enable, ?test];
    go(0);
    for (var a = 0; a < 1 << controls.length; a++) {
      go(cur & ~bit(clock));
      go(setPins(cur, controls, a));
      go(cur | bit(clock));
      for (final pin in controls) {
        go(cur ^ bit(pin));
        go(cur ^ bit(pin));
      }
      go(cur & ~bit(clock));
    }
    return (vectors: out, problem: null);
  }

  // The expressions, evaluated over the input bus and the state variables.
  final state = storage.stateNames;
  final names = <String>[...ins, ...state];
  bool eval(String? text, int v, {bool q = false}) {
    final e = text == null ? null : LibertyExpression.tryParse(text);
    if (e == null) return false;
    var assignment = v;
    if (state.isNotEmpty && q) assignment |= 1 << ins.length;
    if (state.length > 1 && !q) assignment |= 1 << (ins.length + 1);
    return e.evaluate(names, assignment);
  }

  /// [v] with [pins] set so [want] holds, or null.
  int? solve(int v, List<String> pins, bool Function(int v) want) {
    for (var a = 0; a < 1 << pins.length; a++) {
      final w = setPins(v, pins, a);
      if (want(w)) return w;
    }
    return null;
  }

  final ff = storage.kind == LibertyStorageKind.flipFlop;
  final timing = _pinsOf(ff ? storage.clockedOn : storage.enable, ins);
  final clearPins = _pinsOf(storage.clear, ins);
  final presetPins = _pinsOf(storage.preset, ins);
  final dataAll = _pinsOf(ff ? storage.nextState : storage.dataIn, ins);
  if (timing == null ||
      clearPins == null ||
      presetPins == null ||
      dataAll == null) {
    return fail('unparseable');
  }
  if (timing.isEmpty) return fail('no_clock');
  final timingText = ff ? storage.clockedOn : storage.enable;
  final dataText = ff ? storage.nextState : storage.dataIn;
  final roles = <String>[...timing, ...clearPins, ...presetPins];
  if (roles.toSet().length != roles.length) return fail('shared_pins');
  final data = <String>[
    for (final pin in dataAll)
      if (!roles.contains(pin)) pin,
  ];
  if (data.length > 6) return fail('too_many_data_pins');

  int? timingTo(int v, bool on) =>
      solve(v, timing, (w) => eval(timingText, w) == on);
  int? clearTo(int v, bool on) => storage.clear == null
      ? v
      : solve(v, clearPins, (w) => eval(storage.clear, w) == on);
  int? presetTo(int v, bool on) => storage.preset == null
      ? v
      : solve(v, presetPins, (w) => eval(storage.preset, w) == on);
  // Data that gives [value] whatever the state holds.
  int? dataFor(int v, bool value) => solve(
    v,
    data,
    (w) => eval(dataText, w) == value && eval(dataText, w, q: true) == value,
  );

  var start = clearTo(0, false);
  start = start == null ? null : presetTo(start, false);
  start = start == null ? null : timingTo(start, false);
  if (start == null) return fail('no_idle');
  go(start);

  /// Steps to [value] through the data pins and one active period.
  String? capture(bool value) {
    final d = dataFor(cur, value);
    if (d == null) return 'no_data_for_$value';
    go(d);
    final on = timingTo(cur, true);
    final off = on == null ? null : timingTo(on, false);
    if (on == null || off == null) return 'no_clock_values';
    go(on);
    go(off);
    return null;
  }

  int? assertAsync(int v, bool clear, {required bool on}) =>
      clear ? clearTo(v, on) : presetTo(v, on);
  final asyncs = <bool>[
    if (storage.clear != null) true,
    if (storage.preset != null) false,
  ];

  // 1. Every data combination: set, active, inverted while active, idle (a
  // latch: transparent through every combination, then held).
  if (ff) {
    for (var a = 0; a < 1 << data.length; a++) {
      go(setPins(cur, data, a));
      final on = timingTo(cur, true);
      if (on == null) return fail('no_clock_values');
      go(on);
      go(setPins(cur, data, ~a));
      final off = timingTo(cur, false);
      if (off == null) return fail('no_clock_values');
      go(off);
    }
  } else {
    final on = timingTo(cur, true);
    if (on == null) return fail('no_enable_values');
    go(on);
    for (var a = 0; a < 1 << data.length; a++) {
      go(setPins(cur, data, a));
    }
    final off = timingTo(cur, false);
    if (off == null) return fail('no_enable_values');
    go(off);
    for (var a = 0; a < 1 << data.length; a++) {
      go(setPins(cur, data, a));
    }
    go(timingTo(cur, true)!);
    go(timingTo(cur, false)!);
  }

  // 2. Each asynchronous input alone, idle, from each state.
  for (final clear in asyncs) {
    for (final q in const <bool>[false, true]) {
      final problem = capture(q);
      if (problem != null) return fail(problem);
      final on = assertAsync(cur, clear, on: true);
      if (on == null) return fail('no_async_values');
      go(on);
      go(assertAsync(cur, clear, on: false)!);
    }
  }

  // 3. Both, released clear first, then preset first.
  if (asyncs.length == 2) {
    for (final clearFirst in const <bool>[true, false]) {
      go(clearTo(cur, true)!);
      go(presetTo(cur, true)!);
      go(assertAsync(cur, clearFirst, on: false)!);
      go(assertAsync(cur, !clearFirst, on: false)!);
    }
  }

  // 4. Each released while the clock (or enable) is active.
  for (final clear in asyncs) {
    final problem = capture(clear);
    if (problem != null) return fail(problem);
    // Data for the value the next edge should capture: the other one.
    final d = dataFor(cur, clear);
    if (d == null) return fail('no_data_for_$clear');
    go(d);
    go(assertAsync(cur, clear, on: true)!);
    go(timingTo(cur, true)!);
    go(assertAsync(cur, clear, on: false)!);
    go(timingTo(cur, false)!);
    go(timingTo(cur, true)!);
    go(timingTo(cur, false)!);
  }
  return (vectors: out, problem: null);
}
