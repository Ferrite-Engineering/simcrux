// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_liberty/crux_liberty.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/services/flow/gate_level/gls_netlist.dart';

/// Why a cell has no generated model. The wire names are tokens: never
/// translated.
enum LibertyUnmodelledReason {
  /// An output with neither `function` nor `state_function`.
  noFunction('no_function'),

  /// A `statetable` with an edge entry (`R`, `F`, `~R`, `~F`) or an `X`
  /// next state: only level-sensitive tables are modelled.
  statetableEdge('statetable_edge'),

  /// A `statetable` that disagrees with the cell's
  /// `clock_gating_integrated_cell` type for some input, or a clock-gate
  /// type the generator does not check.
  statetableDisagrees('statetable_disagrees'),

  /// An `ff_bank` or `latch_bank` group, or more than one `ff`/`latch` group.
  bank('bank'),

  /// A function, table or storage expression that does not parse, or names
  /// a pin the cell does not declare.
  functionUnparseable('function_unparseable'),

  /// A pin with an `x_function`.
  xFunction('x_function'),

  /// A bus or bundle pin: standard cells have none, and none is modelled.
  busPin('bus_pin'),

  /// An `ff` or `latch` with a master-slave attribute (`clocked_on_also`,
  /// `enable_also` or `data_in_also`): a second clock or enable the
  /// single-edge model would drop.
  masterSlave('master_slave'),

  /// A Liberty cell the netlist connects by position: the generated module's
  /// port order (signal pins in Liberty order) need not be the one the
  /// netlist was written against.
  positional('positional'),

  /// A cell the netlist instantiates that the Liberty does not declare and
  /// the run's physical-cell lists do not name, or such a physical cell
  /// connected by position or on a port outside the library's common supply
  /// set.
  cellNotInLiberty('cell_not_in_liberty');

  const LibertyUnmodelledReason(this.wireName);

  /// The token in the result.
  final String wireName;
}

/// One cell without a model, and why.
@immutable
class LibertyUnmodelledCell {
  /// Creates the entry.
  const LibertyUnmodelledCell(this.name, this.reason, {this.line, this.detail});

  /// The cell's name as the Liberty (or the netlist) writes it.
  final String name;

  /// Why it has no model.
  final LibertyUnmodelledReason reason;

  /// The Liberty line of the cell, when it is a Liberty cell.
  final int? line;

  /// A short qualifier: the pin, the port name, or the attribute. Never a
  /// path.
  final String? detail;

  /// `<name> <reason>`, as the CLI and the result row list it.
  String get label => '$name ${reason.wireName}';

  @override
  bool operator ==(Object other) =>
      other is LibertyUnmodelledCell &&
      other.name == name &&
      other.reason == reason &&
      other.line == line &&
      other.detail == detail;

  @override
  int get hashCode => Object.hash(name, reason, line, detail);

  @override
  String toString() =>
      'LibertyUnmodelledCell($label${detail == null ? '' : ' ($detail)'})';
}

/// The functional models generated from one Liberty file.
@immutable
class LibertyCellModelSet {
  /// Creates the set.
  const LibertyCellModelSet({
    required this.text,
    required this.libertyFile,
    required this.libraryName,
    required this.modelled,
    required this.unmodelled,
    required this.commonSupply,
    required this.physicalStubs,
    required this.portCounts,
  });

  /// Each written Liberty cell's module ports with the power define on: its
  /// signal pins and its `pg_pin`s.
  final Map<String, int> portCounts;

  /// The Verilog: one module per modelled cell, in Liberty order, then the
  /// physical-only stubs the run named that the Liberty lacks.
  final String text;

  /// The Liberty file's base name: provenance, never a path.
  final String libertyFile;

  /// The `library` group's name.
  final String? libraryName;

  /// Every Liberty cell written, in Liberty order.
  final List<String> modelled;

  /// Every Liberty cell not written, in Liberty order, with its reason.
  final List<LibertyUnmodelledCell> unmodelled;

  /// The library's common supply set: the `pg_pin` set the most cells
  /// declare, in the order the first such cell declares it.
  final List<String> commonSupply;

  /// The run-list physical cells written as stubs with [commonSupply] ports.
  final List<String> physicalStubs;

  /// The cell types [cells] instantiates that these models cannot simulate,
  /// sorted by name: an unmodellable Liberty cell, a written Liberty cell of
  /// more than one port connected by position, a type neither the Liberty
  /// nor the run's physical lists name, and a physical stub connected by
  /// position or on a port outside [commonSupply].
  List<LibertyUnmodelledCell> check(GlsNetlistCells cells) {
    final unmodelledByName = <String, LibertyUnmodelledCell>{
      for (final u in unmodelled) u.name: u,
    };
    final written = modelled.toSet();
    final stubs = physicalStubs.toSet();
    final supply = commonSupply.toSet();
    final out = <LibertyUnmodelledCell>[];
    final names = cells.uses.keys.toList()..sort();
    for (final name in names) {
      final use = cells.uses[name]!;
      final known = unmodelledByName[name];
      if (known != null) {
        out.add(known);
        continue;
      }
      if (written.contains(name)) {
        if (use.positional && (portCounts[name] ?? 0) > 1) {
          out.add(
            LibertyUnmodelledCell(
              name,
              LibertyUnmodelledReason.positional,
              detail: 'positional',
            ),
          );
        }
        continue;
      }
      if (stubs.contains(name)) {
        if (use.positional) {
          out.add(
            LibertyUnmodelledCell(
              name,
              LibertyUnmodelledReason.cellNotInLiberty,
              detail: 'positional',
            ),
          );
          continue;
        }
        final outside =
            (use.ports.where((port) => !supply.contains(port)).toList()
              ..sort());
        if (outside.isNotEmpty) {
          out.add(
            LibertyUnmodelledCell(
              name,
              LibertyUnmodelledReason.cellNotInLiberty,
              detail: outside.first,
            ),
          );
        }
        continue;
      }
      out.add(
        LibertyUnmodelledCell(name, LibertyUnmodelledReason.cellNotInLiberty),
      );
    }
    return out;
  }
}

/// Writes functional Verilog models of a Liberty library's cells, for
/// gate-level simulation with any cell library.
///
/// One module per cell, from its `function`, `three_state`, `ff`, `latch`
/// and level-sensitive `statetable` groups, with its `pg_pin`s as `inout`
/// ports under the power define and `power_down_function` driving an output
/// to x. Zero delay; flip-flops capture with non-blocking assignments on the
/// clock's rising transition, and their asynchronous clear and preset are
/// level-sensitive, release included. A cell that cannot be modelled is
/// reported by name with its reason, never written as an empty module.
abstract final class LibertyCellModels {
  /// The name the generated file's header gives its generator.
  static const String generatorName = 'SimCrux Liberty cell-model generator';

  /// The models of [library]'s cells, and the stubs of [physicalCells]
  /// (run-list names: fill, decap, tap and endcap cells) the library lacks.
  ///
  /// [powerDefine] switches the supply ports on (the run's
  /// `VERILOG_POWER_DEFINE`); [libertyFile] is the base name the header
  /// names, the library's own path's base name by default.
  static LibertyCellModelSet generate(
    LibertyLibrary library, {
    String powerDefine = 'USE_POWER_PINS',
    Iterable<String> physicalCells = const <String>[],
    String? libertyFile,
  }) {
    final file = libertyFile ?? p.basename(library.path);
    final supply = commonSupplySet(library);
    final out = StringBuffer()
      ..writeln('// Functional cell models generated from $file')
      ..writeln(
        '// (library ${library.name ?? 'unnamed'}) by the $generatorName.',
      )
      ..writeln(
        '// Zero delay, no timing checks. Supply ports exist only under '
        '`$powerDefine.',
      )
      ..writeln('`timescale 1ns / 1ps')
      ..writeln();
    final modelled = <String>[];
    final unmodelled = <LibertyUnmodelledCell>[];
    final portCounts = <String, int>{};
    final declared = <String>{};
    for (final cell in library.cells) {
      if (!declared.add(cell.name)) continue;
      final result = _CellWriter(cell, powerDefine).write();
      if (result.problem != null) {
        unmodelled.add(result.problem!);
      } else {
        out
          ..write(result.text)
          ..writeln();
        modelled.add(cell.name);
        portCounts[cell.name] =
            cell.pins
                .where((pin) => pin.direction != LibertyPinDirection.internal)
                .length +
            cell.pgPinDetails.length;
      }
    }
    final stubs = <String>[];
    for (final name in physicalCells) {
      if (declared.contains(name) || stubs.contains(name)) continue;
      stubs.add(name);
      out
        ..write(_stub(name, supply, powerDefine))
        ..writeln();
    }
    return LibertyCellModelSet(
      text: out.toString(),
      libertyFile: file,
      libraryName: library.name,
      modelled: modelled,
      unmodelled: unmodelled,
      commonSupply: supply,
      physicalStubs: stubs,
      portCounts: portCounts,
    );
  }

  /// The `pg_pin` set the most cells of [library] declare, in the order the
  /// first such cell declares it; a tie goes to the set that occurs first.
  /// Empty when no cell declares a `pg_pin`.
  static List<String> commonSupplySet(LibertyLibrary library) {
    final counts = <String, int>{};
    final firstOrder = <String, List<String>>{};
    for (final cell in library.cells) {
      final names = <String>[for (final pg in cell.pgPinDetails) pg.name];
      if (names.isEmpty) continue;
      final key = (List<String>.of(names)..sort()).join(' ');
      counts[key] = (counts[key] ?? 0) + 1;
      firstOrder.putIfAbsent(key, () => names);
    }
    String? best;
    for (final key in firstOrder.keys) {
      if (best == null || counts[key]! > counts[best]!) best = key;
    }
    return best == null ? const <String>[] : firstOrder[best]!;
  }

  static String _stub(String name, List<String> supply, String define) {
    final b = StringBuffer()..write('module ${_id(name)} (');
    if (supply.isNotEmpty) {
      b
        ..writeln()
        ..writeln('`ifdef $define')
        ..writeln('  ${supply.map(_id).join(', ')}')
        ..writeln('`endif');
    }
    b.writeln(');');
    if (supply.isNotEmpty) {
      b.writeln('`ifdef $define');
      for (final s in supply) {
        b.writeln('  inout ${_id(s)};');
      }
      b.writeln('`endif');
    }
    b.writeln('endmodule');
    return b.toString();
  }
}

/// A Verilog identifier for [name]: as written when it is a plain identifier
/// and not a keyword, else escaped.
String _id(String name) {
  if (_plainIdentifier.hasMatch(name) && !_keywords.contains(name)) {
    return name;
  }
  return '\\$name ';
}

final RegExp _plainIdentifier = RegExp(r'^[A-Za-z_][A-Za-z0-9_$]*$');

const Set<String> _keywords = <String>{
  'always', 'and', 'assign', 'automatic', 'begin', 'buf', 'bufif0', //
  'bufif1', 'case', 'casex', 'casez', 'cell', 'cmos', 'config', 'deassign',
  'default', 'defparam', 'design', 'disable', 'edge', 'else', 'end',
  'endcase', 'endconfig', 'endfunction', 'endgenerate', 'endmodule',
  'endprimitive', 'endspecify', 'endtable', 'endtask', 'event', 'for',
  'force', 'forever', 'fork', 'function', 'generate', 'genvar', 'highz0',
  'highz1', 'if', 'ifnone', 'incdir', 'include', 'initial', 'inout', 'input',
  'instance', 'integer', 'join', 'large', 'liblist', 'library', 'localparam',
  'macromodule', 'medium', 'module', 'nand', 'negedge', 'nmos', 'nor',
  'noshowcancelled', 'not', 'notif0', 'notif1', 'or', 'output', 'parameter',
  'pmos', 'posedge', 'primitive', 'pull0', 'pull1', 'pulldown', 'pullup',
  'pulsestyle_ondetect', 'pulsestyle_onevent', 'rcmos', 'real', 'realtime',
  'reg', 'release', 'repeat', 'rnmos', 'rpmos', 'rtran', 'rtranif0',
  'rtranif1', 'scalared', 'showcancelled', 'signed', 'small', 'specify',
  'specparam', 'strong0', 'strong1', 'supply0', 'supply1', 'table', 'task',
  'time', 'tran', 'tranif0', 'tranif1', 'tri', 'tri0', 'tri1', 'triand',
  'trior', 'trireg', 'unsigned', 'use', 'vectored', 'wait', 'wand', 'weak0',
  'weak1', 'while', 'wire', 'wor', 'xnor', 'xor', 'logic', 'bit',
};

/// The `ff` and `latch` attributes of a master-slave cell.
const List<String> _masterSlaveKeys = <String>[
  'clocked_on_also',
  'enable_also',
  'data_in_also',
];

/// Thrown inside [_CellWriter] when the cell cannot be modelled.
final class _Unmodellable implements Exception {
  const _Unmodellable(this.reason, [this.detail]);
  final LibertyUnmodelledReason reason;
  final String? detail;
}

/// A clock-gate type the generator checks a state table against.
final class _GateType {
  const _GateType({
    required this.posedge,
    required this.pre,
    required this.post,
  });
  final bool posedge;
  final bool pre;
  final bool post;

  static _GateType? parse(String type) => switch (type) {
    'latch_posedge' => const _GateType(posedge: true, pre: false, post: false),
    'latch_posedge_precontrol' => const _GateType(
      posedge: true,
      pre: true,
      post: false,
    ),
    'latch_posedge_postcontrol' => const _GateType(
      posedge: true,
      pre: false,
      post: true,
    ),
    'latch_negedge' => const _GateType(posedge: false, pre: false, post: false),
    'latch_negedge_precontrol' => const _GateType(
      posedge: false,
      pre: true,
      post: false,
    ),
    'latch_negedge_postcontrol' => const _GateType(
      posedge: false,
      pre: false,
      post: true,
    ),
    _ => null,
  };
}

/// One parsed, level-sensitive state table.
final class _Table {
  const _Table(this.inputs, this.nodes, this.rows, this.line);
  final List<String> inputs;
  final List<String> nodes;

  /// Each row: input symbols (`L`, `H`, `-`), current-state symbols, next
  /// symbols (`L`, `H`, `N`, `-`).
  final List<({List<String> ins, List<String> cur, List<String> next})> rows;
  final int? line;

  /// The first row matching binary [ins] and [cur], or null.
  ({List<String> ins, List<String> cur, List<String> next})? match(
    List<bool> ins,
    List<bool> cur,
  ) {
    bool fits(String symbol, bool value) =>
        symbol == '-' || (symbol == 'H') == value;
    for (final row in rows) {
      var ok = true;
      for (var i = 0; i < ins.length && ok; i++) {
        ok = fits(row.ins[i], ins[i]);
      }
      for (var i = 0; i < cur.length && ok; i++) {
        ok = fits(row.cur[i], cur[i]);
      }
      if (ok) return row;
    }
    return null;
  }
}

final class _CellResult {
  const _CellResult.ok(this.text) : problem = null;
  const _CellResult.failed(this.problem) : text = '';
  final String text;
  final LibertyUnmodelledCell? problem;
}

/// Writes one cell's module, or says why it cannot.
final class _CellWriter {
  _CellWriter(this.cell, this.define);

  final LibertyCell cell;
  final String define;

  /// Names an expression may use, and the Verilog each stands for.
  final Map<String, String> _refs = <String, String>{};
  final Set<String> _pgNames = <String>{};

  _CellResult write() {
    try {
      return _CellResult.ok(_write());
    } on _Unmodellable catch (e) {
      return _CellResult.failed(
        LibertyUnmodelledCell(
          cell.name,
          e.reason,
          line: cell.line,
          detail: e.detail,
        ),
      );
    }
  }

  String _write() {
    for (final group in cell.groups) {
      if (group.name == 'ff_bank' || group.name == 'latch_bank') {
        throw _Unmodellable(LibertyUnmodelledReason.bank, group.name);
      }
    }
    final tables = <LibertyGroup>[
      for (final g in cell.groups)
        if (g.name == 'statetable') g,
    ];
    // Two or more ff or latch groups: the reader then keeps none of them
    // (`storage` is null and `hasOtherStorage` set), and a state table or a
    // bank, which also set it, is decided above or below.
    if (cell.hasOtherStorage && cell.storage == null && tables.isEmpty) {
      throw const _Unmodellable(LibertyUnmodelledReason.bank, 'storage');
    }
    final signals = <LibertyPin>[];
    final internals = <LibertyPin>[];
    for (final pin in cell.pins) {
      if (pin.isVector || pin.group != 'pin' || pin.members.isNotEmpty) {
        throw _Unmodellable(LibertyUnmodelledReason.busPin, pin.name);
      }
      if (pin.attributes.containsKey('x_function')) {
        throw _Unmodellable(LibertyUnmodelledReason.xFunction, pin.name);
      }
      if (pin.direction == LibertyPinDirection.internal) {
        internals.add(pin);
      } else {
        signals.add(pin);
      }
    }
    for (final pin in signals) {
      _refs[pin.name] = _id(pin.name);
    }
    final pg = <String>[for (final g in cell.pgPinDetails) g.name];
    _pgNames.addAll(pg);

    final body = StringBuffer();
    final storage = cell.storage;
    if (storage != null) {
      // The model reads only the single-edge keys; a master-slave cell's
      // second clock or enable would be dropped without a word.
      for (final key in _masterSlaveKeys) {
        if (storage.attributeLines.containsKey(key)) {
          throw _Unmodellable(LibertyUnmodelledReason.masterSlave, key);
        }
      }
      for (final name in storage.stateNames) {
        _refs[name] = _id(name);
      }
    }
    final parsedTables = <_Table>[];
    for (final group in tables) {
      final table = _parseTable(group);
      parsedTables.add(table);
      for (final node in table.nodes) {
        _refs[node] = _id(node);
      }
    }
    // Internal pins: a node or state variable already; one with a function
    // or another internal node gets a wire.
    final internalWires = <String, String>{};
    for (final pin in internals) {
      if (_refs.containsKey(pin.name)) continue;
      final function = pin.attributes['function'];
      final node = pin.attributes['internal_node'];
      if (function != null) {
        internalWires[pin.name] = function;
        _refs[pin.name] = _id(pin.name);
      } else if (node != null && node != pin.name) {
        internalWires[pin.name] = node;
        _refs[pin.name] = _id(pin.name);
      }
    }

    if (storage != null || parsedTables.isNotEmpty) {
      body
        ..writeln('  reg lcm_kick;')
        ..writeln("  initial #0 lcm_kick = 1'b1;");
    }
    if (storage != null) {
      body.write(
        storage.kind == LibertyStorageKind.flipFlop
            ? _flipFlop(storage)
            : _latch(storage),
      );
    }
    for (final table in parsedTables) {
      body.write(_tableBlock(table));
    }
    for (final entry in internalWires.entries) {
      body
        ..writeln('  wire ${_id(entry.key)};')
        ..writeln(
          '  assign ${_id(entry.key)} = ${_verilog(entry.value, entry.key)};',
        );
    }

    final outputs = <LibertyPin>[
      for (final pin in signals)
        if (pin.direction == LibertyPinDirection.output ||
            pin.direction == LibertyPinDirection.inout)
          pin,
    ];
    for (final pin in outputs) {
      final function = pin.attributes['function'];
      final stateFunction = pin.attributes['state_function'];
      final threeState = pin.attributes['three_state'];
      final source = function ?? stateFunction;
      if (source == null) {
        if (pin.direction == LibertyPinDirection.inout) continue;
        throw _Unmodellable(LibertyUnmodelledReason.noFunction, pin.name);
      }
      var core = _verilog(source, pin.name);
      if (threeState != null) {
        core = "(${_verilog(threeState, pin.name)}) ? 1'bz : $core";
      }
      final powerDown = pin.attributes['power_down_function'];
      final target = _id(pin.name);
      if (powerDown != null && pg.isNotEmpty) {
        final pd = _verilog(powerDown, pin.name, power: true);
        body
          ..writeln('`ifdef $define')
          ..writeln("  assign $target = ($pd) ? 1'bx : ($core);")
          ..writeln('`else')
          ..writeln('  assign $target = $core;')
          ..writeln('`endif');
      } else {
        body.writeln('  assign $target = $core;');
      }
    }
    if (parsedTables.isNotEmpty) {
      _crossCheck(parsedTables, signals);
    }

    final header = StringBuffer()
      ..write('module ${_id(cell.name)} (')
      ..write(signals.map((s) => _id(s.name)).join(', '));
    if (pg.isNotEmpty) {
      header
        ..writeln()
        ..writeln('`ifdef $define')
        ..writeln(
          '  ${signals.isEmpty ? '' : ', '}${pg.map(_id).join(', ')}',
        )
        ..writeln('`endif');
    }
    header.writeln(');');
    for (final pin in signals) {
      final direction = switch (pin.direction) {
        LibertyPinDirection.output => 'output',
        LibertyPinDirection.inout => 'inout',
        _ => 'input',
      };
      header.writeln('  $direction ${_id(pin.name)};');
    }
    if (pg.isNotEmpty) {
      header.writeln('`ifdef $define');
      for (final name in pg) {
        header.writeln('  inout ${_id(name)};');
      }
      header.writeln('`endif');
    }
    return '$header${body}endmodule\n';
  }

  // ── expressions ─────────────────────────────────────────────────────────

  LibertyExpression _parse(String text, String where) {
    final e = LibertyExpression.tryParse(text);
    if (e == null) {
      throw _Unmodellable(LibertyUnmodelledReason.functionUnparseable, where);
    }
    return e;
  }

  /// [text] as a Verilog expression. With [power], `pg_pin` names are
  /// allowed too.
  String _verilog(String text, String where, {bool power = false}) {
    final e = _parse(text, where);
    for (final name in e.variables) {
      if (_refs.containsKey(name)) continue;
      if (power && _pgNames.contains(name)) continue;
      throw _Unmodellable(LibertyUnmodelledReason.functionUnparseable, where);
    }
    return _emit(e, power: power);
  }

  String _emit(LibertyExpression e, {required bool power}) => switch (e) {
    LibertyConstant(:final value) => value ? "1'b1" : "1'b0",
    LibertyVariable(:final name) => _refs[name] ?? _id(name),
    LibertyNot(:final operand) => '(~${_emit(operand, power: power)})',
    LibertyBinary(:final operator, :final left, :final right) =>
      '(${_emit(left, power: power)} ${switch (operator) {
        LibertyOperator.and => '&',
        LibertyOperator.or => '|',
        LibertyOperator.xor => '^',
      }} ${_emit(right, power: power)})',
  };

  // ── storage ─────────────────────────────────────────────────────────────

  /// The value a `clear_preset_var` sets [state] to while both asynchronous
  /// inputs are active.
  String _clearPresetValue(String? symbol, String state) =>
      switch (symbol?.trim().toUpperCase()) {
        'L' => "1'b0",
        'H' => "1'b1",
        'N' => state,
        'T' => '(~$state)',
        _ => "1'bx",
      };

  /// The asynchronous part of a storage block, as the leading branches of
  /// an `if` chain, and the wires it reads; empty when there is none.
  ({String wires, String branches}) _async(
    LibertyStorage storage,
    String q,
    String? qn,
  ) {
    final clear = storage.clear;
    final preset = storage.preset;
    if (clear == null && preset == null) return (wires: '', branches: '');
    final wires = StringBuffer();
    if (clear != null) {
      wires
        ..writeln('  wire lcm_clr;')
        ..writeln('  assign lcm_clr = ${_verilog(clear, 'clear')};');
    }
    if (preset != null) {
      wires
        ..writeln('  wire lcm_pre;')
        ..writeln('  assign lcm_pre = ${_verilog(preset, 'preset')};');
    }
    String set(String qValue, String? qnValue) => qn == null
        ? '$q <= $qValue;'
        : '$q <= $qValue; $qn <= ${qnValue ?? '(~$qValue)'};';
    final b = StringBuffer();
    if (clear != null && preset != null) {
      final v1 = _clearPresetValue(storage.clearPresetVar1, q);
      final v2 = storage.clearPresetVar2 == null || qn == null
          ? null
          : _clearPresetValue(storage.clearPresetVar2, qn);
      b
        ..writeln("    if (lcm_clr === 1'b1 && lcm_pre === 1'b1) begin")
        ..writeln(
          '      ${set(v1, v2 ?? (qn == null ? null : _not(v1, q, qn)))}',
        )
        ..writeln(
          "    end else if (lcm_clr === 1'b1 && lcm_pre === 1'b0) begin",
        )
        ..writeln("      ${set("1'b0", "1'b1")}")
        ..writeln(
          "    end else if (lcm_pre === 1'b1 && lcm_clr === 1'b0) begin",
        )
        ..writeln("      ${set("1'b1", "1'b0")}")
        ..writeln(
          "    end else if (lcm_clr !== 1'b0 || lcm_pre !== 1'b0) begin",
        )
        ..writeln("      ${set("1'bx", "1'bx")}")
        ..write('    end else ');
    } else if (clear != null) {
      b
        ..writeln("    if (lcm_clr === 1'b1) begin")
        ..writeln("      ${set("1'b0", "1'b1")}")
        ..writeln("    end else if (lcm_clr !== 1'b0) begin")
        ..writeln("      ${set("1'bx", "1'bx")}")
        ..write('    end else ');
    } else {
      b
        ..writeln("    if (lcm_pre === 1'b1) begin")
        ..writeln("      ${set("1'b1", "1'b0")}")
        ..writeln("    end else if (lcm_pre !== 1'b0) begin")
        ..writeln("      ${set("1'bx", "1'bx")}")
        ..write('    end else ');
    }
    return (wires: wires.toString(), branches: b.toString());
  }

  /// IQN's value while both are active when only `clear_preset_var1` is
  /// given: the complement of IQ's, a held IQN when IQ holds.
  String _not(String v1, String q, String qn) {
    if (v1 == q) return qn;
    if (v1 == '(~$q)') return '(~$qn)';
    if (v1 == "1'bx") return "1'bx";
    return '(~$v1)';
  }

  /// The event list of a storage block: [names], and `lcm_kick`, which
  /// changes once after time zero so the block also evaluates the inputs'
  /// initial values (a reset held from time zero clears at once, as the
  /// Liberty's level-sensitive `clear` says).
  String _sensitivity(List<String> names) =>
      <String>[...names, 'lcm_kick'].join(' or ');

  String _flipFlop(LibertyStorage storage) {
    final names = storage.stateNames;
    if (names.isEmpty) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.functionUnparseable,
        'ff',
      );
    }
    final q = _id(names[0]);
    final qn = names.length > 1 ? _id(names[1]) : null;
    final next = storage.nextState;
    final clocked = storage.clockedOn;
    final b = StringBuffer()
      ..writeln('  reg $q;')
      ..writeln(qn == null ? '' : '  reg $qn;');
    final a = _async(storage, q, qn);
    b.write(a.wires);
    final hasClock = clocked != null && next != null;
    if (hasClock) {
      b
        ..writeln('  wire lcm_ck;')
        ..writeln('  assign lcm_ck = ${_verilog(clocked, 'clocked_on')};')
        ..writeln('  wire lcm_ns;')
        ..writeln('  assign lcm_ns = ${_verilog(next, 'next_state')};')
        ..writeln('  reg lcm_ck_q;');
    }
    String set(String v) => qn == null ? '$q <= $v;' : '$q <= $v; $qn <= ~$v;';
    final events = <String>[
      if (hasClock) 'lcm_ck',
      if (storage.clear != null) 'lcm_clr',
      if (storage.preset != null) 'lcm_pre',
    ];
    if (events.isEmpty) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.functionUnparseable,
        'ff',
      );
    }
    b
      ..writeln('  always @(${_sensitivity(events)}) begin')
      ..write(a.branches.isEmpty ? '    ' : a.branches);
    if (hasClock) {
      // A capture only on a 0 to 1 transition of the clock expression; a
      // transition through x or z may have been an edge, so the state goes
      // to x unless it already equals the next state. A change of clear or
      // preset alone (a release included) never captures.
      b
        ..writeln("if (lcm_ck_q === 1'b0 && lcm_ck === 1'b1) begin")
        ..writeln('      ${set('lcm_ns')}')
        ..writeln(
          '    end else if (lcm_ck_q !== lcm_ck && '
          "((lcm_ck_q === 1'b0 && lcm_ck !== 1'b1) || "
          "(lcm_ck_q !== 1'b1 && lcm_ck === 1'b1))) begin",
        )
        ..writeln("      if ($q !== lcm_ns) begin ${set("1'bx")} end")
        ..writeln('    end')
        ..writeln('    lcm_ck_q = lcm_ck;');
    } else {
      b.writeln('begin end');
    }
    b.writeln('  end');
    return b.toString();
  }

  String _latch(LibertyStorage storage) {
    final names = storage.stateNames;
    final enable = storage.enable;
    final data = storage.dataIn;
    if (names.isEmpty) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.functionUnparseable,
        'latch',
      );
    }
    final q = _id(names[0]);
    final qn = names.length > 1 ? _id(names[1]) : null;
    final b = StringBuffer()
      ..writeln('  reg $q;')
      ..writeln(qn == null ? '' : '  reg $qn;');
    final a = _async(storage, q, qn);
    b.write(a.wires);
    final hasEnable = enable != null && data != null;
    if (hasEnable) {
      b
        ..writeln('  wire lcm_en;')
        ..writeln('  assign lcm_en = ${_verilog(enable, 'enable')};')
        ..writeln('  wire lcm_d;')
        ..writeln('  assign lcm_d = ${_verilog(data, 'data_in')};');
    }
    String set(String v) => qn == null ? '$q <= $v;' : '$q <= $v; $qn <= ~$v;';
    final events = <String>[
      if (hasEnable) ...<String>['lcm_en', 'lcm_d'],
      if (storage.clear != null) 'lcm_clr',
      if (storage.preset != null) 'lcm_pre',
    ];
    if (events.isEmpty) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.functionUnparseable,
        'latch',
      );
    }
    b
      ..writeln('  always @(${_sensitivity(events)}) begin')
      ..write(a.branches.isEmpty ? '    ' : a.branches);
    if (hasEnable) {
      b
        ..writeln("if (lcm_en === 1'b1) begin")
        ..writeln('      ${set('lcm_d')}')
        ..writeln("    end else if (lcm_en !== 1'b0) begin")
        ..writeln("      if ($q !== lcm_d) begin ${set("1'bx")} end")
        ..writeln('    end');
    } else {
      b.writeln('begin end');
    }
    b.writeln('  end');
    return b.toString();
  }

  // ── state tables ────────────────────────────────────────────────────────

  _Table _parseTable(LibertyGroup group) {
    if (group.args.length != 2) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.functionUnparseable,
        'statetable',
      );
    }
    List<String> words(String s) =>
        s.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final inputs = words(group.args[0]);
    final nodes = words(group.args[1]);
    final text = group.attributes['table'];
    if (text == null || inputs.isEmpty || nodes.isEmpty) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.functionUnparseable,
        'statetable',
      );
    }
    for (final name in inputs) {
      final pin = cell.pin(name);
      if (pin == null && !nodes.contains(name)) {
        throw _Unmodellable(LibertyUnmodelledReason.functionUnparseable, name);
      }
    }
    final rows = <({List<String> ins, List<String> cur, List<String> next})>[];
    final flat = text.replaceAll(RegExp(r'\\\s*\n'), ' ').replaceAll(r'\', ' ');
    for (final raw in flat.split(',')) {
      if (raw.trim().isEmpty) continue;
      final parts = raw.split(':');
      if (parts.length != 3) {
        throw const _Unmodellable(
          LibertyUnmodelledReason.functionUnparseable,
          'statetable',
        );
      }
      final ins = words(parts[0]);
      final cur = words(parts[1]);
      final next = words(parts[2]);
      if (ins.length != inputs.length ||
          cur.length != nodes.length ||
          next.length != nodes.length) {
        throw const _Unmodellable(
          LibertyUnmodelledReason.functionUnparseable,
          'statetable',
        );
      }
      for (final s in <String>[...ins, ...cur]) {
        if (s == 'L' || s == 'H' || s == '-') continue;
        if (const <String>{'R', 'F', '~R', '~F', 'r', 'f'}.contains(s)) {
          throw _Unmodellable(LibertyUnmodelledReason.statetableEdge, s);
        }
        throw _Unmodellable(LibertyUnmodelledReason.functionUnparseable, s);
      }
      for (final s in next) {
        if (s == 'L' || s == 'H' || s == 'N' || s == '-') continue;
        if (s == 'X' || s == 'x') {
          throw _Unmodellable(LibertyUnmodelledReason.statetableEdge, s);
        }
        throw _Unmodellable(LibertyUnmodelledReason.functionUnparseable, s);
      }
      rows.add((ins: ins, cur: cur, next: next));
    }
    if (rows.isEmpty) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.functionUnparseable,
        'statetable',
      );
    }
    return _Table(inputs, nodes, rows, group.line);
  }

  String _tableBlock(_Table table) {
    final b = StringBuffer();
    for (final node in table.nodes) {
      b.writeln('  reg ${_id(node)};');
    }
    final inputs = <String>[for (final i in table.inputs) _refs[i] ?? _id(i)];
    b.writeln('  always @(${_sensitivity(inputs)}) begin');
    var first = true;
    for (final row in table.rows) {
      final terms = <String>[];
      for (var i = 0; i < row.ins.length; i++) {
        final s = row.ins[i];
        if (s == '-') continue;
        terms.add("${inputs[i]} === 1'b${s == 'H' ? 1 : 0}");
      }
      for (var i = 0; i < row.cur.length; i++) {
        final s = row.cur[i];
        if (s == '-') continue;
        terms.add("${_id(table.nodes[i])} === 1'b${s == 'H' ? 1 : 0}");
      }
      final condition = terms.isEmpty ? "1'b1" : terms.join(' && ');
      b.writeln('    ${first ? 'if' : 'end else if'} ($condition) begin');
      first = false;
      for (var i = 0; i < table.nodes.length; i++) {
        final node = _id(table.nodes[i]);
        final value = switch (row.next[i]) {
          'L' => "1'b0",
          'H' => "1'b1",
          'N' => node,
          _ => "1'bx",
        };
        b.writeln('      $node <= $value;');
      }
    }
    b.writeln('    end else begin');
    for (final node in table.nodes) {
      b.writeln("      ${_id(node)} <= 1'bx;");
    }
    b
      ..writeln('    end')
      ..writeln('  end');
    return b.toString();
  }

  /// Checks a clock gate's state table against its
  /// `clock_gating_integrated_cell` type, for every binary input and every
  /// current state: the gated clock the table and the output's
  /// `state_function` give must be the type's.
  void _crossCheck(List<_Table> tables, List<LibertyPin> signals) {
    final type = cell.attributes['clock_gating_integrated_cell'];
    if (type == null) return;
    final gate = _GateType.parse(type.trim());
    if (gate == null || tables.length != 1) {
      throw _Unmodellable(LibertyUnmodelledReason.statetableDisagrees, type);
    }
    final table = tables.single;
    bool flag(LibertyPin pin, String attribute) =>
        (pin.attributes[attribute] ?? '').trim().toLowerCase() == 'true';
    String? find(String attribute) {
      for (final pin in signals) {
        if (flag(pin, attribute)) return pin.name;
      }
      return null;
    }

    final clock = find('clock_gate_clock_pin');
    final enable = find('clock_gate_enable_pin');
    final testPin = find('clock_gate_test_pin');
    final outName = find('clock_gate_out_pin');
    if (clock == null || enable == null || outName == null) {
      throw const _Unmodellable(
        LibertyUnmodelledReason.statetableDisagrees,
        'clock_gate_pins',
      );
    }
    final outPin = cell.pin(outName)!;
    final outText =
        outPin.attributes['state_function'] ?? outPin.attributes['function'];
    if (outText == null) {
      throw _Unmodellable(LibertyUnmodelledReason.noFunction, outName);
    }
    final outExpr = _parse(outText, outName);
    // Every input the table or the output names.
    final vars = <String>[
      ...table.inputs,
      for (final v in outExpr.variables)
        if (!table.inputs.contains(v) && !table.nodes.contains(v)) v,
    ];
    // A flagged clock-gate pin the table and the output never read cannot be
    // checked against the type: the cell is reported, never a crash.
    for (final pin in <String?>[clock, enable, testPin]) {
      if (pin != null && !vars.contains(pin)) {
        throw _Unmodellable(LibertyUnmodelledReason.statetableDisagrees, pin);
      }
    }
    final nIn = vars.length;
    final nNodes = table.nodes.length;
    bool out(Map<String, bool> values) {
      final names = values.keys.toList();
      var assignment = 0;
      for (var i = 0; i < names.length; i++) {
        if (values[names[i]]!) assignment |= 1 << i;
      }
      return outExpr.evaluate(names, assignment);
    }

    for (var a = 0; a < (1 << nIn); a++) {
      final inputs = <String, bool>{
        for (var i = 0; i < nIn; i++) vars[i]: (a >> i) & 1 == 1,
      };
      for (var s = 0; s < (1 << nNodes); s++) {
        final cur = <bool>[for (var i = 0; i < nNodes; i++) (s >> i) & 1 == 1];
        final ck = inputs[clock]!;
        final en = inputs[enable]!;
        final te = testPin != null && inputs[testPin]!;
        // The latch's current value, read through the output at the clock's
        // active level, where the type's gated clock shows it.
        final probe = <String, bool>{
          ...inputs,
          clock: gate.posedge,
          ?testPin: false,
          for (var i = 0; i < nNodes; i++) table.nodes[i]: cur[i],
        };
        final shown = out(probe);
        final latched = gate.posedge ? shown : !shown;
        final transparent = gate.posedge ? !ck : ck;
        final control = en || (gate.pre && te);
        final nextLatch = transparent ? control : latched;
        final passed = nextLatch || (gate.post && te);
        final want = gate.posedge ? (ck && passed) : (ck || !passed);
        final row = table.match(
          <bool>[for (final i in table.inputs) inputs[i]!],
          cur,
        );
        if (row == null) {
          throw const _Unmodellable(
            LibertyUnmodelledReason.statetableDisagrees,
            'incomplete',
          );
        }
        final next = <bool>[
          for (var i = 0; i < nNodes; i++)
            switch (row.next[i]) {
              'L' => false,
              'H' => true,
              'N' => cur[i],
              _ => throw const _Unmodellable(
                LibertyUnmodelledReason.statetableDisagrees,
                'unspecified',
              ),
            },
        ];
        final got = out(<String, bool>{
          ...inputs,
          for (var i = 0; i < nNodes; i++) table.nodes[i]: next[i],
        });
        if (got != want) {
          throw _Unmodellable(
            LibertyUnmodelledReason.statetableDisagrees,
            type,
          );
        }
      }
    }
  }
}
