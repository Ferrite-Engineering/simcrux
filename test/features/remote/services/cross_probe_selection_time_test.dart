// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/features/remote/services/cross_probe_selection.dart';
import 'package:simcrux/services/simulator/riscv_formal_driver.dart';

/// A test row carries a time (CXP §9.3.3) only when it can state one: a
/// simulation row whose failure names exactly one time with a unit. Every
/// other row sends none, so a peer never moves its cursor to a time nobody
/// chose. 220 ns is read off the messages below by hand.
void main() {
  DashboardRow row({
    String? message,
    String? waveform = '/work/alu_add.vcd',
    Map<String, String> metrics = const <String, String>{},
  }) => DashboardRow(
    suiteName: 'cpu',
    testName: 'alu_add',
    simulatorId: 'verilator',
    result: TestResult(
      testId: 'cpu/alu_add',
      runId: 'r',
      status: TestStatus.fail,
      startedAt: DateTime.utc(2026, 10),
      finishedAt: DateTime.utc(2026, 10),
      waveformPath: waveform,
      failureMessage: message,
      metrics: metrics,
    ),
  );

  test('a test row whose failure names no time sends no time', () {
    expect(crossProbeSelectionForRow(row(), designId: 'd').time, isNull);
    expect(
      crossProbeSelectionForRow(
        row(message: 'expected 0x42, got 0x41'),
        designId: 'd',
      ).time,
      isNull,
    );
  });

  test('a simulation row whose failure names a time sends it', () {
    final selection = crossProbeSelectionForRow(
      row(message: 'TEST FAILED: trap at 220 ns: illegal instruction'),
      designId: 'd',
    );
    expect(selection.time?.toJson(), '220ns');
    expect(selection.coordinate, isNull);
  });

  test(
    'a row with no waveform sends no time: there is no trace to land in',
    () {
      expect(
        crossProbeSelectionForRow(
          row(message: 'trap at 220 ns', waveform: null),
        ).time,
        isNull,
      );
    },
  );

  test('a formal row sends its coordinate and no time', () {
    final selection = crossProbeSelectionForRow(
      row(
        message: 'assertion failed at 220 ns',
        metrics: const <String, String>{
          RiscvFormalDriver.kMetricVerdict: 'FAIL',
          RiscvFormalDriver.kMetricCheck: 'insn_sub_ch0',
          RiscvFormalDriver.kMetricChannel: 'ch0',
          RiscvFormalDriver.kMetricDepthReached: '7',
        },
      ),
    );
    expect(selection.time, isNull);
    expect(selection.coordinate?.sequenceIndex, 7);
  });
}
