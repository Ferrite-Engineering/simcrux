// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/features/remote/services/cross_probe_selection.dart';

/// SimCrux originates no time (CXP §9.3.3): a test row is not at a point in
/// simulation time, and SimCrux forwards no selection it received. A peer
/// that got a time from a SimCrux cross-probe would move its cursor to a
/// time nobody chose.
void main() {
  final row = DashboardRow(
    suiteName: 'cpu',
    testName: 'alu_add',
    simulatorId: 'verilator',
    result: TestResult(
      testId: 'cpu/alu_add',
      runId: 'r',
      status: TestStatus.fail,
      startedAt: DateTime.utc(2026, 10),
      finishedAt: DateTime.utc(2026, 10),
      waveformPath: '/work/alu_add.vcd',
    ),
  );

  test('a test row with a waveform sends no time', () {
    expect(crossProbeSelectionForRow(row, designId: 'd').time, isNull);
  });
}
