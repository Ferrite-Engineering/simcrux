// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/domain/models/test_run.dart';
import 'package:simcrux/services/export/csv_exporter.dart';
import 'package:simcrux/services/export/html_exporter.dart';

/// The CSV and HTML exports carry a formal row's verdict, worded as the
/// results table's Verdict column words it, so a full proof and a bounded
/// check no longer both read only `pass`.
///
/// Expected words come from `lib/l10n/app_en.arb` (`formalVerdictProved`,
/// `formalVerdictProvedOverSteps` at count 20, `formalVerdictCounterexample`),
/// not from the exporter.
void main() {
  final started = DateTime.utc(2026, 12, 29, 9);
  final run = TestRun(
    id: 'r1',
    startedAt: started,
    testIds: const ['fv/prove', 'fv/bmc', 'fv/cex', 'sim/uart'],
  );

  DashboardRow row(
    String id,
    TestStatus status,
    String simulator,
    Map<String, String> metrics,
  ) {
    final slash = id.indexOf('/');
    return DashboardRow(
      result: TestResult(
        testId: id,
        runId: 'r1',
        status: status,
        startedAt: started,
        finishedAt: started.add(const Duration(seconds: 1)),
        exitCode: status == TestStatus.pass ? 0 : 2,
        metrics: metrics,
      ),
      suiteName: id.substring(0, slash),
      simulatorId: simulator,
      testName: id.substring(slash + 1),
    );
  }

  final rows = <DashboardRow>[
    row('fv/prove', TestStatus.pass, 'sby', const {
      'formal.verdict': 'PASS',
      'formal.tool': 'sby',
      'formal.mode': 'prove',
      'formal.properties': '3',
    }),
    row('fv/bmc', TestStatus.pass, 'sby', const {
      'formal.verdict': 'PASS',
      'formal.tool': 'sby',
      'formal.mode': 'bmc',
      'formal.depth_configured': '20',
      'formal.properties': '3',
    }),
    row('fv/cex', TestStatus.fail, 'sby', const {
      'formal.verdict': 'FAIL',
      'formal.tool': 'sby',
      'formal.mode': 'bmc',
      'formal.depth_configured': '20',
      'formal.properties': '3',
      'formal.properties_failed': '1',
    }),
    row('sim/uart', TestStatus.pass, 'verilator', const {}),
  ];

  group('CSV', () {
    late List<List<String>> table;

    setUp(() {
      final csv = const CsvExporter().encode(run: run, rows: rows);
      table = [
        for (final line in csv.split('\r\n'))
          if (line.isNotEmpty) line.split(','),
      ];
    });

    test('appends a verdict column after failure_message', () {
      expect(table.first, <String>[
        'test_id',
        'suite',
        'test',
        'simulator',
        'status',
        'runtime_ms',
        'started_at',
        'exit_code',
        'failure_message',
        'verdict',
      ]);
      for (final r in table) {
        expect(r, hasLength(10), reason: r.join(','));
      }
    });

    String verdictOf(String id) => table.firstWhere((r) => r[0] == id).last;

    test('a prove pass reads Proved', () {
      expect(verdictOf('fv/prove'), 'Proved');
    });

    test('a bmc pass reads as bounded with its depth, never Proved', () {
      expect(verdictOf('fv/bmc'), 'Proved over 20 steps');
      expect(verdictOf('fv/bmc'), isNot('Proved'));
    });

    test('a counterexample reads Counterexample', () {
      expect(verdictOf('fv/cex'), 'Counterexample');
    });

    test('a simulation row leaves the verdict empty', () {
      expect(verdictOf('sim/uart'), '');
    });

    test('the status column is unchanged', () {
      expect(table.firstWhere((r) => r[0] == 'fv/bmc')[4], 'pass');
      expect(table.firstWhere((r) => r[0] == 'fv/cex')[4], 'fail');
    });
  });

  group('HTML', () {
    late String html;
    late Map<String, Object?> verdicts;

    setUp(() {
      html = const HtmlExporter().encode(run: run, rows: rows);
      const open = '<script id="data" type="application/json">';
      final start = html.indexOf(open) + open.length;
      final data =
          jsonDecode(html.substring(start, html.indexOf('</script>', start)))
              as List<Object?>;
      verdicts = {
        for (final r in data.cast<Map<String, Object?>>())
          r['id']! as String: r['verdict'],
      };
    });

    test('has a Verdict column after Status', () {
      expect(
        html,
        contains(
          '<th data-col="status">Status</th>\n'
          '      <th data-col="verdict">Verdict</th>',
        ),
      );
    });

    test('every row carries a verdict field', () {
      expect(verdicts.keys, ['fv/prove', 'fv/bmc', 'fv/cex', 'sim/uart']);
    });

    test('a prove pass reads Proved', () {
      expect(verdicts['fv/prove'], 'Proved');
    });

    test('a bmc pass reads as bounded with its depth, never Proved', () {
      expect(verdicts['fv/bmc'], 'Proved over 20 steps');
    });

    test('a counterexample reads Counterexample', () {
      expect(verdicts['fv/cex'], 'Counterexample');
    });

    test('a simulation row has no verdict and renders an empty cell', () {
      expect(verdicts.containsKey('sim/uart'), isTrue);
      expect(verdicts['sim/uart'], isNull);
      // The cell script never prints a missing verdict as "null".
      expect(html, contains("'<td class=\"verdict\">' + (r.verdict"));
    });
  });
}
