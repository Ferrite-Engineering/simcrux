// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'dart:io';

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/features/remote/services/debug_in_wavecrux_dispatcher.dart';
import 'package:simcrux/services/simulator/riscv_formal_driver.dart';

import '../../../support/answered_telemetry.dart';
import '../../../support/cxp_auto_ack.dart';
import '../../../support/cxp_fake_peer.dart';
import '../../../support/cxp_runtime_harness.dart';
import '../../../support/poll_until.dart';

void main() {
  // A real on-disk dump: the dispatcher guards against handing off a path
  // that no longer exists, so tests that expect to progress past that guard
  // must point at a file that actually exists.
  late File waveformFile;
  late Directory manifests;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    waveformFile = File(
      p.join(
        Directory.systemTemp.createTempSync('simcrux_wf_disp_').path,
        'dump.vcd',
      ),
    )..writeAsStringSync('VCD');
    manifests = cxpTestManifestDirectory();
  });

  tearDown(() {
    final dir = waveformFile.parent;
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  group('deriveSuggestedSignalsFromTopModule', () {
    test('returns <top>.* glob when top is provided', () {
      expect(
        deriveSuggestedSignalsFromTopModule('tb_alu'),
        <String>['tb_alu.*'],
      );
    });

    test('returns empty when top is null or empty', () {
      expect(deriveSuggestedSignalsFromTopModule(null), isEmpty);
      expect(deriveSuggestedSignalsFromTopModule(''), isEmpty);
    });
  });

  group('debugSignalHintFor', () {
    // The SymbiYosys importer names each test after its task
    // (`top: prove_bug`); the trace is rooted at the design the job script
    // elaborated.
    const header = r'''
$var integer 32 ! smt_step $end
$var event 1 " smt_clock $end
$scope module handshake_slang $end
$var wire 1 # ack $end
$upscope $end
$enddefinitions $end
''';

    TestResult row(Map<String, String> metrics) => TestResult(
      testId: 'ack_handshake/prove_bug',
      runId: 'r',
      status: TestStatus.fail,
      startedAt: DateTime.utc(2026, 11),
      finishedAt: DateTime.utc(2026, 11),
      waveformPath: waveformFile.path,
      metrics: metrics,
    );

    test('a SymbiYosys row whose task name differs from its top module '
        'suggests the design scope, not the task', () async {
      waveformFile.writeAsStringSync(header);
      final hint = await debugSignalHintFor(
        result: row(<String, String>{
          'formal.tool': 'sby',
          'formal.verdict': 'FAIL',
        }),
        waveformPath: waveformFile.path,
        specTop: 'prove_bug',
      );
      expect(hint.signals, <String>['handshake_slang.*']);
      expect(hint.topModule, 'handshake_slang');
    });

    test('an EQY row suggests every scope the miter trace holds', () async {
      waveformFile.writeAsStringSync(
        '\$scope module gold \$end\n\$upscope \$end\n'
        '\$scope module gate \$end\n\$upscope \$end\n'
        '\$enddefinitions \$end\n',
      );
      final hint = await debugSignalHintFor(
        result: row(<String, String>{
          'formal.tool': 'eqy',
          'formal.verdict': 'FAIL',
        }),
        waveformPath: waveformFile.path,
        specTop: 'alu_eqy',
      );
      expect(hint.signals, <String>['gold.*', 'gate.*']);
    });

    test('a riscv-formal row reads its trace too', () async {
      waveformFile.writeAsStringSync(header);
      final hint = await debugSignalHintFor(
        result: row(<String, String>{'riscv.formal.verdict': 'FAIL'}),
        waveformPath: waveformFile.path,
        specTop: 'insn_add_ch0',
      );
      expect(hint.signals, <String>['handshake_slang.*']);
    });

    test('a formal row whose trace cannot be read suggests nothing, never '
        'the task name', () async {
      final hint = await debugSignalHintFor(
        result: row(<String, String>{'formal.verdict': 'FAIL'}),
        waveformPath: p.join(waveformFile.parent.path, 'absent.vcd'),
        specTop: 'prove_bug',
      );
      expect(hint.signals, isEmpty);
      expect(hint.topModule, isNull);
    });

    test('a simulation row keeps its testbench top', () async {
      waveformFile.writeAsStringSync(header);
      final hint = await debugSignalHintFor(
        result: row(const <String, String>{}),
        waveformPath: waveformFile.path,
        specTop: 'tb_alu',
      );
      expect(hint.signals, <String>['tb_alu.*']);
      expect(hint.topModule, 'tb_alu');
    });
  });

  // Simulation rows (simcrux#101, #102). Each expected canvas below is
  // derived by hand from the header written in the test, under WaveCrux's
  // rule for a suggested name (wavecrux 8637db5e,
  // lib/services/remote/cxp/cxp_inbound_handlers.dart, `_resolveSuggestion`
  // and `_globToRegExp`, lines 1253 to 1283), reproduced in
  // [_waveCruxCanvas] below: a trailing `.*` matches the prefix itself or
  // anything under `prefix.`; another `*` is a wildcard that spans `.`; a
  // name without `*` matches exactly. WaveCrux names a signal by its scopes
  // joined with `.` from the top of the dump, with no synthetic root, and the
  // first resolved entry is the one it selects. A suggestion that matches
  // nothing is skipped.
  group('debugSignalHintFor: simulation rows', () {
    // Verilator wraps the whole model in a `TOP` scope.
    const verilatorHeader = r'''
$version Generated by VerilatedVcd $end
$timescale 1ps $end
 $scope module TOP $end
  $scope module tb $end
   $var wire 1 # clk $end
   $var wire 1 $ rst_n $end
   $scope module dut $end
    $var wire 32 % pc [31:0] $end
    $var wire 1 & trap $end
   $upscope $end
  $upscope $end
 $upscope $end
$enddefinitions $end
#0
''';
    const verilatorSignals = <String>[
      'TOP.tb.clk',
      'TOP.tb.rst_n',
      'TOP.tb.dut.pc',
      'TOP.tb.dut.trap',
    ];
    // Icarus dumps from the module `$dumpvars` names, here the testbench.
    const icarusHeader = r'''
$date today $end
$version Icarus Verilog $end
$timescale 1ps $end
$scope module tb $end
$var wire 1 ! clk $end
$var reg 1 " rst_n $end
$scope module dut $end
$var wire 32 # pc [31:0] $end
$var wire 1 $ trap $end
$upscope $end
$upscope $end
$enddefinitions $end
#0
''';
    const icarusSignals = <String>[
      'tb.clk',
      'tb.rst_n',
      'tb.dut.pc',
      'tb.dut.trap',
    ];

    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('simcrux_hint_'));
    tearDown(() {
      if (dir.existsSync()) dir.deleteSync(recursive: true);
    });

    TestResult simRow(String path) => TestResult(
      testId: 'cpu/smoke',
      runId: 'r',
      status: TestStatus.fail,
      startedAt: DateTime.utc(2026, 12),
      finishedAt: DateTime.utc(2026, 12),
      waveformPath: path,
    );

    String dump(String name, String content) =>
        (File(p.join(dir.path, name))..writeAsStringSync(content)).path;

    Future<DebugSignalHint> hintFor(
      String path, {
      List<String> signalsOfInterest = const <String>[],
    }) => debugSignalHintFor(
      result: simRow(path),
      waveformPath: path,
      specTop: 'tb',
      signalsOfInterest: signalsOfInterest,
    );

    test('a Verilator VCD rooted at TOP: TOP.tb.* puts the testbench on the '
        'canvas', () async {
      final hint = await hintFor(dump('v.vcd', verilatorHeader));
      expect(hint.signals, <String>['TOP.tb.*']);
      expect(hint.topModule, 'tb');
      expect(_waveCruxCanvas(hint.signals, verilatorSignals), verilatorSignals);
    });

    test('an Icarus VCD rooted at the testbench keeps tb.*', () async {
      final hint = await hintFor(dump('i.vcd', icarusHeader));
      expect(hint.signals, <String>['tb.*']);
      expect(_waveCruxCanvas(hint.signals, icarusSignals), icarusSignals);
    });

    test('signals_of_interest go in their order, the first selected, '
        'prefixed with TOP in a Verilator VCD', () async {
      final hint = await hintFor(
        dump('v.vcd', verilatorHeader),
        signalsOfInterest: const <String>['tb.dut.trap', 'tb.dut.pc', 'tb.clk'],
      );
      expect(hint.signals, <String>[
        'TOP.tb.dut.trap',
        'TOP.tb.dut.pc',
        'TOP.tb.clk',
      ]);
      final canvas = _waveCruxCanvas(hint.signals, verilatorSignals);
      expect(canvas, <String>[
        'TOP.tb.dut.trap',
        'TOP.tb.dut.pc',
        'TOP.tb.clk',
      ]);
      expect(canvas.first, 'TOP.tb.dut.trap');
    });

    test('signals_of_interest in an Icarus VCD go as written', () async {
      final hint = await hintFor(
        dump('i.vcd', icarusHeader),
        signalsOfInterest: const <String>['tb.dut.pc', 'tb.dut.*'],
      );
      expect(hint.signals, <String>['tb.dut.pc', 'tb.dut.*']);
      expect(_waveCruxCanvas(hint.signals, icarusSignals), <String>[
        'tb.dut.pc',
        'tb.dut.trap',
      ]);
    });

    test('a name already under TOP is not prefixed twice, and a glob is '
        'prefixed like a name', () async {
      final hint = await hintFor(
        dump('v.vcd', verilatorHeader),
        signalsOfInterest: const <String>['TOP.tb.rst_n', 'tb.dut.*'],
      );
      expect(hint.signals, <String>['TOP.tb.rst_n', 'TOP.tb.dut.*']);
      expect(_waveCruxCanvas(hint.signals, verilatorSignals), <String>[
        'TOP.tb.rst_n',
        'TOP.tb.dut.pc',
        'TOP.tb.dut.trap',
      ]);
    });

    test('an FST, whose header cannot be read here, sends both spellings, '
        'and each dump shape resolves one of them', () async {
      // Not a real FST: the hint must not depend on reading it.
      final path = dump('v.fst', 'not a VCD');
      final hint = await hintFor(path);
      expect(hint.signals, <String>['TOP.tb.*', 'tb.*']);
      expect(_waveCruxCanvas(hint.signals, verilatorSignals), verilatorSignals);
      expect(_waveCruxCanvas(hint.signals, icarusSignals), icarusSignals);

      final named = await hintFor(
        path,
        signalsOfInterest: const <String>['tb.dut.trap', 'tb.clk'],
      );
      expect(named.signals, <String>[
        'TOP.tb.dut.trap',
        'tb.dut.trap',
        'TOP.tb.clk',
        'tb.clk',
      ]);
      expect(_waveCruxCanvas(named.signals, verilatorSignals), <String>[
        'TOP.tb.dut.trap',
        'TOP.tb.clk',
      ]);
      expect(_waveCruxCanvas(named.signals, icarusSignals), <String>[
        'tb.dut.trap',
        'tb.clk',
      ]);
    });

    // Cocotb on Verilator (`sim: verilator`, WAVES=1) writes `dump.fst`,
    // rooted at Verilator's `TOP` over the TOPLEVEL the test names in `top:`,
    // on a row whose simulator id is `cocotb`. The hint takes no simulator
    // id, so nothing about the row can send that dump only `tb.*`.
    test('a Cocotb-on-Verilator FST places the testbench under TOP', () async {
      final hint = await hintFor(dump('dump.fst', 'not a VCD'));
      final canvas = _waveCruxCanvas(hint.signals, verilatorSignals);
      expect(canvas, verilatorSignals);
      expect(canvas.first, 'TOP.tb.clk');
    });

    // Icarus under Cocotb writes `sim_build/<top>.fst`, rooted at the
    // testbench: the `TOP` spelling matches nothing and is skipped, so the
    // canvas and its primary are those of the Icarus VCD above.
    test(
      'an Icarus FST places only the tb.* signals, with the same primary',
      () async {
        final hint = await hintFor(dump('tb.fst', 'not a VCD'));
        final canvas = _waveCruxCanvas(hint.signals, icarusSignals);
        expect(canvas, icarusSignals);
        expect(canvas.first, 'tb.clk');
        expect(canvas.where((s) => s.startsWith('TOP.')), isEmpty);
      },
    );

    // Verilator writes FST bytes into whatever file `$dumpfile` names, and
    // testbenches usually name it `.vcd` (the repo's own
    // verilator_waveform_default fixture writes `wave.vcd` under the default
    // FST policy). The bytes below are an FST header block's start as the FST
    // format specification gives it: block type 0 (header), then the block's
    // length, 329, as a big-endian u64; the rest of the block is padding here.
    String fstNamedVcd(String name) {
      final bytes = <int>[
        0,
        0,
        0,
        0,
        0,
        0,
        0,
        0x01,
        0x49,
        ...List.filled(320, 0),
      ];
      return (File(p.join(dir.path, name))..writeAsBytesSync(bytes)).path;
    }

    test('an FST the testbench named .vcd is recognised by its header and '
        'sends both spellings', () async {
      final path = fstNamedVcd('wave.vcd');
      final hint = await hintFor(path);
      expect(hint.signals, <String>['TOP.tb.*', 'tb.*']);
      expect(_waveCruxCanvas(hint.signals, verilatorSignals), verilatorSignals);
    });

    test('signals_of_interest in an FST named .vcd go under TOP first, then '
        'as written', () async {
      final path = fstNamedVcd('wave.vcd');
      final hint = await hintFor(
        path,
        signalsOfInterest: const <String>['tb.dut.pc'],
      );
      expect(hint.signals, <String>['TOP.tb.dut.pc', 'tb.dut.pc']);
      expect(_waveCruxCanvas(hint.signals, verilatorSignals), <String>[
        'TOP.tb.dut.pc',
      ]);
    });

    test('a .vcd that is neither text VCD nor FST goes as written', () async {
      final path = (File(
        p.join(dir.path, 'junk.vcd'),
      )..writeAsBytesSync(<int>[0x1f, 0x8b, 8, 0, ...List.filled(64, 7)])).path;
      final hint = await hintFor(path);
      expect(hint.signals, <String>['tb.*']);
    });

    test(
      'a short file that opens with a zero byte is not taken for FST',
      () async {
        final path = (File(
          p.join(dir.path, 'short.vcd'),
        )..writeAsBytesSync(<int>[0, 0, 0, 0])).path;
        final hint = await hintFor(path);
        expect(hint.signals, <String>['tb.*']);
      },
    );

    test('a text VCD with leading whitespace is still read as VCD', () async {
      final hint = await hintFor(dump('ws.vcd', '\n\n  $verilatorHeader'));
      expect(hint.signals, <String>['TOP.tb.*']);
    });

    test('a single top scope that does not hold the testbench is not a '
        'wrapper', () async {
      final hint = await hintFor(
        dump(
          'w.vcd',
          '\$scope module TOP \$end\n\$scope module other \$end\n'
              '\$upscope \$end\n\$upscope \$end\n\$enddefinitions \$end\n',
        ),
      );
      expect(hint.signals, <String>['tb.*']);
    });

    test('two top scopes are not a wrapper', () async {
      final hint = await hintFor(
        dump(
          't.vcd',
          '\$scope module TOP \$end\n\$scope module tb \$end\n'
              '\$upscope \$end\n\$upscope \$end\n'
              '\$scope module extra \$end\n\$upscope \$end\n'
              '\$enddefinitions \$end\n',
        ),
      );
      expect(hint.signals, <String>['tb.*']);
    });

    test('a VCD that cannot be read keeps tb.*', () async {
      final hint = await hintFor(p.join(dir.path, 'absent.vcd'));
      expect(hint.signals, <String>['tb.*']);
    });

    test('no top and no signals_of_interest: nothing to suggest', () async {
      final path = dump('v.vcd', verilatorHeader);
      final hint = await debugSignalHintFor(
        result: simRow(path),
        waveformPath: path,
        specTop: null,
      );
      expect(hint.signals, isEmpty);
    });
  });

  group('DebugInWaveCruxDispatcher — no waveform path', () {
    test('returns noWaveform when waveformPath is null', () async {
      final container = ProviderContainer(
        overrides: answeredTelemetryOverrides(),
      );
      addTearDown(container.dispose);

      final dispatcher = container.read(debugInWaveCruxDispatcherProvider);
      final result = await dispatcher.dispatch(waveformPath: null);
      expect(result.outcome, DebugInWaveCruxOutcome.noWaveform);
    });

    test('returns noWaveform when waveformPath is empty', () async {
      final container = ProviderContainer(
        overrides: answeredTelemetryOverrides(),
      );
      addTearDown(container.dispose);

      final dispatcher = container.read(debugInWaveCruxDispatcherProvider);
      final result = await dispatcher.dispatch(waveformPath: '');
      expect(result.outcome, DebugInWaveCruxOutcome.noWaveform);
    });
  });

  group('DebugInWaveCruxDispatcher — waveform file missing', () {
    test('returns waveformMissing when the recorded path no longer exists '
        'on disk (e.g. a passing test whose dump was cleaned up)', () async {
      final container = ProviderContainer(
        overrides: answeredTelemetryOverrides(),
      );
      addTearDown(container.dispose);

      final dispatcher = container.read(debugInWaveCruxDispatcherProvider);
      final result = await dispatcher.dispatch(
        waveformPath: p.join(waveformFile.parent.path, 'was-cleaned-up.vcd'),
      );
      expect(result.outcome, DebugInWaveCruxOutcome.waveformMissing);
    });
  });

  group('DebugInWaveCruxDispatcher — server disabled', () {
    test('returns serverDisabled when CXP is off', () async {
      final container = simcruxCxpRuntimeContainer(
        manifestDirectory: manifests,
        enabled: false,
      );
      expect(await container.read(cruxCxpRuntimeProvider.future), isNull);

      final dispatcher = container.read(debugInWaveCruxDispatcherProvider);
      final result = await dispatcher.dispatch(waveformPath: waveformFile.path);
      expect(result.outcome, DebugInWaveCruxOutcome.serverDisabled);
    });
  });

  group('DebugInWaveCruxDispatcher — no peer', () {
    test('returns noPeer when no WaveCrux peer is connected', () async {
      final container = simcruxCxpRuntimeContainer(
        manifestDirectory: manifests,
      );
      await runningCxpRuntime(container);

      final dispatcher = container.read(debugInWaveCruxDispatcherProvider);
      final result = await dispatcher.dispatch(waveformPath: waveformFile.path);
      expect(result.outcome, DebugInWaveCruxOutcome.noPeer);
    });
  });

  group('DebugInWaveCruxDispatcher — dispatched', () {
    test('dispatches RequestHighlight to a connected WaveCrux peer and '
        'records an outbound cross-probe event', () async {
      final container = simcruxCxpRuntimeContainer(
        manifestDirectory: manifests,
      );
      final runtime = await runningCxpRuntime(container);

      // Connect a fake WaveCrux peer to the server.
      final wavecruxClient = LocalCxpClient(
        selfIdentity: const PeerIdentity(
          peerId: 'wavecrux-fake-99',
          productName: 'wavecrux',
          productVersion: '0.1.0',
        ),
      );
      await wavecruxClient.connect(
        host: '127.0.0.1',
        port: runtime.boundPort!,
        token: cxpProcessAuthToken,
      );
      addTearDown(wavecruxClient.dispose);
      // A receiver that never acks is a wedged receiver: the dispatcher waits
      // for the acknowledgement, because that reply is where CXP §9.4
      // (https://edacrux.app/cxp#sec-9-4) puts
      // "I honoured the element but could not resolve the coordinate".
      addTearDown(autoAckHighlights(wavecruxClient).cancel);

      // Wait for handshake to settle so the runtime's peers include the new
      // wavecrux peer.
      final handshook = await pollUntil(
        () => runtime.peers.any((p) => p.peerId == 'wavecrux-fake-99'),
      );
      expect(handshook, isTrue, reason: 'expected the peer to be connected');

      final received = wavecruxClient.inbound.firstWhere(
        (m) => m.message is RequestHighlight,
      );

      final dispatcher = container.read(debugInWaveCruxDispatcherProvider);
      final result = await dispatcher.dispatch(
        waveformPath: waveformFile.path,
        displayName: 'cpu_unit/test_alu_basic',
        suggestedSignals: const <String>['tb_alu.*'],
      );
      expect(result.outcome, DebugInWaveCruxOutcome.dispatched);
      expect(result.targetPeerId, 'wavecrux-fake-99');

      final inbound = await received.timeout(const Duration(seconds: 2));
      final msg = inbound.message as RequestHighlight;
      expect(msg.element.kind, ElementKind.source);
      expect(msg.element.path, waveformFile.path);

      // The panel's event log captured the outbound RequestHighlight: the
      // runtime records every send, so the dispatcher records none itself.
      final events = container.read(cruxCxpEventLogProvider);
      final outbound = events
          .where(
            (e) =>
                e.direction == CrossProbeEventDirection.outbound &&
                e.kind == CrossProbeEventKind.highlightSent,
          )
          .toList();
      expect(outbound, hasLength(1));
      expect(outbound.single.peerLabel, 'WaveCrux');
      expect(outbound.single.summary, 'cpu_unit/test_alu_basic');
    });

    test('when suggestedSignals is non-empty, a NotifySelection metadata '
        'ping precedes the RequestHighlight', () async {
      final container = simcruxCxpRuntimeContainer(
        manifestDirectory: manifests,
      );
      final runtime = await runningCxpRuntime(container);

      final wavecruxClient = LocalCxpClient(
        selfIdentity: const PeerIdentity(
          peerId: 'wavecrux-fake-100',
          productName: 'wavecrux',
          productVersion: '0.1.0',
        ),
      );
      await wavecruxClient.connect(
        host: '127.0.0.1',
        port: runtime.boundPort!,
        token: cxpProcessAuthToken,
      );
      addTearDown(wavecruxClient.dispose);
      final handshook = await pollUntil(
        () => runtime.peers.any((p) => p.peerId == 'wavecrux-fake-100'),
      );
      expect(handshook, isTrue, reason: 'expected the peer to be connected');

      final received = <CxpClientInbound>[];
      final sub = wavecruxClient.inbound.listen(received.add);
      addTearDown(sub.cancel);
      addTearDown(autoAckHighlights(wavecruxClient).cancel);

      await container
          .read(debugInWaveCruxDispatcherProvider)
          .dispatch(
            waveformPath: waveformFile.path,
            suggestedSignals: const <String>['tb_alu.*', 'tb_alu.dut.flags'],
          );
      // Wait for the *second* of the two messages. Polling only for the
      // NotifySelection proves nothing about the RequestHighlight that
      // follows it — the two cross the socket as separate writes, and
      // asserting on the second one the instant the first lands is a race
      // that a slower loopback (Windows CI) loses.
      final settled = await pollUntil(
        () => received.any((m) => m.message is RequestHighlight),
      );
      expect(
        settled,
        isTrue,
        reason: 'expected the RequestHighlight to reach the peer',
      );
      expect(
        received.any((m) => m.message is NotifySelection),
        isTrue,
        reason: 'expected a NotifySelection ping',
      );
      expect(
        received.indexWhere((m) => m.message is NotifySelection),
        lessThan(received.indexWhere((m) => m.message is RequestHighlight)),
        reason: 'the metadata ping must precede the highlight request',
      );

      final notifies = received
          .where((m) => m.message is NotifySelection)
          .toList();
      expect(notifies, hasLength(1));
      final notify = notifies.single.message as NotifySelection;
      // Metadata round-trips through JSON, so the list comes back as
      // List<dynamic> with String entries. Defensive read keeps the
      // assertion happy regardless of decoder type inference.
      final hint = notify.metadata[kSimcruxSuggestedSignalsKey];
      expect(hint, isA<List<Object?>>());
      expect(
        (hint! as List).cast<String>(),
        <String>['tb_alu.*', 'tb_alu.dut.flags'],
      );

      final highlights = received
          .where((m) => m.message is RequestHighlight)
          .toList();
      expect(highlights, hasLength(1));
    });
  });

  group('DebugInWaveCruxDispatcher — connector-linked peer (production '
      'topology)', () {
    test(
      'dispatches over a real connector-dialed link and the peer '
      'genuinely RECEIVES it on its own server.inbound — trusting '
      'dispatched:true as proof of delivery is the worst CXP failure mode; '
      'this asserts on the PEER product stack instead',
      () async {
        final container = simcruxCxpRuntimeContainer(
          manifestDirectory: manifests,
        );
        final runtime = await runningCxpRuntime(container);

        const waveId = PeerIdentity(
          peerId: 'wavecrux-debug-e2e-1',
          productName: 'wavecrux',
          productVersion: '0.3.0',
        );
        final peer = await CxpFakePeer.start(
          identity: waveId,
          manifestDirectory: manifests.path,
        );
        addTearDown(peer.stop);
        // The real WaveCrux acks every request_highlight, and the dispatcher
        // waits for it. Acking from the peer's OWN server is also what makes
        // the return leg below a genuine round trip.
        addTearDown(autoAckHighlightsFromServer(peer.server).cancel);

        final mutual = await pollUntil(
          () =>
              runtime.peers.any((p) => p.peerId == waveId.peerId) &&
              peer.isConnectedTo(runtime.selfIdentity.peerId),
        );
        expect(
          mutual,
          isTrue,
          reason: 'expected mutual connect before dispatch',
        );

        final result = await container
            .read(debugInWaveCruxDispatcherProvider)
            .dispatch(
              waveformPath: waveformFile.path,
              displayName: 'cpu_unit/test_alu_basic',
              suggestedSignals: const <String>['tb_alu.*'],
            );
        // `dispatched` is only ever the outcome of an acknowledged send, so it
        // also proves the peer's ack routed back into SimCrux over the link.
        expect(result.outcome, DebugInWaveCruxOutcome.dispatched);
        expect(result.targetPeerId, waveId.peerId);

        // THE receipt assertion: not
        // `result.outcome == dispatched`, but that the peer's own
        // product-level inbound stream actually observed the frame.
        final gotRequest = await pollUntil(
          () => peer.received.any((m) => m.message is RequestHighlight),
        );
        expect(
          gotRequest,
          isTrue,
          reason:
              "peer's server.inbound must receive the RequestHighlight "
              '— dispatched:true is not proof of receipt',
        );
        final request = peer.received.firstWhere(
          (m) => m.message is RequestHighlight,
        );
        expect(
          (request.message as RequestHighlight).element.path,
          waveformFile.path,
        );
        expect(request.from.peerId, runtime.selfIdentity.peerId);
      },
    );
  });

  group('DebugInWaveCruxDispatcher — the CXP stream coordinate on the wire', () {
    /// Stands up SimCrux's runtime with one connected fake WaveCrux client and
    /// hands back everything that crossed the socket plus the dispatch result,
    /// so each case below asserts only on the wire.
    ///
    /// The messages are **recorded from before the dispatch**, not awaited
    /// after it: `dispatch` waits for the peer's acknowledgement, so by
    /// the time it returns the request has already been delivered and a
    /// `firstWhere` subscribed afterwards would wait forever.
    ///
    /// [ackHonored] / [ackReason] shape the fake receiver's reply, which is
    /// what the outcome is classified from.
    Future<(LocalCxpClient, List<CxpClientInbound>, DebugInWaveCruxResult)>
    dispatchTo({
      required ProviderContainer container,
      required String peerId,
      TestResult? result,
      bool ackHonored = true,
      String? ackReason,
      Duration ackTimeout = const Duration(seconds: 5),
      bool ack = true,
    }) async {
      final runtime = await runningCxpRuntime(container);
      final client = LocalCxpClient(
        selfIdentity: PeerIdentity(
          peerId: peerId,
          productName: 'wavecrux',
          productVersion: '0.1.0',
        ),
      );
      await client.connect(
        host: '127.0.0.1',
        port: runtime.boundPort!,
        token: cxpProcessAuthToken,
      );
      final handshook = await pollUntil(
        () => runtime.peers.any((p) => p.peerId == peerId),
      );
      expect(handshook, isTrue);
      final received = <CxpClientInbound>[];
      final recorder = client.inbound.listen(received.add);
      addTearDown(recorder.cancel);
      if (ack) {
        addTearDown(
          autoAckHighlights(
            client,
            honored: ackHonored,
            reason: ackReason,
          ).cancel,
        );
      }
      final dispatched = await container
          .read(debugInWaveCruxDispatcherProvider)
          .dispatch(
            waveformPath: waveformFile.path,
            displayName: 'insn_sub_ch0',
            result: result,
            ackTimeout: ackTimeout,
          );
      return (client, received, dispatched);
    }

    ProviderContainer newContainer() =>
        simcruxCxpRuntimeContainer(manifestDirectory: manifests);

    TestResult counterexampleRow() {
      final now = DateTime.utc(2026, 8, 2);
      return TestResult(
        testId: 'insn_sub_ch0',
        runId: 'run-1',
        status: TestStatus.fail,
        startedAt: now,
        finishedAt: now,
        waveformPath: waveformFile.path,
        metrics: const <String, String>{
          RiscvFormalDriver.kMetricVerdict: 'FAIL',
          RiscvFormalDriver.kMetricCheck: 'insn_sub_ch0',
          RiscvFormalDriver.kMetricChannel: 'ch0',
          RiscvFormalDriver.kMetricDepthReached: '7',
        },
      );
    }

    test('a failing bounded proof puts the step on the RequestHighlight, '
        'not only on the courtesy NotifySelection', () async {
      // The imperative message is the one the receiver must act on. A peer
      // that dropped the notify and honoured only the highlight would
      // otherwise land at time zero believing it had done as asked.
      final container = newContainer();
      final (client, received, result) = await dispatchTo(
        container: container,
        result: counterexampleRow(),
        peerId: 'wavecrux-coord-1',
      );
      addTearDown(client.dispose);
      expect(result.outcome, DebugInWaveCruxOutcome.dispatched);

      final msg =
          received.firstWhere((m) => m.message is RequestHighlight).message
              as RequestHighlight;
      expect(msg.coordinate, isNotNull);
      expect(
        msg.coordinate!.streamId,
        CxpStreamCoordinate.riscvFormalTraceStepStreamId,
      );
      expect(msg.coordinate!.sequenceIndex, 7);
      expect(msg.coordinate!.subId, 'ch0');
      // And it is reported back to the caller, so a UI can say whether the
      // hand-off was precise or only file-level.
      expect(result.coordinate, equals(msg.coordinate));
    });

    test('a row that cannot state an index sends no coordinate, and the '
        'file-level hand-off is unchanged', () async {
      final now = DateTime.utc(2026, 8, 2);
      final container = newContainer();
      final (client, received, result) = await dispatchTo(
        container: container,
        result: TestResult(
          testId: 'alu_basic',
          runId: 'run-1',
          status: TestStatus.fail,
          startedAt: now,
          finishedAt: now,
          waveformPath: waveformFile.path,
        ),
        peerId: 'wavecrux-coord-2',
      );
      addTearDown(client.dispose);
      final msg =
          received.firstWhere((m) => m.message is RequestHighlight).message
              as RequestHighlight;
      expect(msg.coordinate, isNull);
      expect(msg.element.path, waveformFile.path);
      expect(result.outcome, DebugInWaveCruxOutcome.dispatched);
      expect(result.coordinate, isNull);
    });

    test('a caller that passes no result at all still dispatches — the '
        'coordinate is additive to every existing call site', () async {
      final container = newContainer();
      final (client, received, result) = await dispatchTo(
        container: container,
        peerId: 'wavecrux-coord-3',
      );
      addTearDown(client.dispose);
      final msg =
          received.firstWhere((m) => m.message is RequestHighlight).message
              as RequestHighlight;
      expect(msg.coordinate, isNull);
      expect(msg.time, isNull);
      expect(result.outcome, DebugInWaveCruxOutcome.dispatched);
    });

    // A simulation row lands at the time its failure names (CXP §9.3.3).
    // 220 ns is read off the message by hand.
    TestResult simulationRow(String message) {
      final now = DateTime.utc(2026, 12, 29);
      return TestResult(
        testId: 'picorv32/trap',
        runId: 'run-1',
        status: TestStatus.fail,
        startedAt: now,
        finishedAt: now,
        waveformPath: waveformFile.path,
        failureMessage: message,
      );
    }

    test('a simulation row whose failure names a time sends it on the '
        'request_highlight and the notify_selection', () async {
      final container = newContainer();
      final (client, received, result) = await dispatchTo(
        container: container,
        result: simulationRow(
          'TEST FAILED: trap at 220 ns: illegal instruction 0x0ff0000f '
          'at pc 0x00000004',
        ),
        peerId: 'wavecrux-time-1',
      );
      addTearDown(client.dispose);
      expect(result.outcome, DebugInWaveCruxOutcome.dispatched);
      final highlight =
          received.firstWhere((m) => m.message is RequestHighlight).message
              as RequestHighlight;
      expect(highlight.time?.toJson(), '220ns');
      expect(highlight.coordinate, isNull);
      final notify =
          received.firstWhere((m) => m.message is NotifySelection).message
              as NotifySelection;
      expect(notify.time?.toJson(), '220ns');
      expect(notify.elements.single.path, waveformFile.path);
    });

    test('a simulation row whose failure names no time sends none', () async {
      final container = newContainer();
      final (client, received, _) = await dispatchTo(
        container: container,
        result: simulationRow('ERROR at 220'),
        peerId: 'wavecrux-time-2',
      );
      addTearDown(client.dispose);
      final highlight =
          received.firstWhere((m) => m.message is RequestHighlight).message
              as RequestHighlight;
      expect(highlight.time, isNull);
      expect(received.where((m) => m.message is NotifySelection), isEmpty);
    });

    test('a formal row keeps its stream coordinate and sends no time, even '
        'when its message names one', () async {
      final container = newContainer();
      final row = counterexampleRow();
      final (client, received, _) = await dispatchTo(
        container: container,
        result: TestResult(
          testId: row.testId,
          runId: row.runId,
          status: row.status,
          startedAt: row.startedAt,
          finishedAt: row.finishedAt,
          waveformPath: row.waveformPath,
          failureMessage: 'assertion failed at 220 ns',
          metrics: row.metrics,
        ),
        peerId: 'wavecrux-time-3',
      );
      addTearDown(client.dispose);
      final highlight =
          received.firstWhere((m) => m.message is RequestHighlight).message
              as RequestHighlight;
      expect(highlight.coordinate?.sequenceIndex, 7);
      expect(highlight.time, isNull);
      final notify =
          received.firstWhere((m) => m.message is NotifySelection).message
              as NotifySelection;
      expect(notify.coordinate?.sequenceIndex, 7);
      expect(notify.time, isNull);
    });
  });

  group("DebugInWaveCruxDispatcher — the receiver's acknowledgement", () {
    /// **The bug this group exists for.**
    ///
    /// WaveCrux answers a coordinate it cannot resolve with `honored: true`
    /// plus a `reason` — CXP §9.4's "I opened your file, here is what I could
    /// not do". SimCrux sent the request fire-and-forget, never read the
    /// reply, and reported "Sent to WaveCrux." So the flagship counterexample
    /// hand-off opened a trace, landed nowhere, and said nothing: a silent
    /// no-op assembled out of two halves that each behaved correctly.
    ///
    /// MUTATION: go back to `sendTo` for the request_highlight, or collapse
    /// `dispatchedWithLimitation` into `dispatched`, and these go red.
    Future<DebugInWaveCruxResult> dispatchWithAck({
      required String peerId,
      bool ackHonored = true,
      String? ackReason,
      bool ack = true,
      Duration ackTimeout = const Duration(seconds: 5),
    }) async {
      final container = simcruxCxpRuntimeContainer(
        manifestDirectory: manifests,
      );
      final runtime = await runningCxpRuntime(container);
      final client = LocalCxpClient(
        selfIdentity: PeerIdentity(
          peerId: peerId,
          productName: 'wavecrux',
          productVersion: '0.1.0',
        ),
      );
      await client.connect(
        host: '127.0.0.1',
        port: runtime.boundPort!,
        token: cxpProcessAuthToken,
      );
      addTearDown(client.dispose);
      final handshook = await pollUntil(
        () => runtime.peers.any((p) => p.peerId == peerId),
      );
      expect(handshook, isTrue);
      if (ack) {
        addTearDown(
          autoAckHighlights(
            client,
            honored: ackHonored,
            reason: ackReason,
          ).cancel,
        );
      }
      return await container
          .read(debugInWaveCruxDispatcherProvider)
          .dispatch(
            waveformPath: waveformFile.path,
            displayName: 'insn_sub_ch0',
            ackTimeout: ackTimeout,
          );
    }

    test('an honoured ack carrying a reason is NOT reported as a clean '
        'success, and the reason survives to the caller', () async {
      const declined =
          'the loaded trace has no uniform step grid, so a bounded-proof '
          'step cannot be converted to a time';
      final result = await dispatchWithAck(
        peerId: 'wavecrux-ack-partial',
        ackReason: declined,
      );
      expect(result.outcome, DebugInWaveCruxOutcome.dispatchedWithLimitation);
      // Verbatim: only the receiver knows what it found in the trace, so the
      // string is passed through rather than mapped onto a local message.
      expect(result.reason, declined);
    });

    test('an ack with no reason is a clean success', () async {
      final result = await dispatchWithAck(peerId: 'wavecrux-ack-clean');
      expect(result.outcome, DebugInWaveCruxOutcome.dispatched);
      expect(result.reason, isNull);
    });

    test('an empty reason is treated as no reason', () async {
      // A peer that sets `reason: ""` has said nothing; showing the user an
      // empty explanation would be worse than the plain success it is.
      final result = await dispatchWithAck(
        peerId: 'wavecrux-ack-empty',
        ackReason: '',
      );
      expect(result.outcome, DebugInWaveCruxOutcome.dispatched);
    });

    test(
      'honored:false is reported as rejected, with the peer’s reason',
      () async {
        final result = await dispatchWithAck(
          peerId: 'wavecrux-ack-refused',
          ackHonored: false,
          ackReason: 'wavecrux opens only waveform artifacts',
        );
        expect(result.outcome, DebugInWaveCruxOutcome.rejected);
        expect(result.reason, 'wavecrux opens only waveform artifacts');
      },
    );

    test(
      'a peer that never acks is unacknowledged, never dispatched',
      () async {
        final result = await dispatchWithAck(
          peerId: 'wavecrux-ack-mute',
          ack: false,
          ackTimeout: const Duration(milliseconds: 200),
        );
        expect(result.outcome, DebugInWaveCruxOutcome.unacknowledged);
        expect(result.reason, isNull);
      },
    );
  });
}

/// The signals WaveCrux places on its canvas for [suggested], in order, given
/// a dump whose signals are [fullPaths].
///
/// The receiver's rule, not ours: a transcription of WaveCrux's
/// `resolveSuggestedSignals`, `_resolveSuggestion` and `_globToRegExp`
/// (wavecrux 8637db5e, lib/services/remote/cxp/cxp_inbound_handlers.dart,
/// lines 1222 to 1283), with the full path standing in for the variable. The
/// oracle for the hint tests above, so they say what lands on the canvas
/// rather than restating the sender's strings.
List<String> _waveCruxCanvas(List<String> suggested, List<String> fullPaths) {
  final resolved = <String>[];
  final seen = <String>{};
  for (final wanted in suggested) {
    final Iterable<String> matches;
    if (wanted.endsWith('.*')) {
      final prefix = wanted.substring(0, wanted.length - 2);
      matches = fullPaths.where((v) => v == prefix || v.startsWith('$prefix.'));
    } else if (wanted.contains('*')) {
      final buf = StringBuffer('^');
      for (var i = 0; i < wanted.length; i++) {
        final ch = wanted[i];
        buf.write(ch == '*' ? '.*' : RegExp.escape(ch));
      }
      buf.write(r'$');
      final pattern = RegExp(buf.toString());
      matches = fullPaths.where(pattern.hasMatch);
    } else {
      matches = fullPaths.where((v) => v == wanted);
    }
    for (final v in matches) {
      if (seen.add(v)) resolved.add(v);
    }
  }
  return resolved;
}
