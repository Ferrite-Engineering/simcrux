// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/formal_result_summary.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/services/remote/cxp/simulation_failure_time.dart';
import 'package:simcrux/services/simulator/riscv_formal_driver.dart';

// The time a simulation row's "Open in WaveCrux" asks the cursor to land at
// (CXP §9.3.3). Every expected value is read off the message text by hand and
// written in the largest unit that keeps it whole, the form CXP §9.3.3 asks
// a sender to write; none comes from the code under test.
//
// MUTATION (by hand, recorded in the commit): make the unit optional in the
// helper's number pattern, so a bare number is read as a tick count, and the
// "a number without a unit" cases fail.

TestResult _row({
  String? message,
  Map<String, String> metrics = const <String, String>{},
}) => TestResult(
  testId: 'picorv32/trap',
  runId: 'r',
  status: TestStatus.fail,
  startedAt: DateTime.utc(2026, 12),
  finishedAt: DateTime.utc(2026, 12),
  waveformPath: '/work/testbench.vcd',
  failureMessage: message,
  metrics: metrics,
);

String? _time(String? message, [Map<String, String>? metrics]) =>
    simulationFailureTimeFor(
      _row(message: message, metrics: metrics ?? const <String, String>{}),
    )?.toJson();

void main() {
  test("the issue's PicoRV32 line lands at 220 ns", () {
    expect(
      _time(
        'TEST FAILED: trap at 220 ns: illegal instruction 0x0ff0000f '
        'at pc 0x00000004',
      ),
      '220ns',
    );
  });

  group('the forms a failure message names a time in', () {
    const cases = <String, String>{
      'ERROR at 220ns': '220ns',
      'mismatch @ 220ns': '220ns',
      'mismatch @220 ns': '220ns',
      'assertion failed, time 220 ns': '220ns',
      'assertion failed (time=220ns)': '220ns',
      'simulation time: 220 ns, bus not idle': '220ns',
      'X on the bus, t=220ns': '220ns',
      'X on the bus, t = 220 ns': '220ns',
      'error at time 220 ns': '220ns',
      'At 220 ns the bus was X': '220ns',
      'Time: 220 ns': '220ns',
    };
    cases.forEach((message, expected) {
      test(message, () => expect(_time(message), expected));
    });
  });

  group('every unit of CXP §9.3.3', () {
    const cases = <String, String>{
      'trap at 5 fs': '5fs',
      'trap at 7 ps': '7ps',
      'trap at 9 ns': '9ns',
      'trap at 3 us': '3us',
      // U+00B5 MICRO SIGN and U+03BC GREEK SMALL LETTER MU both mean us.
      'trap at 3 µs': '3us',
      'trap at 3 μs': '3us',
      'trap at 4 ms': '4ms',
      'trap at 2 s': '2s',
      // A fraction is kept exact: 1.5 us is 1500 ns.
      'trap at 1.5 us': '1500ns',
    };
    cases.forEach((message, expected) {
      test(message, () => expect(_time(message), expected));
    });
  });

  group(r'a $display %t timestamp at the start of a line', () {
    const cases = <String, String>{
      // `$timeformat(-9, 0, " ns", 20)` pads the time on the left.
      '                 220 ns: ERROR expected 0x42, got 0x41': '220ns',
      // `$timeformat(-9, 3, " ns", 0)`.
      '220.000 ns: FAIL': '220ns',
      // 220000 ps is 220 ns.
      '[220000 ps] ERROR: expected 0x42': '220ns',
      'Assertion failed\n  1500 ps: data mismatch': '1500ps',
    };
    cases.forEach((message, expected) {
      test(message.replaceAll('\n', r'\n'), () {
        expect(_time(message), expected);
      });
    });
  });

  test('the same instant named twice is one time', () {
    // 0.22 us is 220 ns.
    expect(_time('trap at 220 ns (t=0.22us)'), '220ns');
  });

  group('no time, never an approximate one', () {
    const cases = <String>[
      // A number without a unit: ticks of a timescale nobody named.
      'ERROR at 220',
      'mismatch @ 220',
      'time=220',
      'X on the bus, t=220',
      '220: ERROR',
      // Two different times.
      'first error at 100 ns, second at 220 ns',
      '[100 ns] retry\n[220 ns] ERROR',
      // A duration, not a point in time.
      'timeout after 5 ms',
      'clock period 10 ns violated',
      'runtime 220 ns',
      // No time at all.
      'expected 0x42, got 0x41 at tb.sv:128',
      'illegal instruction at pc 0x00000004',
      // A unit in another case is not a unit (CXP §9.3.3).
      'trap at 220 NS',
      // A unit that is the start of a word.
      'trap at 3 steps',
      'trap at 10 sim cycles',
      // "at" inside another word.
      'that 5 s was long',
      // More digits than the CXP grammar carries.
      'trap at 1234567890123456789012345 ns',
      '',
    ];
    for (final message in cases) {
      test(message.isEmpty ? '(empty)' : message.replaceAll('\n', r'\n'), () {
        expect(_time(message), isNull);
      });
    }
    test('no message', () => expect(_time(null), isNull));
  });

  group('the sim.failure_time metric', () {
    test('wins over the message', () {
      expect(
        _time('trap at 100 ns', <String, String>{
          kSimFailureTimeMetric: '220ns',
        }),
        '220ns',
      );
    });

    test('stands alone when there is no message', () {
      expect(
        _time(null, <String, String>{kSimFailureTimeMetric: '1.5us'}),
        '1500ns',
      );
    });

    test('a tick count is not a time with a unit: the message decides', () {
      expect(
        _time('trap at 100 ns', <String, String>{kSimFailureTimeMetric: '220'}),
        '100ns',
      );
      expect(
        _time(null, <String, String>{kSimFailureTimeMetric: '220'}),
        isNull,
      );
    });

    test('a value outside the grammar: the message decides', () {
      expect(
        _time('trap at 100 ns', <String, String>{
          kSimFailureTimeMetric: '220 ns',
        }),
        '100ns',
      );
    });
  });

  group('a formal row states no time; its coordinate is its landing', () {
    test('an sby row', () {
      expect(
        _time('trap at 220 ns', <String, String>{
          FormalResultSummary.kVerdictKey: 'FAIL',
        }),
        isNull,
      );
    });

    test('a riscv-formal row', () {
      expect(
        _time('trap at 220 ns', <String, String>{
          RiscvFormalDriver.kMetricVerdict: 'FAIL',
          kSimFailureTimeMetric: '220ns',
        }),
        isNull,
      );
    });
  });
}
