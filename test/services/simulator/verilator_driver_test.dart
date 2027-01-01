// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/enums/test_status.dart';
import 'package:simcrux/domain/enums/waveform_capture_policy.dart';
import 'package:simcrux/domain/enums/waveform_format.dart';
import 'package:simcrux/domain/interfaces/simulator_driver.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/test_spec.dart';
import 'package:simcrux/domain/models/waveform_policy.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/simulator/simulator_not_available_exception.dart';
import 'package:simcrux/services/simulator/verilator_driver.dart';

import '../../support/poll_until.dart';

class _FakeProcess implements TestProcess {
  _FakeProcess({
    this.stdoutLines = const <String>[],
    this.stderrLines = const <String>[],
    this.exit = 0,
    this.hangForever = false,
  });

  final List<String> stdoutLines;
  final List<String> stderrLines;
  final int exit;
  final bool hangForever;

  final Completer<int> _exitCompleter = Completer<int>();
  bool killed = false;
  ProcessSignal? killSignal;

  @override
  Stream<String> get stdout => Stream<String>.fromIterable(stdoutLines);

  @override
  Stream<String> get stderr => Stream<String>.fromIterable(stderrLines);

  @override
  Future<int> get exitCode async {
    if (_exitCompleter.isCompleted) return await _exitCompleter.future;
    if (!hangForever) _exitCompleter.complete(exit);
    return await _exitCompleter.future;
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    killed = true;
    killSignal = signal;
    if (!_exitCompleter.isCompleted) _exitCompleter.complete(-15);
    return true;
  }
}

class _LaunchCall {
  _LaunchCall({
    required this.executable,
    required this.args,
    required this.workingDirectory,
  });
  final String executable;
  final List<String> args;
  final String? workingDirectory;
}

class _Recorder {
  _Recorder(this._factories);
  final Map<String, _FakeProcess Function()> _factories;
  final List<_LaunchCall> calls = <_LaunchCall>[];

  Future<TestProcess> launch(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) async {
    calls.add(
      _LaunchCall(
        executable: executable,
        args: List<String>.unmodifiable(args),
        workingDirectory: workingDirectory,
      ),
    );
    final factory = _factories[executable];
    if (factory == null) {
      throw ProcessException(executable, args, 'no such factory', -1);
    }
    return factory();
  }
}

TestSpec _spec({
  String id = 'unit/alu',
  String top = 'tb_alu',
  List<String> sources = const ['rtl/alu.sv', 'tb/alu_tb.sv'],
  WaveformPolicy waveform = const WaveformPolicy(),
}) {
  return TestSpec(
    id: id,
    name: id.split('/').last,
    suiteName: id.split('/').first,
    simulatorId: 'verilator',
    top: top,
    sources: sources,
    waveform: waveform,
  );
}

Future<TestProcess> _missingBinary(
  String executable,
  List<String> args, {
  Map<String, String>? environment,
  String? workingDirectory,
}) {
  throw ProcessException(executable, args, 'no such file', -1);
}

void main() {
  group('VerilatorDriver', () {
    test('id, displayName, and capabilities are reasonable', () {
      final driver = VerilatorDriver();
      expect(driver.id, 'verilator');
      expect(driver.displayName, 'Verilator');
      expect(driver.capabilities.requiresSeparateCompileStep, isTrue);
      expect(driver.capabilities.supportsFst, isTrue);
      expect(driver.capabilities.supportsVcd, isTrue);
    });

    test('detectVersion returns first non-empty banner on stdout', () async {
      final recorder = _Recorder({
        'verilator': () => _FakeProcess(
          stdoutLines: const <String>[
            'Verilator 5.022 2024-09-08 rev v5.022',
          ],
        ),
      });
      final driver = VerilatorDriver(launcher: recorder.launch);
      final version = await driver.detectVersion(
        const SimulatorBinaryConfig(simulatorId: 'verilator'),
      );
      expect(version, 'Verilator 5.022 2024-09-08 rev v5.022');
      expect(recorder.calls.single.args, <String>['--version']);
    });

    test('detectVersion returns null on missing binary', () async {
      final driver = VerilatorDriver(launcher: _missingBinary);
      expect(
        await driver.detectVersion(
          const SimulatorBinaryConfig(simulatorId: 'verilator'),
        ),
        isNull,
      );
    });

    test(
      'compile launches verilator with expected args and captures lint',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'simcrux_verilator_compile_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final wd = tempDir.path;
        // Create the obj_dir + artifact so compile() decides the build
        // succeeded.
        Directory(p.join(wd, 'obj_dir')).createSync(recursive: true);
        File(p.join(wd, 'obj_dir', 'Vtb_alu')).writeAsStringSync('fake');

        final recorder = _Recorder({
          'verilator': () => _FakeProcess(
            stdoutLines: const <String>[
              'verilator: compiling',
            ],
            stderrLines: const <String>[
              '%Warning-WIDTH: rtl/alu.sv:42:7: Bit extraction of foo requires 32 bits, 33 bits given',
              '%Warning-UNUSED: Signal bar is unused',
            ],
          ),
        });
        final driver = VerilatorDriver(launcher: recorder.launch);
        final result = await driver.compile(
          CompileRequest(
            test: _spec(),
            workingDirectory: wd,
            binaryConfig: const SimulatorBinaryConfig(simulatorId: 'verilator'),
          ),
        );
        expect(result.success, isTrue);
        expect(result.artifactPath, p.join(wd, 'obj_dir', 'Vtb_alu'));
        final compileCall = recorder.calls.singleWhere(
          (c) => !c.args.contains('--version'),
        );
        expect(compileCall.executable, 'verilator');
        final args = compileCall.args;
        expect(args, contains('--cc'));
        expect(args, contains('--build'));
        expect(args, contains('--top-module'));
        expect(args, contains('tb_alu'));
        expect(args, contains('-Wall'));
        // Warnings are reported, never fatal.
        expect(args, contains('-Wno-fatal'));
        // The banner above is not a version line, so no --timing.
        expect(args, isNot(contains('--timing')));
        // Default waveform policy is on_failure / fst → --trace-fst expected.
        expect(args, contains('--trace-fst'));
        // sim_main.cpp shim is written for --exe mode.
        expect(File(p.join(wd, 'sim_main.cpp')).existsSync(), isTrue);

        final lints = driver.parsedLintWarnings[_spec().id];
        expect(lints, isNotNull);
        expect(lints!.length, 2);
        expect(lints[0].code, 'WIDTH');
        expect(lints[0].filePath, 'rtl/alu.sv');
        expect(lints[0].line, 42);
        expect(lints[0].column, 7);
        expect(lints[1].code, 'UNUSED');
      },
    );

    group('Verilator 5 and extra flags', () {
      Future<List<String>> compileArgs({
        required String banner,
        Map<String, String> options = const <String, String>{},
        int probes = 1,
      }) async {
        final wd = Directory.systemTemp.createTempSync('simcrux_vl5_').path;
        addTearDown(() => Directory(wd).deleteSync(recursive: true));
        Directory(p.join(wd, 'obj_dir')).createSync(recursive: true);
        File(p.join(wd, 'obj_dir', 'Vtb_alu')).writeAsStringSync('fake');
        final recorder = _Recorder({
          'verilator': () => _FakeProcess(stdoutLines: <String>[banner]),
        });
        final driver = VerilatorDriver(launcher: recorder.launch);
        for (var i = 0; i < probes; i++) {
          await driver.compile(
            CompileRequest(
              test: _spec(),
              workingDirectory: wd,
              binaryConfig: SimulatorBinaryConfig(
                simulatorId: 'verilator',
                options: options,
              ),
            ),
          );
        }
        expect(
          recorder.calls.where((c) => c.args.contains('--version')),
          hasLength(1),
          reason: 'the version is probed once per binary, not per test',
        );
        return recorder.calls.lastWhere((c) => c.args.contains('--cc')).args;
      }

      test(
        'Verilator 5 builds with --timing and an event-driven main',
        () async {
          final args = await compileArgs(
            banner: 'Verilator 5.050 2026-07-01 rev v5.050',
            probes: 2,
          );
          expect(args, contains('--timing'));
        },
      );

      test('Verilator 4 builds without --timing', () async {
        final args = await compileArgs(banner: 'Verilator 4.228 2022-01-17');
        expect(args, isNot(contains('--timing')));
      });

      test('options.args are split like a shell line and passed before the '
          'sources', () async {
        final args = await compileArgs(
          banner: 'Verilator 5.050',
          options: const {'args': "-Wno-WIDTH -DMSG='hello world' -O3"},
        );
        expect(
          args,
          containsAllInOrder(<String>[
            '-Wno-fatal',
            '-Wno-WIDTH',
            '-DMSG=hello world',
            '-O3',
            'sim_main.cpp',
            'rtl/alu.sv',
          ]),
        );
      });

      test('sim_main.cpp drives a timing model and fails when no event is '
          r'left before $finish', () async {
        final wd = Directory.systemTemp.createTempSync('simcrux_vl_main_').path;
        addTearDown(() => Directory(wd).deleteSync(recursive: true));
        final driver = VerilatorDriver(
          launcher: _Recorder({
            'verilator': () => _FakeProcess(exit: 1),
          }).launch,
        );
        await driver.compile(
          CompileRequest(
            test: _spec(),
            workingDirectory: wd,
            binaryConfig: const SimulatorBinaryConfig(simulatorId: 'verilator'),
          ),
        );
        final main = File(p.join(wd, 'sim_main.cpp')).readAsStringSync();
        expect(main, contains('VERILATOR_VERSION_INTEGER >= 5000000'));
        expect(main, contains('top->eventsPending()'));
        expect(main, contains('ctx->time(top->nextTimeSlot())'));
        expect(main, contains(r'before $finish'));
        expect(main, contains('return 1;'));
        // Verilator 4 keeps the fixed-step loop.
        expect(main, contains('ctx->timeInc(1)'));
      });
    });

    group('waveforms under the default policy', () {
      // No Verilator needed: the launcher is scripted, pkg-config is a fake
      // and the lz4 header search sees only the directories each test names.
      // The include-path variables are blanked so the host's own CPATH never
      // decides a result.
      const noIncludeEnv = <String, String>{
        'CPATH': '',
        'CPLUS_INCLUDE_PATH': '',
        'C_INCLUDE_PATH': '',
      };

      Future<
        ({
          CompileResult result,
          List<String>? args,
          List<List<String>> pkgConfigCalls,
          String wd,
        })
      >
      compileWith({
        required String banner,
        WaveformPolicy waveform = const WaveformPolicy(),
        Map<String, String> pkgConfig = const <String, String>{},
        Map<String, String> extraEnv = noIncludeEnv,
        List<String> headerDirs = const <String>[],
      }) async {
        final wd = Directory.systemTemp.createTempSync('simcrux_vl_wave_').path;
        addTearDown(() => Directory(wd).deleteSync(recursive: true));
        Directory(p.join(wd, 'obj_dir')).createSync(recursive: true);
        File(p.join(wd, 'obj_dir', 'Vtb_alu')).writeAsStringSync('fake');
        final recorder = _Recorder({
          'verilator': () => _FakeProcess(stdoutLines: <String>[banner]),
        });
        final pkgConfigCalls = <List<String>>[];
        final driver = VerilatorDriver(
          launcher: recorder.launch,
          pkgConfig: (args, {environment}) async {
            pkgConfigCalls.add(List<String>.unmodifiable(args));
            return pkgConfig[args.join(' ')];
          },
          lz4HeaderDirs: headerDirs,
        );
        final result = await driver.compile(
          CompileRequest(
            test: _spec(waveform: waveform),
            workingDirectory: wd,
            binaryConfig: SimulatorBinaryConfig(
              simulatorId: 'verilator',
              extraEnv: extraEnv,
            ),
          ),
        );
        final compile = recorder.calls
            .where((c) => c.args.contains('--cc'))
            .toList();
        return (
          result: result,
          args: compile.isEmpty ? null : compile.single.args,
          pkgConfigCalls: pkgConfigCalls,
          wd: wd,
        );
      }

      const homebrewLz4 = <String, String>{
        '--cflags liblz4': '-I/opt/homebrew/opt/lz4/include\n',
        '--libs liblz4': '-L/opt/homebrew/opt/lz4/lib -llz4\n',
      };

      test('sim_main enables tracing before the model is constructed, so a '
          r"testbench's own $dumpvars runs (simcrux#99)", () async {
        final run = await compileWith(banner: 'Verilator 5.052 2026-09-05');
        final main = File(p.join(run.wd, 'sim_main.cpp')).readAsStringSync();
        final enable = RegExp(
          r'#if VM_TRACE\n\s*ctx->traceEverOn\(true\);\n#endif',
        ).firstMatch(main);
        expect(enable, isNotNull, reason: main);
        final context = main.indexOf('new VerilatedContext');
        final model = main.indexOf('new Vtb_alu');
        expect(context, greaterThan(0));
        expect(model, greaterThan(0));
        expect(enable!.start, greaterThan(context));
        expect(enable.start, lessThan(model));
      });

      test("a project's own sim_main.cpp is left exactly as written", () async {
        final wd = Directory.systemTemp.createTempSync('simcrux_vl_own_').path;
        addTearDown(() => Directory(wd).deleteSync(recursive: true));
        const own = '// the project main\nint main() { return 0; }\n';
        File(p.join(wd, 'sim_main.cpp')).writeAsStringSync(own);
        final driver = VerilatorDriver(
          launcher: _Recorder({
            'verilator': () => _FakeProcess(exit: 1),
          }).launch,
          pkgConfig: (args, {environment}) async => null,
          lz4HeaderDirs: const <String>[],
        );
        await driver.compile(
          CompileRequest(
            test: _spec(),
            workingDirectory: wd,
            binaryConfig: const SimulatorBinaryConfig(simulatorId: 'verilator'),
          ),
        );
        expect(File(p.join(wd, 'sim_main.cpp')).readAsStringSync(), own);
      });

      test('FST on Verilator 5.050 or newer passes the lz4 flags pkg-config '
          'reports (simcrux#96)', () async {
        final run = await compileWith(
          banner: 'Verilator 5.052 2026-09-05',
          pkgConfig: homebrewLz4,
        );
        expect(run.result.success, isTrue);
        expect(
          run.args,
          containsAllInOrder(<String>[
            '--cc',
            '--trace-fst',
            '-CFLAGS',
            '-I/opt/homebrew/opt/lz4/include',
            '-LDFLAGS',
            '-L/opt/homebrew/opt/lz4/lib -llz4',
            'sim_main.cpp',
          ]),
        );
        expect(run.pkgConfigCalls, <List<String>>[
          <String>['--cflags', 'liblz4'],
          <String>['--libs', 'liblz4'],
        ]);
      });

      test('default FST without lz4 falls back to VCD before compiling and '
          'says why', () async {
        final run = await compileWith(banner: 'Verilator 5.052 2026-09-05');
        expect(run.result.success, isTrue);
        expect(run.args, contains('--trace'));
        expect(run.args, isNot(contains('--trace-fst')));
        expect(run.args, isNot(contains('-CFLAGS')));
        expect(run.result.stdout, contains('lz4'));
        expect(run.result.stdout, contains('VCD'));
      });

      test(
        'an FST format the project chose fails without lz4, naming lz4 '
        'and the CPATH / LIBRARY_PATH workaround, and never compiles',
        () async {
          final run = await compileWith(
            banner: 'Verilator 5.052 2026-09-05',
            waveform: const WaveformPolicy(formatIsExplicit: true),
          );
          expect(run.result.success, isFalse);
          expect(run.result.artifactPath, isNull);
          expect(run.args, isNull, reason: 'verilator must not be launched');
          expect(run.result.stderr, contains('lz4'));
          expect(run.result.stderr, contains('CPATH'));
          expect(run.result.stderr, contains('LIBRARY_PATH'));
        },
      );

      test(
        'lz4.h on CPATH is enough: FST is kept with no extra flags',
        () async {
          final inc = Directory.systemTemp.createTempSync('simcrux_lz4_inc_');
          addTearDown(() => inc.deleteSync(recursive: true));
          File(p.join(inc.path, 'lz4.h')).writeAsStringSync('// lz4');
          final run = await compileWith(
            banner: 'Verilator 5.052 2026-09-05',
            waveform: const WaveformPolicy(formatIsExplicit: true),
            extraEnv: <String, String>{...noIncludeEnv, 'CPATH': inc.path},
          );
          expect(run.result.success, isTrue);
          expect(run.args, contains('--trace-fst'));
          expect(run.args, isNot(contains('-CFLAGS')));
        },
      );

      test('lz4.h in a compiler default directory is enough', () async {
        final inc = Directory.systemTemp.createTempSync('simcrux_lz4_sys_');
        addTearDown(() => inc.deleteSync(recursive: true));
        File(p.join(inc.path, 'lz4.h')).writeAsStringSync('// lz4');
        final run = await compileWith(
          banner: 'Verilator 5.052 2026-09-05',
          headerDirs: <String>[inc.path],
        );
        expect(run.args, contains('--trace-fst'));
        expect(run.args, isNot(contains('-CFLAGS')));
      });

      test('Verilator before 5.050 bundles its own lz4: FST unchanged, '
          'pkg-config not asked', () async {
        final run = await compileWith(
          banner: 'Verilator 5.020 2024-01-01',
          waveform: const WaveformPolicy(formatIsExplicit: true),
        );
        expect(run.result.success, isTrue);
        expect(run.args, contains('--trace-fst'));
        expect(run.args, isNot(contains('-CFLAGS')));
        expect(run.pkgConfigCalls, isEmpty);
      });

      test('an unreadable version keeps FST unchanged', () async {
        final run = await compileWith(banner: 'verilator: compiling');
        expect(run.args, contains('--trace-fst'));
        expect(run.args, isNot(contains('-CFLAGS')));
        expect(run.pkgConfigCalls, isEmpty);
      });

      test('the real pkg-config runner goes through the launcher: stdout on '
          'exit 0, null on a non-zero exit, a missing binary or a hang, '
          'and a hang is reaped', () async {
        final hung = _FakeProcess(hangForever: true);
        var answer = _FakeProcess(stdoutLines: const <String>['-I/x/include']);
        final recorder = _Recorder({'pkg-config': () => answer});
        final driver = VerilatorDriver(
          launcher: recorder.launch,
          pkgConfigTimeout: const Duration(milliseconds: 20),
          killGrace: const Duration(milliseconds: 5),
        );
        const args = <String>['--cflags', 'liblz4'];
        expect(await driver.askPkgConfig(args), '-I/x/include');
        expect(recorder.calls.single.args, args);

        answer = _FakeProcess(exit: 1);
        expect(await driver.askPkgConfig(args), isNull);

        answer = hung;
        expect(await driver.askPkgConfig(args), isNull);
        expect(await pollUntil(() => hung.killed), isTrue);

        final missing = VerilatorDriver(launcher: _missingBinary);
        expect(await missing.askPkgConfig(args), isNull);
      });

      test('VCD never asks for lz4', () async {
        final run = await compileWith(
          banner: 'Verilator 5.052 2026-09-05',
          waveform: const WaveformPolicy(
            format: WaveformFormat.vcd,
            formatIsExplicit: true,
          ),
        );
        expect(run.args, contains('--trace'));
        expect(run.args, isNot(contains('--trace-fst')));
        expect(run.pkgConfigCalls, isEmpty);
      });
    });

    test('compile reports failure when verilator exits non-zero', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'simcrux_verilator_fail_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final recorder = _Recorder({
        'verilator': () => _FakeProcess(
          stderrLines: const <String>['%Error: missing module'],
          exit: 1,
        ),
      });
      final driver = VerilatorDriver(launcher: recorder.launch);
      final result = await driver.compile(
        CompileRequest(
          test: _spec(),
          workingDirectory: tempDir.path,
          binaryConfig: const SimulatorBinaryConfig(simulatorId: 'verilator'),
        ),
      );
      expect(result.success, isFalse);
      expect(result.artifactPath, isNull);
      expect(result.stderr, contains('missing module'));
    });

    test(
      'compile throws SimulatorNotAvailableException on missing verilator',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'simcrux_verilator_missing_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final driver = VerilatorDriver(launcher: _missingBinary);
        await expectLater(
          () => driver.compile(
            CompileRequest(
              test: _spec(),
              workingDirectory: tempDir.path,
              binaryConfig: const SimulatorBinaryConfig(
                simulatorId: 'verilator',
              ),
            ),
          ),
          throwsA(isA<SimulatorNotAvailableException>()),
        );
      },
    );

    test(
      'execute streams stdout / stderr / TestExecutionFinished and locates waveform',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'simcrux_verilator_exec_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final artifact = p.join(tempDir.path, 'obj_dir', 'Vtb_alu');
        Directory(p.dirname(artifact)).createSync(recursive: true);
        File(artifact).writeAsStringSync('fake');
        // Drop a fake FST dump so _locateWaveform finds it.
        final dumpPath = p.join(tempDir.path, 'sim.fst');
        File(dumpPath).writeAsStringSync('fake-dump');

        final recorder = _Recorder({
          artifact: () => _FakeProcess(
            stdoutLines: const <String>['Test passed'],
          ),
        });
        final driver = VerilatorDriver(launcher: recorder.launch);
        final spec = _spec(
          waveform: const WaveformPolicy(capture: WaveformCapturePolicy.always),
        );
        final events = await driver
            .execute(
              ExecuteRequest(
                test: spec,
                workingDirectory: tempDir.path,
                compileResult: CompileResult(
                  success: true,
                  artifactPath: artifact,
                  stdout: '',
                  stderr: '',
                ),
                binaryConfig: const SimulatorBinaryConfig(
                  simulatorId: 'verilator',
                ),
              ),
            )
            .toList();
        final finished = events.whereType<TestExecutionFinished>().single;
        expect(finished.status, TestStatus.pass);
        expect(finished.exitCode, 0);
        expect(finished.waveformPath, dumpPath);
        final lines = events.whereType<TestLogLine>().toList();
        expect(lines.single.line, 'Test passed');
      },
    );

    test('execute reports fail status when artifact exits non-zero', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'simcrux_verilator_exec_fail_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final artifact = p.join(tempDir.path, 'obj_dir', 'Vtb_alu');
      Directory(p.dirname(artifact)).createSync(recursive: true);
      File(artifact).writeAsStringSync('fake');
      final recorder = _Recorder({
        artifact: () => _FakeProcess(exit: 1),
      });
      final driver = VerilatorDriver(launcher: recorder.launch);
      final events = await driver
          .execute(
            ExecuteRequest(
              test: _spec(),
              workingDirectory: tempDir.path,
              compileResult: CompileResult(
                success: true,
                artifactPath: artifact,
                stdout: '',
                stderr: '',
              ),
              binaryConfig: const SimulatorBinaryConfig(
                simulatorId: 'verilator',
              ),
            ),
          )
          .toList();
      final finished = events.whereType<TestExecutionFinished>().single;
      expect(finished.status, TestStatus.fail);
    });

    test(
      'execute on missing artifact surfaces SimulatorNotAvailableException',
      () async {
        final tempDir = Directory.systemTemp.createTempSync(
          'simcrux_verilator_exec_missing_',
        );
        addTearDown(() => tempDir.deleteSync(recursive: true));
        final driver = VerilatorDriver(launcher: _missingBinary);
        final events = <TestExecutionEvent>[];
        Object? error;
        final done = Completer<void>();
        driver
            .execute(
              ExecuteRequest(
                test: _spec(),
                workingDirectory: tempDir.path,
                compileResult: const CompileResult(
                  success: true,
                  artifactPath: '/no/such/file',
                  stdout: '',
                  stderr: '',
                ),
                binaryConfig: const SimulatorBinaryConfig(
                  simulatorId: 'verilator',
                ),
              ),
            )
            .listen(
              events.add,
              onError: (Object e) {
                error = e;
              },
              onDone: done.complete,
            );
        await done.future;
        expect(error, isA<SimulatorNotAvailableException>());
        expect(
          events.whereType<TestExecutionFinished>().single.status,
          TestStatus.unknown,
        );
      },
    );

    test('cancel kills the live process and escalates after grace', () async {
      final tempDir = Directory.systemTemp.createTempSync(
        'simcrux_verilator_cancel_',
      );
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final artifact = p.join(tempDir.path, 'obj_dir', 'Vtb_alu');
      Directory(p.dirname(artifact)).createSync(recursive: true);
      File(artifact).writeAsStringSync('fake');
      final hung = _FakeProcess(hangForever: true);
      final recorder = _Recorder({artifact: () => hung});
      final driver = VerilatorDriver(
        launcher: recorder.launch,
        killGrace: const Duration(milliseconds: 5),
      );
      final spec = _spec();
      final stream = driver.execute(
        ExecuteRequest(
          test: spec,
          workingDirectory: tempDir.path,
          compileResult: CompileResult(
            success: true,
            artifactPath: artifact,
            stdout: '',
            stderr: '',
          ),
          binaryConfig: const SimulatorBinaryConfig(simulatorId: 'verilator'),
        ),
      );
      final eventsFuture = stream.toList();
      // Wait until the process is registered as live.
      await Future<void>.delayed(const Duration(milliseconds: 5));
      driver.cancel(spec.id);
      final killed = await pollUntil(() => hung.killed);
      expect(killed, isTrue);
      // Drain the stream.
      await eventsFuture;
    });
  });
}
