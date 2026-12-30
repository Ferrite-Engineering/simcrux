// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:crux_flow/crux_flow.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/core/cli/flow_cli.dart';
import 'package:simcrux/core/cli/flow_exit_code.dart';
import 'package:simcrux/services/flow/flow_export.dart';
import 'package:simcrux/services/flow/flow_run_reading.dart';
import 'package:simcrux/services/simulator/simulator_driver_registry.dart';

/// `simcrux flow ingest --json` and `flow export --format json` carry the
/// worst timing paths with their RTL mapping (`worst_paths`), bounded by
/// `--paths`.
///
/// The nextpnr run is the committed `path_ice40_violated` capture: its
/// `report.json`, with its `_met` sibling's synthesised netlist as
/// `synth.json` (the fixtures' PROVENANCE.md: a `_violated` case shares its
/// sibling's netlist). Every expected value is read from that `report.json`
/// here, written by hand from `rtl/path_adder.v` (`mapping.expected.json`:
/// registers declared on lines 10, 11 and 12, `sum_q <= src_a + src_b` on
/// line 16), or taken from the SARIF export of the same run; none comes
/// from the code under test. The LibreLane run's slack is read from its
/// OpenSTA setup listing.
void main() {
  const nextpnr = 'verification/fixtures/flow/nextpnr';
  const librelane = 'verification/fixtures/flow/librelane';
  final mapping =
      jsonDecode(File('$nextpnr/mapping.expected.json').readAsStringSync())
          as Map<String, Object?>;
  final endRegister = mapping['end_register']! as String;
  final startRegisters = (mapping['start_registers']! as List<Object?>)
      .cast<String>();
  final declarationLines =
      (mapping['declaration_lines']! as Map<String, Object?>)
          .cast<String, int>();
  final statementLine = mapping['path_statement_line']! as int;
  final report =
      jsonDecode(
            File('$nextpnr/path_ice40_violated/report.json').readAsStringSync(),
          )
          as Map<String, Object?>;
  final reportPaths = (report['critical_paths']! as List<Object?>)
      .cast<Map<String, Object?>>();

  late Directory tmp;
  late List<String> out;
  late List<String> err;

  // Resolved: run roots are read with their links resolved (macOS's
  // temporary directory is under the /var link).
  setUp(() {
    tmp = Directory(
      Directory.systemTemp
          .createTempSync('flow_worst_paths_json_')
          .resolveSymbolicLinksSync(),
    );
    out = <String>[];
    err = <String>[];
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  FlowCli cli() => FlowCli(
    stdoutSink: out.add,
    stderrSink: err.add,
    driverRegistry: SimulatorDriverRegistry(const {}),
    currentDirectory: () => tmp.path,
  );

  /// The violated iCE40 run, with the netlist as `synth.json` unless
  /// [netlist] is false. The report is written as [reportName], with
  /// [reportText] in place of the fixture's when given.
  String run({
    bool netlist = true,
    String dir = 'run',
    String reportName = 'report.json',
    String? reportText,
  }) {
    final root = Directory(p.join(tmp.path, dir))..createSync();
    final target = p.join(root.path, reportName);
    if (reportText == null) {
      File('$nextpnr/path_ice40_violated/report.json').copySync(target);
    } else {
      File(target).writeAsStringSync(reportText);
    }
    if (netlist) {
      File(
        '$nextpnr/path_ice40_met/netlist.json',
      ).copySync(p.join(root.path, 'synth.json'));
    }
    return root.path;
  }

  Future<Map<String, Object?>> ingest(
    String root, [
    List<String>? extra,
  ]) async {
    out.clear();
    final code = await cli().run(['ingest', root, ...?extra, '--json']);
    expect(code, FlowExitCode.violated, reason: err.join('\n'));
    final doc = jsonDecode(out.join('\n')) as Map<String, Object?>;
    return (doc['runs']! as List<Object?>).single! as Map<String, Object?>;
  }

  List<Map<String, Object?>> worst(Map<String, Object?> runDoc) =>
      (runDoc['worst_paths']! as List<Object?>).cast<Map<String, Object?>>();

  /// The clock a report path is timed against, read from its `to` (else
  /// `from`) field: `posedge <clock>`, or `<async>` for none.
  String? clockOf(Map<String, Object?> reportPath) {
    for (final end in [reportPath['to'], reportPath['from']]) {
      final text = end! as String;
      if (text == '<async>') continue;
      return text.substring(text.indexOf(' ') + 1);
    }
    return null;
  }

  group('the nextpnr run', () {
    test('lists every path the report lists, in its order', () async {
      final paths = worst(await ingest(run()));
      // Fewer paths than the default bound of 10: all of them.
      expect(paths, hasLength(reportPaths.length));
      for (final (i, want) in reportPaths.indexed) {
        final got = paths[i];
        final steps = (want['path']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(got['rank'], i + 1);
        expect(got['clock'], clockOf(want));
        expect(got['startpoint'], (steps.first['from']! as Map)['cell']);
        expect(got['endpoint'], (steps.last['to']! as Map)['cell']);
        final delay = steps.fold<double>(
          0,
          (sum, s) => sum + (s['delay']! as num).toDouble(),
        );
        expect(got['delay_ns'], closeTo(delay, 1e-9));
        // nextpnr's report states no slack, and none is derived.
        expect(got.containsKey('slack_ns'), isFalse);
        final segments = (got['segments']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(segments, hasLength(steps.length));
        for (final (j, step) in steps.indexed) {
          expect(segments[j]['type'], step['type'], reason: 'segment $j');
          expect(segments[j]['from'], (step['from']! as Map)['cell']);
          expect(segments[j]['to'], (step['to']! as Map)['cell']);
          expect(segments[j]['net'], step['net']);
          expect(
            segments[j]['delay_ns'],
            closeTo((step['delay']! as num).toDouble(), 1e-12),
          );
        }
      }
    });

    test('maps the worst path to the registers and lines of the RTL', () async {
      final first = worst(await ingest(run())).first;
      expect(first['fidelity'], 'register');

      final end = first['endpoint_mapping']! as Map<String, Object?>;
      expect(end['fidelity'], 'register');
      expect(end['register'], endRegister);
      final endSpans = (end['spans']! as List<Object?>)
          .cast<Map<String, Object?>>();
      // Declaration first, then the statement the routing into it names.
      expect(endSpans.first['file'], 'path_adder.v');
      expect(endSpans.first['start_line'], declarationLines[endRegister]);
      final steps = (reportPaths.first['path']! as List<Object?>)
          .cast<Map<String, Object?>>();
      final into = steps.lastWhere((s) => s['type'] == 'routing');
      final statement = (into['sources']! as List<Object?>).first! as String;
      expect(statement, startsWith('path_adder.v:$statementLine.'));
      expect(
        endSpans.map(
          (s) =>
              '${s['file']}:${s['start_line']}.${s['start_col']}'
              '-${s['end_line']}.${s['end_col']}',
        ),
        contains(statement),
      );

      final start = first['startpoint_mapping']! as Map<String, Object?>;
      expect(start['fidelity'], 'register');
      expect(startRegisters, contains(start['register']));
      final startSpans = (start['spans']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(startSpans.first['file'], 'path_adder.v');
      expect(
        startSpans.first['start_line'],
        declarationLines[start['register']],
      );

      final segments = (first['segments']! as List<Object?>)
          .cast<Map<String, Object?>>();
      for (final (j, step) in steps.indexed) {
        final m = segments[j]['mapping']! as Map<String, Object?>;
        final sources = (step['sources'] as List<Object?>? ?? const [])
            .cast<String>();
        final net = step['net'] as String?;
        if (step['type'] == 'routing' &&
            net != null &&
            startRegisters.any((r) => net.startsWith('$r['))) {
          // The launching register's own output net.
          expect(m['fidelity'], 'register', reason: 'segment $j');
          expect(net, startsWith('${m['register']}['));
        } else if (step['type'] == 'routing' &&
            sources.isNotEmpty &&
            sources.first.startsWith('path_adder.v:$statementLine.') &&
            (step['to']! as Map)['cell'] != first['endpoint']) {
          // A carry-chain net: the one line that assigns sum_q. A register,
          // when one is named, can only be sum_q.
          expect(m['fidelity'], 'statement', reason: 'segment $j');
          expect(m['register'] ?? endRegister, endRegister, reason: '$j');
          final spans = (m['spans']! as List<Object?>)
              .cast<Map<String, Object?>>();
          expect(spans.first['start_line'], statementLine);
        } else if (step['type'] == 'routing' && sources.isEmpty) {
          // A net nextpnr made, which synthesis never named.
          expect(net, startsWith(r'$nextpnr'));
          expect(m, {'fidelity': 'unmapped'}, reason: 'segment $j');
        }
      }
    });

    test('agrees with the SARIF export of the same run', () async {
      final root = run();
      final first = worst(await ingest(root)).first;
      final sarifOut = p.join(tmp.path, 'out.sarif');
      out.clear();
      expect(
        await cli().run([
          'export',
          root,
          '--format',
          'sarif',
          '--out',
          sarifOut,
        ]),
        FlowExitCode.met,
        reason: err.join('\n'),
      );
      final log =
          jsonDecode(File(sarifOut).readAsStringSync()) as Map<String, Object?>;
      final result =
          ((((log['runs']! as List).single as Map)['results']! as List).single
                  as Map)
              .cast<String, Object?>();
      final props = (result['properties']! as Map).cast<String, Object?>();
      expect(props['rank'], first['rank']);
      expect(props['clock'], first['clock']);
      expect(props['startpoint'], first['startpoint']);
      expect(props['endpoint'], first['endpoint']);
      expect(props['delayPs'], ((first['delay_ns']! as num) * 1000).round());
      final end = first['endpoint_mapping']! as Map<String, Object?>;
      final start = first['startpoint_mapping']! as Map<String, Object?>;
      expect(props['endFidelity'], end['fidelity']);
      expect(props['startFidelity'], start['fidelity']);

      void sameLocation(Map<String, Object?> location, Object? spans) {
        final span = (spans! as List).first as Map;
        final physical = location['physicalLocation']! as Map;
        expect((physical['artifactLocation']! as Map)['uri'], span['file']);
        final region = physical['region']! as Map;
        expect(region['startLine'], span['start_line']);
        expect(region['startColumn'], span['start_col']);
        expect(region['endLine'], span['end_line']);
        expect(region['endColumn'], span['end_col']);
      }

      sameLocation(
        ((result['locations']! as List).single as Map).cast<String, Object?>(),
        end['spans'],
      );
      sameLocation(
        ((result['relatedLocations']! as List).single as Map)
            .cast<String, Object?>(),
        start['spans'],
      );
      // The message names the registers the JSON names.
      final text = (result['message']! as Map)['text']! as String;
      expect(text, contains(end['register']! as String));
      expect(text, contains(start['register']! as String));
    });

    test('a run with no netlist lists its paths unmapped', () async {
      final paths = worst(await ingest(run(netlist: false)));
      expect(paths, hasLength(reportPaths.length));
      for (final path in paths) {
        expect(path['fidelity'], 'unmapped');
        expect(path['startpoint_mapping'], {'fidelity': 'unmapped'});
        expect(path['endpoint_mapping'], {'fidelity': 'unmapped'});
      }
    });

    test('keeps the timing_paths count, and its members in order', () async {
      final doc = await ingest(run());
      expect(doc['schema'], 'simcrux-flow/1');
      expect(doc['timing_paths'], reportPaths.length);
      final keys = doc.keys.toList();
      expect(keys.indexOf('worst_paths'), keys.indexOf('timing_paths') + 1);
      expect(keys.last, 'note');
      expect(doc['note'], 'Findings, not signoff.');
      expect(worst(doc).first.keys.toList(), <String>[
        'rank',
        'clock',
        'startpoint',
        'endpoint',
        'delay_ns',
        'fidelity',
        'startpoint_mapping',
        'endpoint_mapping',
        'segments',
      ]);
      final segment =
          (worst(doc).first['segments']! as List)[1]! as Map<String, Object?>;
      expect(segment.keys.toList(), <String>[
        'type',
        'from',
        'to',
        'net',
        'delay_ns',
        'mapping',
      ]);
    });

    test('a report under another name maps the paths it lists', () async {
      final want = worst(await ingest(run()));
      final root = run(dir: 'renamed', reportName: 'pnr.json');
      final report = p.join(root, 'pnr.json');
      final got = await ingest(report);
      expect(got['timing_paths'], reportPaths.length);
      expect(worst(got), want);
      expect(worst(got).first['fidelity'], 'register');

      final target = p.join(tmp.path, 'renamed.json');
      expect(
        await cli().run([
          'export',
          report,
          '--format',
          'json',
          '--out',
          target,
        ]),
        FlowExitCode.met,
        reason: err.join('\n'),
      );
      final exported =
          jsonDecode(File(target).readAsStringSync()) as Map<String, Object?>;
      expect(worst(exported), want);
    });

    test('never lists the paths of a report.json beside it', () async {
      final want = worst(await ingest(run()));
      final root = run(dir: 'shared', reportName: 'pnr.json');
      // Another run's report in the same directory, with other cells.
      const other = '$nextpnr/path_ecp5_violated/report.json';
      File(other).copySync(p.join(root, 'report.json'));
      final otherReport =
          jsonDecode(File(other).readAsStringSync()) as Map<String, Object?>;
      final otherCells = <Object?>{
        for (final path in otherReport['critical_paths']! as List<Object?>)
          ((((path! as Map)['path']! as List).first as Map)['from']!
              as Map)['cell'],
      };
      expect(otherCells, isNotEmpty);

      final got = worst(await ingest(p.join(root, 'pnr.json')));
      expect(got, want);
      for (final path in got) {
        expect(otherCells, isNot(contains(path['startpoint'])));
      }
    });
  });

  group('--paths', () {
    test('lists the first 10 when given none and the report has 12', () async {
      // The fixture's three paths written four times over, each copy's
      // last segment 1 ps longer than the one before, so every path is
      // told apart by its delay.
      final twelve = <Map<String, Object?>>[];
      for (var i = 0; i < 12; i++) {
        final copy =
            jsonDecode(jsonEncode(reportPaths[i % reportPaths.length]))
                as Map<String, Object?>;
        final steps = (copy['path']! as List<Object?>)
            .cast<Map<String, Object?>>();
        steps.last['delay'] = (steps.last['delay']! as num) + i / 1000;
        twelve.add(copy);
      }
      final written = <String, Object?>{...report, 'critical_paths': twelve};
      final doc = await ingest(
        run(dir: 'twelve', reportText: jsonEncode(written)),
      );
      expect(doc['timing_paths'], 12);
      final paths = worst(doc);
      expect(paths, hasLength(10));
      for (final (i, got) in paths.indexed) {
        final steps = (twelve[i]['path']! as List<Object?>)
            .cast<Map<String, Object?>>();
        expect(got['rank'], i + 1);
        expect(got['startpoint'], (steps.first['from']! as Map)['cell']);
        expect(got['endpoint'], (steps.last['to']! as Map)['cell']);
        expect(
          got['delay_ns'],
          closeTo(
            steps.fold<double>(
              0,
              (sum, s) => sum + (s['delay']! as num).toDouble(),
            ),
            1e-9,
          ),
          reason: 'path ${i + 1}',
        );
      }
    });

    test('0 lists none, 1 the worst, 3 all three', () async {
      final root = run();
      final all = worst(await ingest(root));
      expect(worst(await ingest(root, ['--paths', '0'])), isEmpty);
      final one = worst(await ingest(root, ['--paths', '1']));
      expect(one, hasLength(1));
      expect(one.single, all.first);
      final three = worst(await ingest(root, ['--paths', '3']));
      expect(three, all);
      expect(three, hasLength(3));
    });

    test(
      'flow export --format json writes the document ingest prints',
      () async {
        final root = run();
        final ingested = await ingest(root, ['--paths', '2']);
        final target = p.join(tmp.path, 'run.json');
        out.clear();
        expect(
          await cli().run([
            'export',
            root,
            '--format',
            'json',
            '--out',
            target,
            '--paths',
            '2',
          ]),
          FlowExitCode.met,
          reason: err.join('\n'),
        );
        final exported =
            jsonDecode(File(target).readAsStringSync()) as Map<String, Object?>;
        expect(exported, ingested);
        expect(worst(exported), hasLength(2));
      },
    );

    test('a negative or non-numeric count is a usage error', () async {
      final root = run();
      for (final args in [
        ['ingest', root, '--paths', '-1', '--json'],
        ['ingest', root, '--paths=-3', '--json'],
        ['ingest', root, '--paths', 'two', '--json'],
        ['ingest', root, '--paths', '1.5', '--json'],
        ['export', root, '--format', 'json', '--out', 'x.json', '--paths=-1'],
      ]) {
        err.clear();
        out.clear();
        expect(await cli().run(args), FlowExitCode.usage, reason: '$args');
        expect(err.first, contains('--paths'), reason: '$args');
        expect(out, isEmpty, reason: '$args');
      }
      expect(File(p.join(tmp.path, 'x.json')).existsSync(), isFalse);
    });

    test('--paths where nothing lists paths is a usage error', () async {
      final root = run();
      for (final args in [
        ['ingest', root, '--paths', '2'],
        [
          'export',
          root,
          '--format',
          'sarif',
          '--out',
          'x.sarif',
          '--paths',
          '2',
        ],
      ]) {
        err.clear();
        expect(await cli().run(args), FlowExitCode.usage, reason: '$args');
        expect(err.first, contains('--paths'), reason: '$args');
      }
    });

    test('the usage names --paths on ingest and export', () async {
      expect(await cli().run(['--help']), FlowExitCode.met);
      final usage = out.join('\n');
      expect(usage, contains('ingest <run-dir|report.json>... [--paths <n>]'));
      expect(usage, contains('--out <file> [--paths <n>]'));
      expect(usage, contains('default 10, 0 for none'));
    });
  });

  test('a LibreLane run carries the slack its setup listing states', () async {
    final runDir = p.normalize(
      Directory(
        p.join(librelane, '3.0.16', 'sky130A_timing', 'run'),
      ).absolute.path,
    );
    // The worst path of the corner the setup checker checks
    // (case.expected.json: nom_tt_025C_1v80), as OpenSTA wrote it.
    final listing = File(
      p.join(runDir, '55-openroad-stapostpnr', 'nom_tt_025C_1v80', 'max.rpt'),
    ).readAsStringSync();
    final slack = double.parse(
      RegExp(r'(-?\d+\.\d+)\s+slack \(').firstMatch(listing)!.group(1)!,
    );
    final startpoint = RegExp(
      r'^Startpoint: (\S+)',
      multiLine: true,
    ).firstMatch(listing)!.group(1);
    final endpoint = RegExp(
      r'^Endpoint: (\S+)',
      multiLine: true,
    ).firstMatch(listing)!.group(1);

    out.clear();
    final code = await cli().run(['ingest', runDir, '--paths', '1', '--json']);
    expect(code, FlowExitCode.violated, reason: err.join('\n'));
    final doc = jsonDecode(out.join('\n')) as Map<String, Object?>;
    final runDoc = (doc['runs']! as List).single as Map<String, Object?>;
    final first = worst(runDoc).single;
    expect(first['startpoint'], startpoint);
    expect(first['endpoint'], endpoint);
    // Slack is kept to the picosecond.
    expect(first['slack_ns'], (slack * 1000).round() / 1000);
    expect(first['slack_ns'], lessThan(0));
  });

  test(
    'a mapping that fails part-way still writes the SARIF, unmapped',
    () async {
      final root = run();
      final reading = await const NextpnrRunReader().readRunDir(root);
      final registers = await RtlRegisterSet.read(p.join(root, 'synth.json'));
      final log =
          jsonDecode(flowSarif(reading, resolver: _FailingResolver(registers)))
              as Map<String, Object?>;
      final results =
          ((log['runs']! as List).single as Map)['results']! as List;
      // The one clock that misses its constraint, anchored at its worst path
      // (report.json's first), with nothing mapped and no location.
      final result = (results.single as Map).cast<String, Object?>();
      final props = (result['properties']! as Map).cast<String, Object?>();
      final steps = (reportPaths.first['path']! as List<Object?>)
          .cast<Map<String, Object?>>();
      expect(props['startpoint'], (steps.first['from']! as Map)['cell']);
      expect(props['endpoint'], (steps.last['to']! as Map)['cell']);
      expect(props['startFidelity'], 'unmapped');
      expect(props['endFidelity'], 'unmapped');
      expect(result.containsKey('locations'), isFalse);
      expect(result.containsKey('relatedLocations'), isFalse);
    },
  );
}

/// A resolver whose mapping fails part-way, as a netlist that reads but
/// whose cells do not parse would.
class _FailingResolver extends RtlRegisterResolver {
  const _FailingResolver(super.registers);

  @override
  TimingPathMapping resolvePath(TimingPath path) =>
      throw const FlowReadException(
        FlowReadFailure.malformed,
        'a cell attribute does not parse',
      );
}
