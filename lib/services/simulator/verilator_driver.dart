// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:crux_io/crux_io.dart' show ProcessStreamDrain;
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/hdl_language.dart';
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/enums/waveform_capture_policy.dart';
import 'package:simcrux/domain/enums/waveform_format.dart';
import 'package:simcrux/domain/interfaces/simulator_driver.dart';
import 'package:simcrux/domain/models/bounded_log_capture.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/services/import/riscv_import_cli.dart'
    show splitCommandLine;
import 'package:simcrux/services/job_scheduler/process_reaper.dart'
    show ReapableProcess;
import 'package:simcrux/services/simulator/execution_seed.dart';
import 'package:simcrux/services/simulator/process_backed_simulator_driver.dart';
import 'package:simcrux/services/simulator/simulator_not_available_exception.dart';

/// One captured Verilator lint diagnostic. Surfaced on the driver's
/// compile stdout / stderr scrape so the inspector pane (and the
/// LintCrux cross-probe) can render them inline.
///
/// Format derived from Verilator's stderr lines, e.g.
/// `%Warning-WIDTH: foo.v:42:7: Bit extraction of var[31:0] requires 32 bits, 33 bits given`
class VerilatorLintWarning {
  /// Creates a [VerilatorLintWarning].
  const VerilatorLintWarning({
    required this.severity,
    required this.code,
    required this.filePath,
    required this.line,
    required this.column,
    required this.message,
  });

  /// `Warning` / `Error` / `Info` (verilator distinguishes via prefix).
  final String severity;

  /// The Verilator lint code (`WIDTH`, `UNUSED`, `LATCH`, …). May be
  /// empty when Verilator emitted a non-tagged diagnostic.
  final String code;

  /// Source file the diagnostic points at.
  final String filePath;

  /// 1-based line number, or 0 when Verilator didn't provide one.
  final int line;

  /// 1-based column number, or 0 when Verilator didn't provide one.
  final int column;

  /// Human-readable message body.
  final String message;
}

/// Runs `pkg-config <args>` and returns its stdout when it exits 0, or null
/// when it is not installed, does not know the package, or does not answer
/// in time. Injected for tests; by default [VerilatorDriver.askPkgConfig]
/// spawns the real one through the driver's process reaper.
typedef PkgConfigRunner =
    Future<String?> Function(
      List<String> args, {
      Map<String, String>? environment,
    });

/// The directories a C++ compiler searches for `lz4.h` without being told,
/// on the hosts SimCrux runs Verilator on. Apple Silicon Homebrew's
/// `/opt/homebrew/include` is deliberately absent: it is not on the
/// compiler's default path, which is simcrux#96.
const List<String> kDefaultLz4HeaderDirs = <String>[
  '/usr/include',
  '/usr/local/include',
];

/// [SimulatorDriver] for [Verilator](https://www.veripool.org/verilator/).
///
/// Verilator translates Verilog/SystemVerilog into C++ that is then
/// compiled into a native executable. The driver runs two processes per
/// test inside the per-test working directory the scheduler allocates:
///
/// 1. compile — one `verilator` invocation that also runs make:
///
///    ```text
///    verilator --cc [--trace-fst [-CFLAGS ..] [-LDFLAGS ..] | --trace]
///      --exe --build -j <j> --Mdir obj_dir
///      --top-module <top> [--timing] -Wall -Wno-fatal [options.args]
///      sim_main.cpp <sources>
///    ```
///
/// 2. run — `./obj_dir/V<top> +verilator+seed+<n>`.
///
/// **Warnings never fail the build.** Verilator treats every warning as
/// fatal unless told otherwise, and `-Wall` adds the style class
/// (`DECLFILENAME`, `UNUSEDSIGNAL`, …) most real RTL trips, so the driver
/// passes `-Wno-fatal`. The warnings are still printed and parsed.
///
/// **Timing.** Verilator 5 rejects a testbench with `#` delays unless it is
/// built with `--timing`, and a timing model has to be driven by an
/// event-driven main loop. The driver reads the major version once per
/// binary, passes `--timing` for 5 and newer, and writes a `sim_main.cpp`
/// that advances time to the model's next event (`eventsPending` /
/// `nextTimeSlot`) on Verilator 5 and by one step on 4.
///
/// **Waveforms.** Under `capture: always` or `on_failure` the build gets
/// `--trace-fst` or `--trace`, and the generated `sim_main.cpp` calls
/// `traceEverOn(true)` before the model is constructed, so a testbench's
/// own `$dumpfile` / `$dumpvars` records from time 0. The driver finds the
/// dump the testbench wrote. On Verilator 5.050 and newer an FST build
/// needs the system lz4 library; see `_planTrace` for how it is found and
/// what happens when it is not (a default format falls back to VCD with a
/// notice, a chosen `format: fst` fails with a message).
///
/// **Extra flags.** `simulators.verilator.options.args` is split like a
/// shell command line and passed after the driver's own flags, so a project
/// can add `-Wno-WIDTH`, `-O3` or `--no-timing`.
///
/// stdout/stderr are streamed through to the driver's event stream so the
/// inspector pane shows compile output alongside simulation output.
///
/// Lint warnings (`%Warning-XYZ:`) emitted during compile are
/// parsed and stashed on [parsedLintWarnings] keyed by test id. The
/// data is captured but not surfaced beyond the log scrape.
///
/// Cancellation: `cancel(testId)` kills whichever stage's subprocess
/// is live, sending SIGTERM first; the scheduler escalates to SIGKILL
/// via the per-driver grace period (see
/// [ProcessBackedSimulatorDriver]).
///
/// Binary unavailability: any missing binary (`verilator`, `make`)
/// surfaces as [SimulatorNotAvailableException], converted by the
/// scheduler into a clear `unknown` status with a remediation hint.
class VerilatorDriver extends ProcessBackedSimulatorDriver {
  /// Creates a [VerilatorDriver].
  ///
  /// [launcher] is injected for tests.
  VerilatorDriver({
    super.launcher,
    super.reaper,
    this.verilatorBinary = 'verilator',
    this.makeBinary = 'make',
    this.makeJobs = 1,
    super.killGrace,
    PkgConfigRunner? pkgConfig,
    this.pkgConfigBinary = 'pkg-config',
    this.pkgConfigTimeout = const Duration(seconds: 5),
    this.lz4HeaderDirs = kDefaultLz4HeaderDirs,
  }) : _pkgConfigOverride = pkgConfig;

  /// Replaces [askPkgConfig]'s real `pkg-config` (tests).
  final PkgConfigRunner? _pkgConfigOverride;

  /// The `pkg-config` executable asked for the lz4 compiler and linker
  /// flags an FST build needs on Verilator 5.050 and newer.
  final String pkgConfigBinary;

  /// How long `pkg-config` may take before it is reaped and treated as
  /// having no answer.
  final Duration pkgConfigTimeout;

  /// Directories searched for `lz4.h` when `pkg-config` cannot answer,
  /// after the ones the `CPATH` family names. A header found there needs
  /// no extra flags: the compiler finds it on its own.
  final List<String> lz4HeaderDirs;

  /// The `verilator` executable name. Resolved via [SimulatorBinaryConfig].
  final String verilatorBinary;

  /// The `make` executable name. Verilator emits a Makefile we then
  /// build.
  final String makeBinary;

  /// `make -j` value. Default `1` to keep test-time IO predictable;
  /// callers can override via a per-project setting in a later phase.
  final int makeJobs;

  /// Lint warnings captured by the most recent compile, keyed by
  /// `TestSpec.id`. Exposed for tests and for the inspector pane.
  ///
  /// Cleared at the start of each `compile()` invocation for the
  /// matching test id.
  final Map<String, List<VerilatorLintWarning>> parsedLintWarnings =
      <String, List<VerilatorLintWarning>>{};

  /// Verilator's version per resolved binary, probed once.
  final Map<String, Future<_VerilatorVersion?>> _versionByBinary =
      <String, Future<_VerilatorVersion?>>{};

  @override
  String get id => 'verilator';

  @override
  String get displayName => 'Verilator';

  @override
  SimulatorCapabilities get capabilities => SimulatorCapabilities(
    supportedLanguages: const {
      HdlLanguage.verilog,
      HdlLanguage.systemVerilog,
    },
    supportsVcd: true,
    supportsFst: true,
    supportsCocotb: true,
    requiresSeparateCompileStep: true,
    emitsStructuredOutput: false,
  );

  @override
  Future<String?> detectVersion(SimulatorBinaryConfig config) {
    // Verilator prints e.g. "Verilator 5.022 YYYY-MM-DD rev v5.022".
    return detectVersionOf(resolveBinary(config, verilatorBinary));
  }

  @override
  Future<CompileResult> compile(CompileRequest request) async {
    final verilator = resolveBinary(request.binaryConfig, verilatorBinary);
    final make = resolveBinary(request.binaryConfig, makeBinary);
    final wd = request.workingDirectory;
    parsedLintWarnings.remove(request.test.id);
    final lintBuf = <VerilatorLintWarning>[];

    final version = await _versionByBinary.putIfAbsent(
      verilator,
      () => _probeVersion(verilator),
    );
    final major = version?.major;

    // Bounded line-by-line capture (scheduler-supplied when running
    // inside a regression) — a chatty compile step cannot grow an
    // unbounded buffer before the result string is materialized.
    final stdoutCapture = request.stdoutCapture ?? BoundedLogCapture();
    final stderrCapture = request.stderrCapture ?? BoundedLogCapture();

    final environment = augmentEnvironment(request.binaryConfig.extraEnv);
    final trace = await _planTrace(
      request.test,
      version,
      environment: environment,
      extraEnv: request.binaryConfig.extraEnv,
    );
    if (trace.refusal case final refusal?) {
      // A format the project chose that this host cannot build: say so
      // rather than hand Verilator a build that dies in the C++ compiler,
      // and never swap the format behind the user's back.
      stderrCapture.addLine(refusal);
      parsedLintWarnings[request.test.id] = const <VerilatorLintWarning>[];
      return CompileResult(
        success: false,
        artifactPath: null,
        stdout: stdoutCapture.text,
        stderr: stderrCapture.text,
      );
    }
    if (trace.notice case final notice?) stdoutCapture.addLine(notice);

    final args = <String>[
      '--cc',
      ...trace.args,
      '--exe',
      '--build',
      '-j',
      makeJobs.toString(),
      '--Mdir',
      'obj_dir',
      '--top-module',
      request.test.top,
      // Verilator 5 rejects `#` delays without it (NEEDTIMINGOPT); 4 does
      // not know the flag.
      if (major != null && major >= 5) '--timing',
      '-Wall',
      // Every Verilator warning is fatal by default; a lint finding must not
      // fail a simulation build. Warnings are still printed and parsed.
      '-Wno-fatal',
      ...splitCommandLine(request.binaryConfig.options['args'] ?? ''),
      for (final inc in request.test.includeDirs) '+incdir+$inc',
      for (final entry in request.test.defines.entries)
        '+define+${entry.key}=${entry.value}',
      // Per-instance simulation main shim. Verilator's --exe mode needs
      // a C++ main; we ship the standard template alongside the
      // sources. The shim is auto-generated below in the wd before
      // launch.
      'sim_main.cpp',
      ...request.test.sources,
    ];

    await _writeSimMain(wd, request.test.top);

    try {
      final process = await reaper.spawnGrouped(
        verilator,
        args,
        environment: environment,
        workingDirectory: wd,
      );
      trackProcess(request.test.id, process);

      // Both pipes to end-of-file, bounded: a `--build` whose make left a
      // child holding the pipe used to hold this compile open with it.
      final drains = <ProcessStreamDrain<String>>[
        ProcessStreamDrain<String>(process.stdout, (line) {
          stdoutCapture.addLine(line);
          final warning = _parseLintLine(line);
          if (warning != null) lintBuf.add(warning);
        }),
        ProcessStreamDrain<String>(process.stderr, (line) {
          stderrCapture.addLine(line);
          final warning = _parseLintLine(line);
          if (warning != null) lintBuf.add(warning);
        }),
      ];
      final exit = await process.exitCode;
      await drainCompileOutput(
        exitCode: exit,
        drains: drains,
        process: process,
        stderrCapture: stderrCapture,
        tool: verilator,
      );
      untrackProcess(request.test.id);
      parsedLintWarnings[request.test.id] = List.unmodifiable(lintBuf);

      if (exit != 0) {
        return CompileResult(
          success: false,
          artifactPath: null,
          stdout: stdoutCapture.text,
          stderr: stderrCapture.text,
        );
      }

      // Verilator's `--build` runs make for us. The artifact path is
      // the V<top> executable inside obj_dir.
      final artifact = p.join(wd, 'obj_dir', 'V${request.test.top}');
      if (!File(artifact).existsSync()) {
        stderrCapture.addLine(
          'verilator: expected executable at $artifact missing',
        );
        return CompileResult(
          success: false,
          artifactPath: null,
          stdout: stdoutCapture.text,
          stderr: stderrCapture.text,
        );
      }
      return CompileResult(
        success: true,
        artifactPath: artifact,
        stdout: stdoutCapture.text,
        stderr: stderrCapture.text,
      );
    } on ProcessException catch (e) {
      untrackProcess(request.test.id);
      // Distinguish missing make vs missing verilator via the
      // underlying executable name.
      throw SimulatorNotAvailableException(
        simulatorId: id,
        binary: e.executable == make ? make : verilator,
        source: request.binaryConfig.source,
        cause: e,
      );
    } on Object {
      untrackProcess(request.test.id);
      rethrow;
    }
  }

  @override
  Future<void> runExecute(
    ExecuteRequest request,
    StreamController<TestExecutionEvent> controller,
  ) async {
    final artifact =
        request.compileResult?.artifactPath ??
        p.join(request.workingDirectory, 'obj_dir', 'V${request.test.top}');
    final startedAt = DateTime.now().toUtc();

    // Resolve + pass the effective seed via `+verilator+seed+` (Verilator's
    // `$random` seed plusarg); reported via effectiveSeed.
    final effectiveSeed = resolveExecutionSeed(request.test.seed);

    await runProcessStreaming(
      request: request,
      executable: artifact,
      args: <String>['+verilator+seed+$effectiveSeed'],
      environment: request.binaryConfig.extraEnv,
      startedAt: startedAt,
      controller: controller,
      unavailableBinaryLabel: artifact,
      unavailableMessage:
          'verilator artifact $artifact not available (${request.binaryConfig.source})',
      buildFinished: (exitCode, process) async {
        final waveform = await _locateWaveform(request);
        final status = exitCode == 0 ? TestStatus.pass : TestStatus.fail;
        return TestExecutionFinished(
          status: status,
          exitCode: exitCode,
          startedAt: startedAt,
          finishedAt: DateTime.now().toUtc(),
          waveformPath: waveform,
          killSignal: process.killSignal,
          effectiveSeed: effectiveSeed,
        );
      },
    );
  }

  // ── helpers ────────────────────────────────────────────────────────

  /// Reads `verilator --version` ("Verilator 5.050 …") and returns the
  /// version, or null when the probe or the parse fails.
  Future<_VerilatorVersion?> _probeVersion(String verilator) async {
    final banner = await detectVersionOf(verilator);
    if (banner == null) return null;
    final match = RegExp(r'Verilator\s+(\d+)\.(\d+)').firstMatch(banner);
    if (match == null) return null;
    final major = int.tryParse(match.group(1)!);
    final minor = int.tryParse(match.group(2)!);
    if (major == null || minor == null) return null;
    return (
      major: major,
      minor: minor,
      text: '${match.group(1)}.${match.group(2)}',
    );
  }

  /// The trace flags for one compile, and what to tell the user about them.
  ///
  /// From Verilator 5.050 an FST build compiles `fstcpp_writer.cpp`, which
  /// includes `<lz4.h>`; `verilated.mk` links `-llz4` but passes no include
  /// or library path, so the build depends on lz4 being where the compiler
  /// looks. Earlier releases bundle their own compressor and need nothing.
  /// For an FST build on 5.050 or newer, in order:
  ///
  /// 1. `pkg-config liblz4` answers: pass its flags as `-CFLAGS` and
  ///    `-LDFLAGS` (Apple Silicon Homebrew, whose prefix is not on the
  ///    compiler's default path).
  /// 2. `lz4.h` is on `CPATH` / `CPLUS_INCLUDE_PATH` or in a compiler
  ///    default directory ([lz4HeaderDirs]): keep FST, no extra flags.
  /// 3. Neither, and the format is the default: record VCD instead, with a
  ///    notice saying why.
  /// 4. Neither, and the project chose `format: fst`: refuse with a message
  ///    naming lz4 and the workaround. A chosen format is never swapped.
  ///
  /// An unreadable version keeps the flags as they are: whether lz4 is
  /// needed is unknown, and a build that then fails says so itself.
  Future<_TracePlan> _planTrace(
    TestSpec spec,
    _VerilatorVersion? version, {
    required Map<String, String>? environment,
    required Map<String, String> extraEnv,
  }) async {
    final args = _traceArgs(spec);
    if (!args.contains('--trace-fst')) return _TracePlan(args);
    if (version == null || !_fstNeedsSystemLz4(version)) {
      return _TracePlan(args);
    }
    final cflags = await askPkgConfig(const <String>[
      '--cflags',
      'liblz4',
    ], environment: environment);
    if (cflags != null) {
      final libs = await askPkgConfig(const <String>[
        '--libs',
        'liblz4',
      ], environment: environment);
      if (libs != null) {
        final c = cflags.trim();
        final l = libs.trim();
        return _TracePlan(<String>[
          ...args,
          if (c.isNotEmpty) ...<String>['-CFLAGS', c],
          if (l.isNotEmpty) ...<String>['-LDFLAGS', l],
        ]);
      }
    }
    if (_lz4HeaderVisible(extraEnv)) return _TracePlan(args);
    if (!spec.waveform.formatIsExplicit) {
      return _TracePlan(
        const <String>['--trace'],
        notice:
            'simcrux: Verilator ${version.text} writes FST through the lz4 '
            'library, which was not found (pkg-config liblz4, or lz4.h on '
            'CPATH). Recording this waveform as VCD instead. Install lz4 to '
            'record FST, or set `format: vcd` in the waveform section to '
            'choose VCD.',
      );
    }
    return _TracePlan(
      const <String>[],
      refusal:
          '%Error: simcrux: waveform format fst needs the lz4 library with '
          'Verilator ${version.text}, and lz4 was not found (pkg-config '
          'liblz4, or lz4.h on CPATH). Install lz4 and pkg-config (Homebrew: '
          '`brew install lz4 pkg-config`), or make lz4 visible to the C++ '
          'compiler, for example CPATH=/opt/homebrew/include and '
          'LIBRARY_PATH=/opt/homebrew/lib, or set `format: vcd` in the '
          'waveform section.',
    );
  }

  /// Runs `pkg-config <args>` (the [PkgConfigRunner] contract): [pkgConfigBinary]
  /// spawned through the driver's process reaper under [environment] (merged
  /// over this process's environment, so `PKG_CONFIG_PATH` is respected),
  /// its stdout when it exits 0, null when it cannot start, exits non-zero,
  /// or outlives [pkgConfigTimeout] (then its tree is reaped).
  @visibleForTesting
  Future<String?> askPkgConfig(
    List<String> args, {
    Map<String, String>? environment,
  }) async {
    final override = _pkgConfigOverride;
    if (override != null) {
      return await override(args, environment: environment);
    }
    final ReapableProcess process;
    try {
      process = await reaper.spawnGrouped(
        pkgConfigBinary,
        args,
        environment: environment,
      );
    } on Object {
      return null;
    }
    // Both pipes drain from the start, so the child never blocks on a full
    // pipe while the exit code is awaited.
    final stdout = process.stdout.toList();
    unawaited(process.stderr.drain<void>().catchError((Object _) {}));
    try {
      final exit = await process.exitCode.timeout(pkgConfigTimeout);
      if (exit != 0) return null;
      return (await stdout).join('\n');
    } on TimeoutException {
      stdout.ignore();
      unawaited(reaper.terminateTree(process, grace: killGrace));
      return null;
    } on Object {
      stdout.ignore();
      return null;
    }
  }

  /// Verilator 5.050 and newer build FST against the system lz4.
  static bool _fstNeedsSystemLz4(_VerilatorVersion v) =>
      v.major > 5 || (v.major == 5 && v.minor >= 50);

  /// True when `lz4.h` sits in a directory the C++ compiler searches
  /// without being told: one named by `CPATH` or `CPLUS_INCLUDE_PATH`
  /// (from [extraEnv] when it sets them, else this process's environment,
  /// which the compile inherits), or one of [lz4HeaderDirs].
  bool _lz4HeaderVisible(Map<String, String> extraEnv) {
    final separator = Platform.isWindows ? ';' : ':';
    final dirs = <String>[
      for (final key in const <String>['CPATH', 'CPLUS_INCLUDE_PATH'])
        ...(extraEnv[key] ?? Platform.environment[key] ?? '').split(separator),
      ...lz4HeaderDirs,
    ];
    for (final dir in dirs) {
      if (dir.isEmpty) continue;
      if (File(p.join(dir, 'lz4.h')).existsSync()) return true;
    }
    return false;
  }

  List<String> _traceArgs(TestSpec spec) {
    final policy = spec.waveform;
    switch (policy.capture) {
      case WaveformCapturePolicy.onDemand:
      case WaveformCapturePolicy.never:
        return const <String>[];
      case WaveformCapturePolicy.always:
      case WaveformCapturePolicy.onFailure:
        return policy.format == WaveformFormat.fst
            ? const <String>['--trace-fst']
            : const <String>['--trace'];
    }
  }

  Future<void> _writeSimMain(String wd, String top) async {
    final path = p.join(wd, 'sim_main.cpp');
    final file = File(path);
    if (file.existsSync()) return;
    const tracePragma = '''
#if VM_TRACE
# include <verilated_fst_c.h>
# include <verilated_vcd_c.h>
#endif
''';
    final body =
        '''
// Auto-generated by simcrux VerilatorDriver. Mirrors Verilator's
// stock sim_main template — runs until the test signals \$finish.
#include <cstdio>
#include <memory>
#include <verilated.h>
#include "V$top.h"
$tracePragma

int main(int argc, char** argv) {
  const std::unique_ptr<VerilatedContext> ctx{new VerilatedContext};
  ctx->commandArgs(argc, argv);
  // Before the model exists, so a testbench's own \$dumpfile / \$dumpvars
  // can open its dump at time 0.
#if VM_TRACE
  ctx->traceEverOn(true);
#endif
  const std::unique_ptr<V$top> top{new V$top{ctx.get()}};
#if defined(VERILATOR_VERSION_INTEGER) && VERILATOR_VERSION_INTEGER >= 5000000
  // Verilator 5: advance straight to the next scheduled event, which is
  // what a --timing model needs.
  while (!ctx->gotFinish()) {
    top->eval();
    if (!top->eventsPending()) break;
    ctx->time(top->nextTimeSlot());
  }
  if (!ctx->gotFinish()) {
    // Nothing is left to happen and the testbench never called \$finish.
    // Report it rather than exit 0, which would read as a pass.
    top->final();
    fprintf(stderr, "%%Error: simcrux sim_main: simulation ran out of events "
                    "before \$finish\\n");
    return 1;
  }
#else
  while (!ctx->gotFinish()) {
    top->eval();
    ctx->timeInc(1);
  }
#endif
  top->final();
  return 0;
}
''';
    await file.writeAsString(body);
  }

  Future<String?> _locateWaveform(ExecuteRequest request) async {
    final policy = request.test.waveform;
    if (policy.capture == WaveformCapturePolicy.never) return null;
    final wd = Directory(request.workingDirectory);
    if (!wd.existsSync()) return null;
    final candidates = <FileSystemEntity>[];
    for (final entity in wd.listSync(recursive: true)) {
      if (entity is! File) continue;
      final ext = p.extension(entity.path).toLowerCase();
      if (ext == '.fst' || ext == '.vcd') {
        candidates.add(entity);
      }
    }
    if (candidates.isEmpty) return null;
    candidates.sort(
      (a, b) => b.statSync().modified.compareTo(a.statSync().modified),
    );
    return candidates.first.path;
  }

  static final RegExp _lintLine = RegExp(
    r'^%(Warning|Error|Info)(?:-([A-Z][A-Z0-9_]*))?:\s*(.+?):(\d+):(\d+):\s*(.*)$',
  );
  static final RegExp _lintLineNoLoc = RegExp(
    r'^%(Warning|Error|Info)(?:-([A-Z][A-Z0-9_]*))?:\s*(.+)$',
  );

  /// Parses one Verilator stderr / stdout line into a
  /// [VerilatorLintWarning], returning null when the line is not a
  /// lint diagnostic. Recognized formats (verilator >=4.0):
  ///
  /// - `%Warning-WIDTH: file.v:42:7: Bit extraction…`
  /// - `%Error: file.v:42:7: Syntax error…`
  /// - `%Warning-UNUSED: Signal foo unused`  (no location)
  VerilatorLintWarning? _parseLintLine(String line) {
    final match = _lintLine.firstMatch(line);
    if (match != null) {
      return VerilatorLintWarning(
        severity: match.group(1)!,
        code: match.group(2) ?? '',
        filePath: match.group(3)!,
        line: int.tryParse(match.group(4)!) ?? 0,
        column: int.tryParse(match.group(5)!) ?? 0,
        message: match.group(6)!.trim(),
      );
    }
    final fallback = _lintLineNoLoc.firstMatch(line);
    if (fallback != null) {
      return VerilatorLintWarning(
        severity: fallback.group(1)!,
        code: fallback.group(2) ?? '',
        filePath: '',
        line: 0,
        column: 0,
        message: fallback.group(3)!.trim(),
      );
    }
    return null;
  }
}

/// A parsed `verilator --version`: "Verilator 5.052 …" is 5, 52, "5.052".
typedef _VerilatorVersion = ({int major, int minor, String text});

/// The trace flags one compile passes, plus either a [notice] for the log
/// (a default format changed) or a [refusal] (a chosen format this host
/// cannot build; the compile does not run).
class _TracePlan {
  const _TracePlan(this.args, {this.notice, this.refusal});

  final List<String> args;
  final String? notice;
  final String? refusal;
}
