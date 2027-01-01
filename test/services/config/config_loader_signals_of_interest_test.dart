// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_license/crux_license.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/models/config_loader_error.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/services/config/config_loader.dart';
import 'package:simcrux/services/config/filelist_expander.dart';

// `signals_of_interest:` names the signals "Open in WaveCrux" puts on the
// canvas for a test. It is inherited like `waveform:`: include file, then
// `defaults:`, then the suite, then the test, the nearest one winning whole
// (lists are not merged).

Future<String> Function(String) _reader(Map<String, String> files) {
  String key(String path) => p.normalize(p.absolute(path));
  final byPath = {for (final e in files.entries) key(e.key): e.value};
  return (path) async {
    final body = byPath[key(path)];
    if (body == null) throw StateError('no fake entry for `$path`');
    return body;
  };
}

ConfigLoaderException _expectFailure(void Function() body) {
  try {
    body();
    fail('Expected ConfigLoaderException');
  } on ConfigLoaderException catch (e) {
    return e;
  }
}

TestSpec _test(Iterable<TestSpec> tests, String name) =>
    tests.singleWhere((t) => t.name == name);

void main() {
  final loader = ConfigLoader();

  group('signals_of_interest inheritance', () {
    test('a project without the key gives every test an empty list', () {
      final config = loader.parse('''
version: "1"
defaults:
  simulator: icarus
suites:
  cpu:
    tests:
      - name: alu
        top: tb
''', '/p.yaml');
      expect(config.suites.single.tests.single.signalsOfInterest, isEmpty);
      expect(config.loadWarnings, isEmpty);
    });

    test('defaults, suite and test levels: the nearest list wins whole, '
        'in the order written', () {
      final config = loader.parse('''
version: "1"
defaults:
  simulator: icarus
  signals_of_interest: [tb.clk, tb.rst_n]
suites:
  plain:
    tests:
      - name: from_defaults
        top: tb
  cpu:
    signals_of_interest:
      - tb.dut.pc
      - tb.dut.insn
    tests:
      - name: from_suite
        top: tb
      - name: own
        top: tb
        signals_of_interest:
          - tb.dut.trap
          - "tb.dut.reg_*"
          - tb.clk
''', '/p.yaml');
      final all = config.suites.expand((s) => s.tests).toList();
      expect(_test(all, 'from_defaults').signalsOfInterest, <String>[
        'tb.clk',
        'tb.rst_n',
      ]);
      expect(_test(all, 'from_suite').signalsOfInterest, <String>[
        'tb.dut.pc',
        'tb.dut.insn',
      ]);
      expect(_test(all, 'own').signalsOfInterest, <String>[
        'tb.dut.trap',
        'tb.dut.reg_*',
        'tb.clk',
      ]);
      expect(config.loadWarnings, isEmpty);
    });

    test('a swept test keeps its list on every instance', () {
      // Sweeps expand only where parameterization is unlocked, as on Pro.
      final config = ConfigLoader(licenseTier: LicenseTier.pro).parse('''
version: "1"
defaults:
  simulator: icarus
suites:
  cpu:
    tests:
      - name: alu
        top: tb
        seeds: [1, 2]
        signals_of_interest: [tb.result]
''', '/p.yaml');
      final tests = config.suites.single.tests;
      expect(tests, hasLength(2));
      for (final t in tests) {
        expect(t.signalsOfInterest, <String>['tb.result']);
      }
    });

    test('an included file inherits the including file defaults', () async {
      final files = {
        '/proj/simcrux.yaml': '''
version: "1"
includes:
  - blocks/uart.yaml
defaults:
  simulator: icarus
  signals_of_interest: [tb.tx, tb.rx]
suites:
  top:
    tests:
      - name: smoke
        top: tb
''',
        '/proj/blocks/uart.yaml': '''
version: "1"
suites:
  uart:
    tests:
      - name: loopback
        top: tb
''',
      };
      final config = await ConfigLoader(
        readFile: _reader(files),
        filelistExpander: FilelistExpander(readFile: _reader(files)),
      ).load('/proj/simcrux.yaml');
      final all = config.suites.expand((s) => s.tests).toList();
      expect(_test(all, 'loopback').signalsOfInterest, <String>[
        'tb.tx',
        'tb.rx',
      ]);
      expect(_test(all, 'smoke').signalsOfInterest, <String>['tb.tx', 'tb.rx']);
    });

    test('an included file with its own defaults keeps its own', () async {
      final files = {
        '/proj/simcrux.yaml': '''
version: "1"
includes:
  - blocks/spi.yaml
defaults:
  simulator: icarus
  signals_of_interest: [tb.clk]
suites:
  top:
    tests:
      - name: smoke
        top: tb
''',
        '/proj/blocks/spi.yaml': '''
version: "1"
defaults:
  signals_of_interest: [tb.sclk, tb.mosi]
suites:
  spi:
    tests:
      - name: xfer
        top: tb
''',
      };
      final config = await ConfigLoader(
        readFile: _reader(files),
        filelistExpander: FilelistExpander(readFile: _reader(files)),
      ).load('/proj/simcrux.yaml');
      final all = config.suites.expand((s) => s.tests).toList();
      expect(_test(all, 'xfer').signalsOfInterest, <String>[
        'tb.sclk',
        'tb.mosi',
      ]);
      expect(_test(all, 'smoke').signalsOfInterest, <String>['tb.clk']);
    });
  });

  group('signals_of_interest validation', () {
    String yamlWithTestKey(String value) =>
        '''
version: "1"
defaults:
  simulator: icarus
suites:
  cpu:
    tests:
      - name: alu
        top: tb
        signals_of_interest: $value
''';

    test('a scalar instead of a list is refused, naming the key and the '
        'test, at its line', () {
      final e = _expectFailure(
        () => loader.parse(yamlWithTestKey('tb.clk'), '/p.yaml'),
      );
      final error = e.errors.single;
      expect(error.message, contains('`signals_of_interest`'));
      expect(error.message, contains('test `cpu/alu`'));
      expect(error.message, contains('must be a list'));
      expect(error.path, '/p.yaml');
      expect(error.line, 9);
    });

    test('an empty list is refused', () {
      final e = _expectFailure(
        () => loader.parse(yamlWithTestKey('[]'), '/p.yaml'),
      );
      expect(e.errors.single.message, contains('at least one'));
      expect(e.errors.single.message, contains('test `cpu/alu`'));
    });

    test('an empty or non-string entry is refused at the entry', () {
      final e = _expectFailure(
        () => loader.parse('''
version: "1"
defaults:
  simulator: icarus
suites:
  cpu:
    tests:
      - name: alu
        top: tb
        signals_of_interest:
          - tb.clk
          - ""
          - 42
''', '/p.yaml'),
      );
      expect(e.errors, hasLength(2));
      expect(e.errors[0].message, contains('entry 2'));
      expect(e.errors[0].message, contains('non-empty string'));
      expect(e.errors[0].line, 11);
      expect(e.errors[1].message, contains('entry 3'));
      expect(e.errors[1].line, 12);
      for (final error in e.errors) {
        expect(error.message, contains('`signals_of_interest`'));
        expect(error.message, contains('test `cpu/alu`'));
      }
    });

    test('a name listed twice is refused at the second one', () {
      final e = _expectFailure(
        () => loader.parse('''
version: "1"
defaults:
  simulator: icarus
suites:
  cpu:
    tests:
      - name: alu
        top: tb
        signals_of_interest:
          - tb.clk
          - tb.pc
          - tb.clk
''', '/p.yaml'),
      );
      final error = e.errors.single;
      expect(error.message, contains('`tb.clk`'));
      expect(error.message, contains('more than once'));
      expect(error.message, contains('test `cpu/alu`'));
      expect(error.line, 12);
    });

    test('a suite-level error names the suite', () {
      final e = _expectFailure(
        () => loader.parse('''
version: "1"
defaults:
  simulator: icarus
suites:
  cpu:
    signals_of_interest: {clk: 1}
    tests:
      - name: alu
        top: tb
''', '/p.yaml'),
      );
      final error = e.errors.single;
      expect(error.message, contains('`signals_of_interest`'));
      expect(error.message, contains('suite `cpu`'));
      expect(error.line, 6);
    });

    test('a defaults-level error names defaults', () {
      final e = _expectFailure(
        () => loader.parse('''
version: "1"
defaults:
  simulator: icarus
  signals_of_interest: [tb.a, tb.a]
suites:
  cpu:
    tests:
      - name: alu
        top: tb
''', '/p.yaml'),
      );
      final error = e.errors.single;
      expect(error.message, contains('`defaults.signals_of_interest`'));
      expect(error.line, 4);
    });

    test('an error in an included file names that file', () async {
      final files = {
        '/proj/simcrux.yaml': '''
version: "1"
includes:
  - blocks/spi.yaml
defaults:
  simulator: icarus
suites:
  top:
    tests:
      - name: smoke
        top: tb
''',
        '/proj/blocks/spi.yaml': '''
version: "1"
defaults:
  signals_of_interest: ""
suites:
  spi:
    tests:
      - name: xfer
        top: tb
''',
      };
      try {
        await ConfigLoader(
          readFile: _reader(files),
          filelistExpander: FilelistExpander(readFile: _reader(files)),
        ).load('/proj/simcrux.yaml');
        fail('Expected ConfigLoaderException');
      } on ConfigLoaderException catch (e) {
        final error = e.errors.single;
        expect(error.path, p.normalize(p.absolute('/proj/blocks/spi.yaml')));
        expect(error.message, contains('`defaults.signals_of_interest`'));
      }
    });
  });

  group('TestSpec carries signalsOfInterest', () {
    TestSpec spec({List<String>? signals}) => TestSpec(
      id: 's/t',
      name: 't',
      suiteName: 's',
      simulatorId: 'icarus',
      top: 'tb',
      signalsOfInterest: signals,
    );

    test('equality and hash see the list and its order', () {
      expect(spec(signals: ['a', 'b']), spec(signals: ['a', 'b']));
      expect(
        spec(signals: ['a', 'b']).hashCode,
        spec(signals: ['a', 'b']).hashCode,
      );
      expect(spec(signals: ['a', 'b']), isNot(spec(signals: ['b', 'a'])));
      expect(spec(signals: ['a']), isNot(spec()));
    });

    test('copyWith keeps it unless replaced', () {
      final original = spec(signals: ['tb.pc']);
      expect(original.copyWith(seed: 3).signalsOfInterest, ['tb.pc']);
      expect(
        original.copyWith(signalsOfInterest: ['tb.x']).signalsOfInterest,
        ['tb.x'],
      );
    });

    test('the list cannot be changed after construction', () {
      expect(
        () => spec(signals: ['a']).signalsOfInterest.add('b'),
        throwsUnsupportedError,
      );
    });
  });
}
