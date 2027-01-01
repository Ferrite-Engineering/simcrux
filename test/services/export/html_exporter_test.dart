// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_run.dart';
import 'package:simcrux/services/export/html_exporter.dart';

void main() {
  test(
    'HtmlExporter emits a self-contained HTML document with embedded data',
    () {
      const exporter = HtmlExporter();
      final html = exporter.encode(
        run: TestRun(
          id: 'r1',
          startedAt: DateTime.utc(2026, 5, 23, 17),
          finishedAt: DateTime.utc(2026, 5, 23, 17, 0, 42),
          testIds: const ['axi/burst'],
        ),
        rows: [
          DashboardRow(
            result: TestResult(
              testId: 'axi/burst',
              runId: 'r1',
              status: TestStatus.pass,
              startedAt: DateTime.utc(2026, 5, 23, 17),
              finishedAt: DateTime.utc(2026, 5, 23, 17, 0, 1),
              exitCode: 0,
            ),
            suiteName: 'axi',
            simulatorId: 'verilator',
            testName: 'burst',
          ),
        ],
        configPath: '/p/simcrux.yaml',
      );
      expect(html, startsWith('<!DOCTYPE html>'));
      expect(html, contains('SimCrux regression'));
      expect(html, contains('id="data"'));
      expect(html, contains('"id":"axi/burst"'));
      expect(html, contains('"status":"pass"'));
      expect(html, contains('chip status-pass'));
      // No external CDN / framework references.
      expect(html, isNot(contains('http://')));
      expect(html, isNot(contains('https://')));
    },
  );

  test('a </script> in a row cannot end the embedded data block', () {
    // A failure message is a line quoted from the simulator's own output,
    // so it can hold anything, including the tag that closes a script.
    const hostile = '</script><script>window.x=1</script>';
    final html = const HtmlExporter().encode(
      run: TestRun(
        id: 'r1',
        startedAt: DateTime.utc(2026, 5, 23, 17),
        testIds: const ['axi/burst'],
      ),
      rows: [
        DashboardRow(
          result: TestResult(
            testId: 'axi/burst',
            runId: 'r1',
            status: TestStatus.fail,
            startedAt: DateTime.utc(2026, 5, 23, 17),
            finishedAt: DateTime.utc(2026, 5, 23, 17, 0, 1),
            exitCode: 1,
            failureMessage: hostile,
          ),
          suiteName: 'axi</script>',
          simulatorId: 'verilator',
          testName: 'burst',
        ),
      ],
      configPath: '/p/</script>/simcrux.yaml',
    );

    const open = '<script id="data" type="application/json">';
    final start = html.indexOf(open);
    expect(start, isNonNegative);
    // Everything from the data block to the dashboard's own script, which
    // follows it.
    final dashboardScript = html.indexOf('<script>\n(function()', start);
    expect(dashboardScript, greaterThan(start));
    final region = html.substring(start, dashboardScript);
    expect(
      '</script>'.allMatches(region),
      hasLength(1),
      reason: 'the data block must close exactly once, at its own end',
    );

    // The browser reads the block's text up to the first </script>; that
    // text must decode back to the exact row values.
    final text = html.substring(
      start + open.length,
      html.indexOf('</script>', start),
    );
    final rows = jsonDecode(text) as List<Object?>;
    final row = rows.single! as Map<String, Object?>;
    expect(row['failure_message'], hostile);
    expect(row['suite'], 'axi</script>');
  });
}
