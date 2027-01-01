// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The cell-model generator on the hand-written fixture library
// (test/fixtures/liberty_models/cells.lib). The expected unmodellable list,
// the ports and every behaviour come from the fixture's README.md, derived by
// hand from the Liberty strings before the generator was written; the
// simulated behaviour is checked under Icarus by
// test/static/liberty_cell_models_live_test.dart.

import 'package:crux_liberty/crux_liberty.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/services/flow/gate_level/gls_netlist.dart';
import 'package:simcrux/services/flow/gate_level/liberty_cell_models.dart';

const String _fixture = 'test/fixtures/liberty_models/cells.lib';

/// A sky130-shaped library: most cells declare `VGND`, `VNB`, `VPB`, `VPWR`
/// (in that order), one adds `KAPWR`, one declares none.
const String _skyShaped = '''
library (sky_shaped) {
  cell (sky__inv_1) {
    pg_pin (VGND) { pg_type : primary_ground ; }
    pg_pin (VNB) { pg_type : nwell ; }
    pg_pin (VPB) { pg_type : pwell ; }
    pg_pin (VPWR) { pg_type : primary_power ; }
    pin (A) { direction : input ; }
    pin (Y) { direction : output ; function : "!A" ; }
  }
  cell (sky__buf_1) {
    pg_pin (VGND) { pg_type : primary_ground ; }
    pg_pin (VNB) { pg_type : nwell ; }
    pg_pin (VPB) { pg_type : pwell ; }
    pg_pin (VPWR) { pg_type : primary_power ; }
    pin (A) { direction : input ; }
    pin (X) { direction : output ; function : "A" ; }
  }
  cell (sky__lpflow_1) {
    pg_pin (KAPWR) { pg_type : backup_power ; }
    pg_pin (VGND) { pg_type : primary_ground ; }
    pg_pin (VNB) { pg_type : nwell ; }
    pg_pin (VPB) { pg_type : pwell ; }
    pg_pin (VPWR) { pg_type : primary_power ; }
    pin (A) { direction : input ; }
    pin (X) { direction : output ; function : "A" ; }
  }
  cell (sky__conb_1) {
    pin (HI) { direction : output ; function : "1" ; }
  }
}
''';

/// The module text of [cell] in [text].
String _module(String text, String cell) {
  final start = text.indexOf('module $cell (');
  expect(start, greaterThanOrEqualTo(0), reason: '$cell is not written');
  final end = text.indexOf('endmodule', start);
  return text.substring(start, end + 'endmodule'.length);
}

void main() {
  late LibertyCellModelSet set;

  setUpAll(() {
    set = LibertyCellModels.generate(LibertyParser.parseFile(_fixture));
  });

  group('the fixture library', () {
    test('the unmodellable cells and their reasons are the README list', () {
      expect(
        <String, String>{
          for (final u in set.unmodelled) u.name: u.reason.wireName,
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
      for (final u in set.unmodelled) {
        expect(u.line, isNotNull, reason: '${u.name} names its line');
      }
    });

    test('a master-slave flip-flop is reported with the attribute that makes '
        'it one, never written as a single-edge flip-flop', () {
      final ms = set.unmodelled.singleWhere((u) => u.name == 'DFF_MS');
      expect(ms.reason, LibertyUnmodelledReason.masterSlave);
      expect(ms.detail, 'clocked_on_also');
      expect(set.text, isNot(contains('module DFF_MS (')));
      // Each of the three master-slave attributes, in an ff or a latch.
      for (final (group, attribute) in <(String, String)>[
        ('ff', 'clocked_on_also'),
        ('ff', 'data_in_also'),
        ('latch', 'enable_also'),
      ]) {
        final body = group == 'ff'
            ? 'clocked_on : "CK" ; next_state : "D" ; $attribute : "D" ;'
            : 'enable : "CK" ; data_in : "D" ; $attribute : "D" ;';
        final s = LibertyCellModels.generate(
          LibertyParser.parseString('''
library (ms) {
  cell (C) {
    $group (IQ, IQN) { $body }
    pin (CK) { direction : input ; }
    pin (D) { direction : input ; }
    pin (Q) { direction : output ; function : "IQ" ; }
  }
}
''', path: 'ms.lib'),
        );
        expect(
          s.unmodelled.map((u) => '${u.label} ${u.detail}'),
          <String>['C master_slave $attribute'],
          reason: '$group with $attribute',
        );
      }
    });

    test('two ff groups in one cell are a bank, named as storage', () {
      final two = set.unmodelled.singleWhere((u) => u.name == 'DFF2');
      expect(two.reason, LibertyUnmodelledReason.bank);
      expect(two.detail, 'storage');
    });

    test('every other cell is written, in Liberty order', () {
      expect(set.modelled, <String>[
        'INV',
        'NAND2',
        'XOR2',
        'TBUF',
        'DFF',
        'DFFN',
        'DFFRS',
        'LATCH',
        'ICG',
        'DECAP',
        'ANTENNA',
        'ISO',
      ]);
      for (final u in set.unmodelled) {
        expect(set.text, isNot(contains('module ${u.name} (')));
      }
    });

    test('signal ports in Liberty order, supply ports only under the '
        'define', () {
      expect(
        _module(set.text, 'NAND2'),
        startsWith(
          'module NAND2 (A, B, Y\n'
          '`ifdef USE_POWER_PINS\n'
          '  , VPWR, VGND\n'
          '`endif\n'
          ');\n'
          '  input A;\n'
          '  input B;\n'
          '  output Y;\n'
          '`ifdef USE_POWER_PINS\n'
          '  inout VPWR;\n'
          '  inout VGND;\n'
          '`endif\n',
        ),
      );
    });

    test('a cell with no signal port has the supply ports alone', () {
      expect(
        _module(set.text, 'DECAP'),
        'module DECAP (\n'
        '`ifdef USE_POWER_PINS\n'
        '  VPWR, VGND\n'
        '`endif\n'
        ');\n'
        '`ifdef USE_POWER_PINS\n'
        '  inout VPWR;\n'
        '  inout VGND;\n'
        '`endif\n'
        'endmodule',
      );
    });

    test('ANTENNA keeps its input A and its supply ports, and has no '
        'logic', () {
      final m = _module(set.text, 'ANTENNA');
      expect(m, startsWith('module ANTENNA (A\n'));
      expect(m, contains('  input A;\n'));
      expect(m, contains('  , VPWR, VGND\n'));
      expect(m, isNot(contains('assign')));
      expect(m, isNot(contains('always')));
    });

    test('white space between operands is AND (NAND2 is !(A B))', () {
      expect(_module(set.text, 'NAND2'), contains('assign Y = (~(A & B));'));
    });

    test('three_state is true when the output is high impedance', () {
      expect(
        _module(set.text, 'TBUF'),
        contains("assign Y = ((~EN)) ? 1'bz : A;"),
      );
    });

    test('power_down_function drives the output to x under the define '
        'only', () {
      expect(
        _module(set.text, 'ISO'),
        contains(
          '`ifdef USE_POWER_PINS\n'
          "  assign Y = (((~VPWR) | VGND)) ? 1'bx : (A);\n"
          '`else\n'
          '  assign Y = A;\n'
          '`endif\n',
        ),
      );
    });

    test('both asynchronous inputs active take the clear_preset_vars, and '
        'each alone clears or presets', () {
      final m = _module(set.text, 'DFFRS');
      expect(m, contains('assign lcm_clr = (~RN);'));
      expect(m, contains('assign lcm_pre = (~SN);'));
      expect(
        m,
        contains(
          "    if (lcm_clr === 1'b1 && lcm_pre === 1'b1) begin\n"
          "      IQ <= 1'b0; IQN <= 1'b1;\n",
        ),
      );
      expect(
        m,
        contains(
          "end else if (lcm_clr === 1'b1 && lcm_pre === 1'b0) begin\n"
          "      IQ <= 1'b0; IQN <= 1'b1;\n",
        ),
      );
      expect(
        m,
        contains(
          "end else if (lcm_pre === 1'b1 && lcm_clr === 1'b0) begin\n"
          "      IQ <= 1'b1; IQN <= 1'b0;\n",
        ),
      );
      // Level-sensitive: the block wakes on every change of clear and
      // preset, release included, not only on their rising edges.
      expect(
        m,
        contains('always @(lcm_ck or lcm_clr or lcm_pre or lcm_kick) begin'),
      );
      // The block also evaluates once after time zero, so a reset held from
      // time zero clears at once.
      expect(m, contains("  initial #0 lcm_kick = 1'b1;\n"));
      expect(m, isNot(contains('posedge')));
    });

    test('a falling-edge flip-flop clocks on the inverted clock', () {
      expect(_module(set.text, 'DFFN'), contains('assign lcm_ck = (~CLK);'));
      expect(_module(set.text, 'DFF'), contains('assign lcm_ck = CLK;'));
    });

    test('a latch follows its data while enabled', () {
      final m = _module(set.text, 'LATCH');
      expect(m, contains('always @(lcm_en or lcm_d or lcm_kick) begin'));
      expect(m, contains("if (lcm_en === 1'b1) begin\n      IQ <= lcm_d;"));
    });

    test('a clock gate becomes its table, in row order, and its '
        'state_function', () {
      final m = _module(set.text, 'ICG');
      expect(m, contains('  reg M0;\n'));
      expect(
        m,
        contains(
          '  always @(CLK or GATE or lcm_kick) begin\n'
          "    if (CLK === 1'b0 && GATE === 1'b0) begin\n"
          "      M0 <= 1'b0;\n"
          "    end else if (CLK === 1'b0 && GATE === 1'b1) begin\n"
          "      M0 <= 1'b1;\n"
          "    end else if (CLK === 1'b1) begin\n"
          '      M0 <= M0;\n'
          '    end else begin\n'
          "      M0 <= 1'bx;\n"
          '    end\n'
          '  end\n',
        ),
      );
      expect(m, contains('assign GCLK = (CLK & M0);'));
      expect(m, isNot(contains('input M0')));
    });

    test('the header names the Liberty file, its library and the generator, '
        'and two generations are byte-identical', () {
      expect(
        set.text,
        startsWith(
          '// Functional cell models generated from cells.lib\n'
          '// (library lcm_fixture) by the '
          '${LibertyCellModels.generatorName}.\n',
        ),
      );
      final again = LibertyCellModels.generate(
        LibertyParser.parseFile(_fixture),
      );
      expect(again.text, set.text);
    });

    test('a clock gate whose flagged test pin the table and the output never '
        'read is reported by name, and the library still generates', () {
      // TE carries clock_gate_test_pin but is in neither the table's inputs
      // nor GCLK's state_function, so the type check has no value for it.
      const text = '''
library (stray_pin) {
  cell (ICG_STRAY) {
    clock_gating_integrated_cell : "latch_posedge_precontrol" ;
    statetable ("CLK GATE", "M0") {
      table : "L L : - : L, L H : - : H, H - : - : N" ;
    }
    pin (CLK) { direction : input ; clock_gate_clock_pin : true ; }
    pin (GATE) { direction : input ; clock_gate_enable_pin : true ; }
    pin (TE) { direction : input ; clock_gate_test_pin : true ; }
    pin (GCLK) {
      direction : output ;
      clock_gate_out_pin : true ;
      state_function : "CLK M0" ;
    }
    pin (M0) { direction : internal ; internal_node : M0 ; }
  }
  cell (BUF) {
    pin (A) { direction : input ; }
    pin (Y) { direction : output ; function : "A" ; }
  }
}
''';
      final stray = LibertyCellModels.generate(
        LibertyParser.parseString(text, path: 'stray.lib'),
      );
      expect(stray.unmodelled, <LibertyUnmodelledCell>[
        const LibertyUnmodelledCell(
          'ICG_STRAY',
          LibertyUnmodelledReason.statetableDisagrees,
          line: 2,
          detail: 'TE',
        ),
      ]);
      expect(stray.modelled, <String>['BUF']);
      expect(stray.text, isNot(contains('module ICG_STRAY')));
    });

    test('another power define is the one the ports sit under', () {
      final other = LibertyCellModels.generate(
        LibertyParser.parseFile(_fixture),
        powerDefine: 'PWR',
      );
      expect(other.text, contains('`ifdef PWR\n'));
      expect(other.text, isNot(contains('USE_POWER_PINS\n')));
    });
  });

  group('physical cells the Liberty lacks', () {
    final sky = LibertyParser.parseString(_skyShaped, path: 'sky.lib');

    test('the common supply set is the pg_pin set most cells declare, in '
        "the first such cell's order", () {
      expect(LibertyCellModels.commonSupplySet(sky), <String>[
        'VGND',
        'VNB',
        'VPB',
        'VPWR',
      ]);
    });

    test('a run-list name gets the common supply ports and no logic', () {
      final s = LibertyCellModels.generate(
        sky,
        physicalCells: <String>['sky__fill_1', 'sky__inv_1'],
      );
      expect(s.physicalStubs, <String>['sky__fill_1']);
      expect(
        _module(s.text, 'sky__fill_1'),
        'module sky__fill_1 (\n'
        '`ifdef USE_POWER_PINS\n'
        '  VGND, VNB, VPB, VPWR\n'
        '`endif\n'
        ');\n'
        '`ifdef USE_POWER_PINS\n'
        '  inout VGND;\n'
        '  inout VNB;\n'
        '  inout VPB;\n'
        '  inout VPWR;\n'
        '`endif\n'
        'endmodule',
      );
    });

    test('a netlist connecting a stub by name inside the set binds; a name '
        'outside it, or by position, is cell_not_in_liberty', () {
      final s = LibertyCellModels.generate(
        sky,
        physicalCells: <String>['sky__fill_1', 'sky__tap_1'],
      );
      final ok = GlsNetlistCells.parse('''
module top (a, y);
  input a; output y;
  sky__inv_1 u0 (.A(a), .Y(y), .VGND(g), .VNB(g), .VPB(v), .VPWR(v));
  sky__fill_1 FILLER_0 (.VGND(g), .VNB(g), .VPB(v), .VPWR(v));
  sky__tap_1 TAP_0 (.VGND(g), .VPWR(v));
endmodule
''');
      expect(s.check(ok), isEmpty);

      final outside = GlsNetlistCells.parse('''
module top (a);
  input a;
  sky__fill_1 FILLER_0 (.VDD(v), .VGND(g));
  sky__tap_1 TAP_0 (g, v);
  sky__mystery_1 M0 (.A(a));
endmodule
''');
      expect(s.check(outside), <LibertyUnmodelledCell>[
        const LibertyUnmodelledCell(
          'sky__fill_1',
          LibertyUnmodelledReason.cellNotInLiberty,
          detail: 'VDD',
        ),
        const LibertyUnmodelledCell(
          'sky__mystery_1',
          LibertyUnmodelledReason.cellNotInLiberty,
        ),
        const LibertyUnmodelledCell(
          'sky__tap_1',
          LibertyUnmodelledReason.cellNotInLiberty,
          detail: 'positional',
        ),
      ]);
    });

    test('a library with no pg_pin has an empty common set and its cells '
        'no supply ports', () {
      final none = LibertyParser.parseString('''
library (bare) {
  cell (AND2) {
    pin (A) { direction : input ; }
    pin (B) { direction : input ; }
    pin (X) { direction : output ; function : "A*B" ; }
  }
}
''', path: 'bare.lib');
      final s = LibertyCellModels.generate(none);
      expect(LibertyCellModels.commonSupplySet(none), isEmpty);
      expect(_module(s.text, 'AND2'), startsWith('module AND2 (A, B, X);\n'));
      expect(s.text, isNot(contains('ifdef')));
    });
  });

  group('the netlist check', () {
    test('an instantiated unmodellable cell is named with its reason', () {
      final cells = GlsNetlistCells.parse('''
module top (a, y);
  input a; output y;
  NOFUNC u0 (.A(a), .Y(y));
  INV u1 (.A(a), .Y(n));
  // NAND2 commented (.A(a));
  (* keep *) DECAP d0 ();
endmodule
''');
      expect(cells.uses.keys.toSet(), <String>{'NOFUNC', 'INV', 'DECAP'});
      final problems = set.check(cells);
      expect(problems.map((p) => p.label), <String>['NOFUNC no_function']);
    });

    test('a Liberty cell connected by position is named: its port order '
        "need not be the PDK model's", () {
      // NAND2's generated ports are A, B, Y; a PDK model may list Y first.
      final cells = GlsNetlistCells.parse('''
module top (a, b, y);
  input a, b; output y;
  NAND2 u0 (y, a, b);
  INV u1 (.A(a), .Y(n));
endmodule
''');
      expect(set.check(cells), <LibertyUnmodelledCell>[
        const LibertyUnmodelledCell(
          'NAND2',
          LibertyUnmodelledReason.positional,
          detail: 'positional',
        ),
      ]);
    });

    test('a written cell with one port and no supply binds by position', () {
      final one = LibertyCellModels.generate(
        LibertyParser.parseString('''
library (one_port) {
  cell (TIEHI) {
    pin (HI) { direction : output ; function : "1" ; }
  }
}
''', path: 'one.lib'),
      );
      final cells = GlsNetlistCells.parse(
        'module top (y); output y; TIEHI t0 (y); endmodule\n',
      );
      expect(one.check(cells), isEmpty);
    });

    test('modules the netlist defines are design modules, never cells', () {
      final cells = GlsNetlistCells.parse('''
module sub (a, y); input a; output y; INV i (.A(a), .Y(y)); endmodule
module top (a, y); input a; output y; sub s (.a(a), .y(y)); endmodule
''');
      expect(cells.uses.keys, <String>['INV']);
      expect(cells.uses['INV']!.instances, 1);
    });

    test('an escaped instance type is read without its backslash', () {
      final cells = GlsNetlistCells.parse(
        'module top (a); input a; \\INV  u0 (.A(a)); endmodule\n',
      );
      expect(cells.uses.keys, <String>['INV']);
    });
  });
}
