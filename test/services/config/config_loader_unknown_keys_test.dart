// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// A key the loader does not read is a warning naming the key, where it is,
// and a near miss when there is one. Without it a typo such as
// `include_dir:` (for `include_dirs:`) loaded cleanly and the test ran
// without its include path. Warnings only: an older file keeps loading.
//
// Expected messages are written out by hand from the format the loader
// documents (`<place>: unknown key <key>[; did you mean <known>?]`), never
// read back from the code under test.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/models/config_loader_error.dart';
import 'package:simcrux/services/config/config_loader.dart';
import 'package:simcrux/services/config/filelist_expander.dart';

const String _path = '/proj/simcrux.yaml';

List<ConfigLoaderError> _unknownKeyWarnings(String yaml, {String? path}) {
  final config = ConfigLoader().parse(yaml, path ?? _path);
  return <ConfigLoaderError>[
    for (final w in config.loadWarnings)
      if (w.code == kConfigUnknownKeyCode) w,
  ];
}

Future<String> Function(String) _reader(Map<String, String> files) {
  String key(String path) => p.normalize(p.absolute(path));
  final byPath = {for (final e in files.entries) key(e.key): e.value};
  return (path) async {
    final body = byPath[key(path)];
    if (body == null) throw StateError('no fake entry for `$path`');
    return body;
  };
}

void main() {
  group('unknown keys warn', () {
    test('a top-level bogus_key is a warning with its line and column', () {
      final warnings = _unknownKeyWarnings('''
version: "1"
bogus_key: 1
defaults:
  simulator: icarus
suites:
  s:
    tests:
      - name: t
        top: tb
''');
      expect(warnings, hasLength(1));
      final w = warnings.single;
      expect(w.message, 'top level: unknown key bogus_key');
      expect(w.severity, ConfigLoaderErrorSeverity.warning);
      expect(w.isFatal, isFalse);
      expect(w.path, _path);
      expect(w.line, 2);
      expect(w.column, 1);
    });

    test('a test-level include_dir suggests include_dirs', () {
      final warnings = _unknownKeyWarnings('''
version: "1"
defaults:
  simulator: icarus
suites:
  f:
    tests:
      - name: p
        top: tb
        include_dir: [rtl/include]
''');
      expect(warnings.map((w) => w.message), <String>[
        'suite f, test p: unknown key include_dir; did you mean include_dirs?',
      ]);
      expect(warnings.single.line, 9);
      expect(warnings.single.column, 9);
    });

    test('a waveform typo inside a test names the nested map', () {
      final warnings = _unknownKeyWarnings('''
version: "1"
defaults:
  simulator: icarus
suites:
  f:
    tests:
      - name: p
        top: tb
        waveform:
          captur: always
''');
      expect(warnings.map((w) => w.message), <String>[
        'suite f, test p, waveform: unknown key captur; did you mean capture?',
      ]);
      expect(warnings.single.line, 10);
    });

    test('each level is checked against its own keys', () {
      final warnings = _unknownKeyWarnings('''
version: "1"
defaults:
  simulator: icarus
  sources: [a.v]
  waveform:
    fromat: vcd
simulators:
  verilator:
    pth: /opt/verilator
    options:
      anything_goes: "1"
output:
  streming: true
suites:
  f:
    seeds: [1, 2]
    tests:
      - name: p
        top: tb
        defines:
          ANY_NAME: "1"
        parameters:
          ANY_PARAM: "8"
        sources:
          - path: a.v
            langauge: verilog
        pass_fail:
          type: string_match
          pass_string: PASS
          pass_pattern: PASS
        riscv:
          reference:
            modle: spike
''');
      expect(warnings.map((w) => w.message), <String>[
        'defaults: unknown key sources',
        'defaults.waveform: unknown key fromat; did you mean format?',
        'simulators.verilator: unknown key pth; did you mean path?',
        'output: unknown key streming; did you mean streaming?',
        'suite f: unknown key seeds',
        'suite f, test p, sources entry 1: unknown key langauge; did you mean language?',
        // `pass_pattern` is a `regex` key, not a `string_match` one.
        'suite f, test p, pass_fail: unknown key pass_pattern',
        'suite f, test p, riscv.reference: unknown key modle; did you mean model?',
      ]);
    });

    test('composite pass_fail children are checked by their own type', () {
      final warnings = _unknownKeyWarnings('''
version: "1"
defaults:
  simulator: icarus
suites:
  f:
    tests:
      - name: p
        top: tb
        pass_fail:
          type: composite
          all_of:
            - type: exit_code
            - type: regex
              pass_pattern: PASS
              fail_patern: FAIL
''');
      expect(warnings.map((w) => w.message), <String>[
        'suite f, test p, pass_fail.all_of entry 2: unknown key fail_patern; did you mean fail_pattern?',
      ]);
    });

    test('no suggestion when nothing is near', () {
      final warnings = _unknownKeyWarnings('''
version: "1"
defaults:
  simulator: icarus
suites:
  f:
    tests:
      - name: p
        top: tb
        unknown_test_key: x
        foo: 1
''');
      expect(warnings.map((w) => w.message), <String>[
        'suite f, test p: unknown key unknown_test_key',
        // Two edits from `top`, but a three-letter key two edits away from
        // another is not a near miss.
        'suite f, test p: unknown key foo',
      ]);
    });

    test('a key that differs only in case is suggested', () {
      final warnings = _unknownKeyWarnings('''
version: "1"
defaults:
  simulator: icarus
suites:
  f:
    Description: x
    tests:
      - name: p
        top: tb
''');
      expect(warnings.map((w) => w.message), <String>[
        'suite f: unknown key Description; did you mean description?',
      ]);
    });

    test('blocks that already refuse unknown keys are not warned twice', () {
      expect(
        () => ConfigLoader().parse('''
version: "1"
defaults:
  simulator: sby
  formal:
    sby_fiel: a.sby
suites:
  f:
    tests:
      - name: p
        top: tb
''', _path),
        throwsA(isA<ConfigLoaderException>()),
      );
    });

    test('the warning does not stop the load', () {
      final config = ConfigLoader().parse('''
version: "1"
defaults:
  simulator: icarus
suites:
  f:
    tests:
      - name: p
        top: tb
        include_dir: [rtl/include]
''', _path);
      expect(config.suites.single.tests.single.id, 'f/p');
    });

    test('an included file warns with its own path', () async {
      final files = <String, String>{
        '/proj/simcrux.yaml': '''
version: "1"
includes:
  - blocks/more.yaml
defaults:
  simulator: icarus
suites:
  root:
    tests:
      - name: a
        top: tb
''',
        '/proj/blocks/more.yaml': '''
version: "1"
suites:
  more:
    tests:
      - name: b
        top: tb
        timout: 5s
''',
      };
      final loader = ConfigLoader(
        readFile: _reader(files),
        filelistExpander: FilelistExpander(readFile: _reader(files)),
      );
      final config = await loader.load('/proj/simcrux.yaml');
      final warnings = <ConfigLoaderError>[
        for (final w in config.loadWarnings)
          if (w.code == kConfigUnknownKeyCode) w,
      ];
      expect(warnings.map((w) => w.message), <String>[
        'suite more, test b: unknown key timout; did you mean timeout?',
      ]);
      expect(
        warnings.single.path,
        p.normalize(p.absolute('/proj/blocks/more.yaml')),
      );
      expect(warnings.single.line, 7);
    });
  });

  test('every key a reader reads is known at its level', () {
    // Written from the section readers (config_loader*.dart), key for key:
    // a key missing from the loader's tables would warn on a valid file.
    // `formal:` and `flow:` refuse unknown keys themselves and are not here.
    const everyKey = '''
version: "1"
project_id: kitchen-sink
includes: []
defaults:
  simulator: icarus
  timeout: 30s
  waveform: {capture: always, format: vcd}
  signals_of_interest: [tb.clk]
  pass_fail: {type: exit_code}
  formal: {sby_file: a.sby}
  riscv:
    isa: rv32i
    mode: demo
    demo_case: c
    demo_signatures: sigs
    test: t.S
    extension: I
    extensions: [I]
    reference: {model: spike, path: /opt/spike, args: [-l]}
    arch_test: {suite_path: suite, revision: "3.9"}
    toolchain: {prefix: riscv32-unknown-elf-, path: /opt/rv}
    target: {command: [run], plugin_path: plugin}
    compile:
      command: [gcc]
      extra_args: [-O2]
      link_script: link.ld
      include_dirs: [inc]
    riscof: {command: [riscof], binary: python3}
    signature: {dut: dut.sig, reference: ref.sig, word_size: 4}
    formal:
      checks_dir: checks
      sby_binary: sby
      command: [sby]
      demo_outputs: out
      check: insn_add_ch0
      sby_file: a.sby
      task: t
      group: g
simulators:
  icarus:
    source: custom
    path: /opt/iverilog
    env: {A: "1"}
    options: {x: "1"}
output: {streaming: true, results_path: r.ndjson, summary_path: s.json}
flow: {entries: []}
suites:
  s:
    description: d
    simulator: icarus
    timeout: 10s
    waveform: {capture: never, format: fst}
    signals_of_interest: [tb.clk]
    pass_fail: {type: string_match, pass_string: PASS, fail_string: FAIL}
    riscv: {isa: rv32i}
    formal: {task: t2}
    sources: [a.v, {path: b.v, language: verilog}]
    include_dirs: [inc]
    defines: {A: "1"}
    resources: [board]
    tests:
      - name: t
        top: tb
        simulator: icarus
        timeout: 5s
        waveform: {capture: on_failure}
        signals_of_interest: [tb.clk, 'tb.dut.*']
        pass_fail:
          type: composite
          all_of:
            - {type: regex, pass_pattern: PASS, fail_pattern: FAIL}
            - type: uvm_report
              fatal_threshold: 1
              error_threshold: 1
              warning_threshold: 3
            - {type: golden_compare, profile: generic, dut: d, reference: r}
          any_of:
            - {type: cocotb, allow_no_tests: true}
            - {type: use, name: lib}
        riscv: {extension: M}
        formal: {mode: demo}
        sources: [c.v]
        include_dirs: [inc2]
        defines: {B: "2"}
        parameters: {W: "8"}
        seed: 3
        resources: [board]
      - name: u
        top: tb
        seeds: [1, 2]
''';
    expect(ConfigLoader.unknownKeyWarnings(everyKey, _path), isEmpty);
  });

  group('every committed project file', () {
    // The files that carry an unknown key on purpose, and the one warning
    // each must give. Anything else committed must give none: a warning on
    // a valid file is a wrong answer.
    const deliberate = <String, String>{
      'spec/fixtures/unknown_key/simcrux.yaml':
          'suite smoke, test a: unknown key include_dir; did you mean '
          'include_dirs?',
    };

    final files = <File>[
      for (final root in const <String>[
        'spec',
        'test/fixtures',
        'examples',
        'verification',
      ])
        if (Directory(root).existsSync())
          for (final e in Directory(root).listSync(recursive: true))
            if (e is File && p.basename(e.path) == 'simcrux.yaml') e,
    ]..sort((a, b) => a.path.compareTo(b.path));

    test('the scan finds the committed files', () {
      // The examples and the spec fixtures are in the tree today; an empty
      // scan would make the test below pass on nothing.
      expect(files.length, greaterThanOrEqualTo(20));
    });

    for (final file in files) {
      final rel = p.posix.joinAll(p.split(p.relative(file.path)));
      test(rel, () {
        final found = ConfigLoader.unknownKeyWarnings(
          file.readAsStringSync(),
          file.absolute.path,
        ).map((w) => w.message).toList();
        expect(found, <String>[?deliberate[rel]]);
      });
    }
  });
}
