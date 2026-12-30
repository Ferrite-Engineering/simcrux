// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'package:crux_cxp/crux_cxp.dart';
import 'package:crux_cxp_ui/crux_cxp_ui.dart' show crossProbeElementFor;
import 'package:crux_telemetry/crux_telemetry.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/models/dashboard_row.dart';
import 'package:simcrux/domain/models/test_result.dart';
import 'package:simcrux/features/remote/services/cross_probe_selection.dart';
import 'package:simcrux/features/remote/services/debug_in_wavecrux_dispatcher.dart';
import 'package:simcrux/services/simulator/sby_driver.dart';

import '../../../support/recording_telemetry_service.dart';

// The counterexample hand-off for a general `sby` row: the row's trace goes
// to WaveCrux through the shared cross-probe layer as a `source` element,
// with the `formal.trace_step` coordinate the row can state (none when no
// property states a step) and never a `signal` candidate, which WaveCrux
// would prefer to the trace; "Show in NetCrux" sends the failing property's
// signal with its `formal.` keys; and the hand-off's counter says the row
// was a formal one.

TestResult _sbyRow({String? trace, String tool = 'sby'}) => TestResult(
  testId: 'proofs/handshake_bug',
  runId: 'r',
  status: TestStatus.fail,
  startedAt: DateTime.utc(2026, 10),
  finishedAt: DateTime.utc(2026, 10),
  waveformPath: trace,
  metrics: <String, String>{
    SbyDriver.kMetricTool: tool,
    SbyDriver.kMetricVerdict: 'FAIL',
    SbyDriver.kMetricMode: 'prove',
  },
);

/// [base] with a failing assertion at `fifo.sv:38`, reading [reads] when
/// given.
TestResult _withProperty(TestResult base, {String? reads}) => TestResult(
  testId: base.testId,
  runId: 'r',
  status: TestStatus.fail,
  startedAt: DateTime.utc(2026, 10),
  finishedAt: DateTime.utc(2026, 10),
  waveformPath: base.waveformPath,
  metrics: <String, String>{
    ...base.metrics,
    'formal.property.0.kind': 'ASSERT',
    'formal.property.0.location': 'fifo.sv:38.3-38.9',
    'formal.property.0.status': 'counterexample',
    'formal.property.0.label': 'a_never_over',
    'formal.property.0.reads': ?reads,
  },
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues(<String, Object>{}));

  group('Cross-probe Selection on an sby row', () {
    test('offers the counterexample trace as a source element', () {
      final selection = crossProbeSelectionForRow(
        DashboardRow(
          suiteName: 'proofs',
          testName: 'handshake_bug',
          simulatorId: SbyDriver.kId,
          result: _sbyRow(trace: '/work/prove_bug/engine_0/trace.vcd'),
        ),
      );
      expect(
        selection.candidates,
        contains(
          const ElementId(
            kind: ElementKind.source,
            path: '/work/prove_bug/engine_0/trace.vcd',
          ),
        ),
      );
    });

    test('carries the element only: no stream coordinate', () {
      final selection = crossProbeSelectionForRow(
        DashboardRow(
          suiteName: 'proofs',
          testName: 'handshake_bug',
          simulatorId: SbyDriver.kId,
          result: _sbyRow(trace: '/work/prove_bug/engine_0/trace.vcd'),
        ),
      );
      expect(
        selection.metadata.keys.where((k) => k.contains('stream')),
        isEmpty,
      );
    });

    test('a failing property with a stated step: the coordinate rides the '
        'selection, WaveCrux gets the trace, and no candidate is a signal', () {
      const trace = '/work/prove_bug/engine_0/trace.vcd';
      final result = TestResult(
        testId: 'proofs/handshake_bug',
        runId: 'r',
        status: TestStatus.fail,
        startedAt: DateTime.utc(2026, 10),
        finishedAt: DateTime.utc(2026, 10),
        waveformPath: trace,
        metrics: <String, String>{
          ..._sbyRow().metrics,
          'formal.property.0.kind': 'ASSERT',
          'formal.property.0.location': 'handshake_imm.sv:45.15-45.38',
          'formal.property.0.status': 'counterexample',
          'formal.property.0.step': '6',
          'formal.property.0.trace': 'engine_0/trace.vcd',
          'formal.property.0.reads': 'handshake.f_wait,handshake.rst',
        },
      );
      final selection = crossProbeSelectionForRow(
        DashboardRow(
          suiteName: 'proofs',
          testName: 'handshake_bug',
          simulatorId: SbyDriver.kId,
          result: result,
        ),
        designId: 'd1',
      );
      expect(selection.coordinate?.streamId, 'formal.trace_step');
      expect(selection.coordinate?.sequenceIndex, 6);
      expect(selection.metadata['formal.property_kind'], 'assert');
      expect(selection.metadata[cxpDesignIdMetadataKey], 'd1');
      expect(
        selection.candidates.where((c) => c.kind == ElementKind.signal),
        isEmpty,
      );
      expect(
        crossProbeElementFor(
          selection,
          const PeerIdentity(
            peerId: 'wavecrux-1-1',
            productName: 'wavecrux',
            productVersion: '1.2.0',
          ),
        ),
        const ElementId(kind: ElementKind.source, path: trace),
      );

      // "Show in NetCrux": each signal the property reads, nearest first,
      // with the keys that make NetCrux draw its fan-in; the property itself
      // last.
      final attempts = formalShowInNetCruxAttempts(result, designId: 'd1');
      expect(
        [for (final a in attempts) a.candidates.single],
        const <ElementId>[
          ElementId(kind: ElementKind.signal, path: 'handshake.f_wait'),
          ElementId(kind: ElementKind.signal, path: 'handshake.rst'),
          ElementId(kind: ElementKind.property, path: 'handshake_imm.sv:45'),
        ],
      );
      for (final attempt in attempts) {
        expect(attempt.metadata['formal.property_kind'], 'assert');
        expect(attempt.metadata[cxpDesignIdMetadataKey], 'd1');
      }
      const netcruxPeer = PeerIdentity(
        peerId: 'netcrux-1-1',
        productName: 'netcrux',
        productVersion: '1.2.0',
      );
      expect(
        [
          for (final a in attempts) crossProbeElementFor(a, netcruxPeer)!.kind,
        ],
        const <ElementKind>[
          ElementKind.signal,
          ElementKind.signal,
          ElementKind.property,
        ],
      );
    });

    test('Show in NetCrux without a known signal sends the property', () {
      final result = _sbyRow(trace: '/w/engine_0/trace.vcd');
      expect(formalShowInNetCruxAttempts(result), isEmpty);
      expect(formalShowInNetCruxSignals(result), isEmpty);
      final withProperty = _withProperty(result);
      final attempts = formalShowInNetCruxAttempts(withProperty);
      expect(
        attempts.single.candidates.single,
        const ElementId(kind: ElementKind.property, path: 'fifo.sv:38'),
      );
      expect(attempts.single.metadata['formal.property_label'], 'a_never_over');
    });

    test('Show in NetCrux offers every signal the property reads, once, '
        'for a signal that exists only under ifdef FORMAL', () {
      // `f_wait` is declared under `ifdef FORMAL`: SymbiYosys reads the file
      // with FORMAL defined and so the property reads it, but NetCrux reads
      // it without, so its netlist has no `f_wait`. The run records the
      // property's reads, and a peer that lacks the first one needs the rest.
      final result = _withProperty(
        _sbyRow(trace: '/w/engine_0/trace.vcd'),
        reads:
            ' handshake_imm.f_wait,handshake_imm.valid,, '
            'handshake_imm.f_wait,handshake_imm.ready',
      );
      expect(formalShowInNetCruxSignals(result), const <String>[
        'handshake_imm.f_wait',
        'handshake_imm.valid',
        'handshake_imm.ready',
      ]);
      final attempts = formalShowInNetCruxAttempts(result);
      expect(attempts, hasLength(4));
      expect(attempts.every((a) => a.candidates.length == 1), isTrue);
      expect(attempts.last.candidates.single.kind, ElementKind.property);
    });

    group('Show in NetCrux tries the design under test before the '
        'reference model', () {
      // A riscv-formal-style check is written `assert(spec_X == X)`: the
      // ISA model (`isa_spec`, whose outputs are `spec_*`) on one side, the
      // core's RISC-V Formal Interface (`rvfi_*`) on the other. Yosys records
      // the model's side first, so in recorded order the first signal NetCrux
      // accepts is the model's and the fan-in lands in the ISA model, not in
      // the core where the bug is.
      List<ElementId> tried(String reads) => <ElementId>[
        for (final a in formalShowInNetCruxAttempts(
          _withProperty(_sbyRow(trace: '/w/engine_0/trace.vcd'), reads: reads),
        ))
          a.candidates.single,
      ];
      const property = ElementId(
        kind: ElementKind.property,
        path: 'fifo.sv:38',
      );
      ElementId signal(String path) =>
          ElementId(kind: ElementKind.signal, path: path);

      test('assert(spec_pc_wdata == rvfi_pc_wdata) tries rvfi_pc_wdata '
          'first', () {
        // The order sby recorded for CV32E40P's pc_fwd check.
        expect(tried('spec_pc_wdata,rvfi_pc_wdata'), <ElementId>[
          signal('rvfi_pc_wdata'),
          signal('spec_pc_wdata'),
          property,
        ]);
      });

      test('spec_trap goes last; reads of the check itself sit between, each '
          'class in recorded order', () {
        expect(
          tried('spec_trap,rvfi_trap,check,rvfi_valid,spec_valid'),
          <ElementId>[
            signal('rvfi_trap'),
            signal('rvfi_valid'),
            signal('check'),
            signal('spec_trap'),
            signal('spec_valid'),
            property,
          ],
        );
      });

      test('a flattened check: reads under the model instance go last, a '
          'bit select does not hide the name', () {
        expect(
          tried(
            'checker_inst.isa_spec.insn_imm,'
            'checker_inst.spec_rd_wdata[31:0],'
            'checker_inst.insn_order,'
            'checker_inst.rvfi_rd_wdata[31:0]',
          ),
          <ElementId>[
            signal('checker_inst.rvfi_rd_wdata[31:0]'),
            signal('checker_inst.insn_order'),
            signal('checker_inst.isa_spec.insn_imm'),
            signal('checker_inst.spec_rd_wdata[31:0]'),
            property,
          ],
        );
      });

      test('each read is classed by its own name and scopes', () {
        const expected = <String, FormalReadClass>{
          'rvfi_pc_wdata': FormalReadClass.designUnderTest,
          'wrapper.RVFI_VALID': FormalReadClass.designUnderTest,
          'spec_trap': FormalReadClass.referenceModel,
          'Spec_Valid[0]': FormalReadClass.referenceModel,
          'isa_spec.insn_imm': FormalReadClass.referenceModel,
          'spec.next_pc': FormalReadClass.referenceModel,
          'spec_model.alu_out': FormalReadClass.referenceModel,
          // Under the model instance wins over the interface name.
          'checker_inst.isa_spec.rvfi_insn': FormalReadClass.referenceModel,
          'checker_inst.insn_order': FormalReadClass.checkScope,
          'handshake.f_wait': FormalReadClass.checkScope,
          'inspect_q': FormalReadClass.checkScope,
          'specular': FormalReadClass.checkScope,
          'rvfi.valid': FormalReadClass.checkScope,
        };
        expected.forEach((read, cls) {
          expect(formalReadClass(read), cls, reason: read);
        });
      });

      test('the order is stable within a class and drops nothing', () {
        const reads = <String>[
          'spec_a',
          'x',
          'rvfi_b',
          'isa_spec.c',
          'y',
          'rvfi_d',
        ];
        expect(formalReadsInNetCruxOrder(reads), const <String>[
          'rvfi_b',
          'rvfi_d',
          'x',
          'y',
          'spec_a',
          'isa_spec.c',
        ]);
      });

      test('a property with no model or interface reads keeps the recorded '
          'order exactly', () {
        // Names that contain "spec" or "rvfi" but are neither a `spec_`
        // or `rvfi_` signal nor under a model instance.
        const reads = <String>[
          'fifo.inspect_q',
          'fifo.u_respec.count',
          'fifo.full',
          'fifo.x_spec_y',
          'fifo.my_rvfi_bus',
          'fifo.wr_en',
        ];
        expect(tried(reads.join(',')), <ElementId>[
          for (final r in reads) signal(r),
          property,
        ]);
      });
    });

    test('a row without a trace offers no source', () {
      final selection = crossProbeSelectionForRow(
        DashboardRow(
          suiteName: 'proofs',
          testName: 'undecided',
          simulatorId: SbyDriver.kId,
          result: _sbyRow(),
        ),
      );
      expect(
        selection.candidates.where((c) => c.kind == ElementKind.source),
        isEmpty,
      );
    });
  });

  group('debug_in_wavecrux.used names the kind of row', () {
    late RecordingTelemetryService telemetry;
    late ProviderContainer container;

    setUp(() {
      telemetry = RecordingTelemetryService();
      container = ProviderContainer(
        overrides: [telemetryServiceProvider.overrideWithValue(telemetry)],
      );
    });
    tearDown(() => container.dispose());

    Future<Map<String, Object?>> dispatch(TestResult? result) async {
      await container
          .read(debugInWaveCruxDispatcherProvider)
          .dispatch(waveformPath: null, result: result);
      return telemetry.named('debug_in_wavecrux.used').last.properties;
    }

    test('formal for an sby row', () async {
      expect(await dispatch(_sbyRow()), <String, Object?>{
        'outcome': 'no_waveform',
        'origin': 'formal',
      });
    });

    test('eqy for an equivalence row', () async {
      expect((await dispatch(_sbyRow(tool: 'eqy')))['origin'], 'eqy');
    });

    test('test for a simulation row, or no row', () async {
      expect((await dispatch(null))['origin'], 'test');
      expect(
        (await dispatch(
          TestResult(
            testId: 'unit/alu',
            runId: 'r',
            status: TestStatus.pass,
            startedAt: DateTime.utc(2026),
            finishedAt: DateTime.utc(2026),
          ),
        ))['origin'],
        'test',
      );
    });
  });
}
