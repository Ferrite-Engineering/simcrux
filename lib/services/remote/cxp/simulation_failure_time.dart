// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_cxp/crux_cxp.dart';
import 'package:simcrux/domain/models/formal_result_summary.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/services/simulator/riscv_result_kind.dart';

/// The metric a simulator driver writes when it knows the simulation time a
/// test failed at: a CXP time with a unit (CXP §9.3.3), such as `220ns` or
/// `1.5us`. It wins over the time [simulationFailureTimeFor] would read from
/// the failure message.
const String kSimFailureTimeMetric = 'sim.failure_time';

/// A number and a unit. The unit is required: a bare number would be ticks
/// of a timescale nobody named, and CXP §9.3.3 never guesses a unit.
const String _time = r'([0-9]+(?:\.[0-9]+)?)\s*(fs|ps|ns|us|µs|μs|ms|s)';

/// Ends the unit: `3 steps` is not 3 seconds.
const String _end = '(?![A-Za-z0-9_])';

/// A time a failure message names as a point in time: after `at`, `@`,
/// `time` (with or without `=` or `:`), or `t=` / `t:`. The words in either
/// case (`At`, `Time:`); the unit only as CXP §9.3.3 spells it.
final RegExp _anchoredTime = RegExp(
  r'(?:(?<![A-Za-z0-9_])[Aa][Tt]\s+|@\s*'
  r'|(?<![A-Za-z0-9_])[Tt][Ii][Mm][Ee]\s*[=:]?\s*'
  r'|(?<![A-Za-z0-9_])[Tt]\s*[=:]\s*)'
  '$_time$_end',
);

/// A `$display` `%t` timestamp at the start of a line, the way
/// `$timeformat` prints it: `220 ns: ERROR ...` or `[220 ns] ERROR ...`.
final RegExp _leadingTimestamp = RegExp(
  r'^\s*(?:\[\s*'
  '$_time$_end'
  r'\s*\]|'
  '$_time$_end'
  r'\s*:)',
  multiLine: true,
);

/// The point in simulation time the simulation row [result] failed at, for
/// the `time` field (CXP §9.3.3) of its "Open in WaveCrux" hand-off, or null
/// when it cannot state one.
///
/// In order:
///
/// 1. The [kSimFailureTimeMetric] metric, when it is a time with a unit. A
///    tick count, or a value outside the grammar, is passed over.
/// 2. The failure message, when it names exactly one point in time with an
///    explicit unit (`fs`, `ps`, `ns`, `us`, `µs`, `ms`, `s`): after `at`,
///    `@`, `time` or `t=` (`trap at 220 ns`, `@ 220ns`, `time=220ns`), or as
///    a `%t` timestamp opening a line (`220 ns: ERROR`, `[220000 ps] ...`).
///    The same instant named twice is one time.
///
/// Null, never an approximation (CXP §9.9's "absence beats approximation"):
/// for a message with no such time, a bare number (`at 220`), two different
/// times, a duration (`timeout after 5 ms`), a unit in another case, or a
/// value the grammar cannot carry. Null as well for a formal row, whose
/// landing is its stream coordinate (`formalStreamCoordinateFor`), never a
/// time read from text.
CxpTime? simulationFailureTimeFor(TestResult result) {
  if (RiscvResultKind.isFormalPropertyRow(result)) return null;
  if (FormalResultSummary.fromMetrics(result.metrics) != null) return null;
  final declared = result.metrics[kSimFailureTimeMetric];
  if (declared != null) {
    final time = CxpTime.tryParse(declared);
    if (time != null && !time.isTicks) return time;
  }
  final message = result.failureMessage;
  if (message == null || message.isEmpty) return null;
  final found = <CxpTime>{};
  for (final match in _anchoredTime.allMatches(message)) {
    final time = _timeOf(match.group(1)!, match.group(2)!);
    if (time == null) return null;
    found.add(time);
  }
  for (final match in _leadingTimestamp.allMatches(message)) {
    final number = match.group(1) ?? match.group(3)!;
    final unit = match.group(2) ?? match.group(4)!;
    final time = _timeOf(number, unit);
    if (time == null) return null;
    found.add(time);
  }
  return found.length == 1 ? found.single : null;
}

/// [number] in [unit] as a CXP time, or null when the grammar cannot carry
/// it (more than 24 digits either side of the point).
CxpTime? _timeOf(String number, String unit) =>
    CxpTime.tryParse('$number$unit');
