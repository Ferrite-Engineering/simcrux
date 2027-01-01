// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crux_io/crux_io.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/services/job_scheduler/fake_process_runner.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart';
import 'package:simcrux/services/job_scheduler/process_reaper.dart';

/// A reaped child can be spoken to on stdin, in the encoding it was spawned
/// with, so a process with a line protocol (the Pro overlay's driver
/// plugins) is spawned through the same reaper that later ends its tree.
///
/// The OS reapers are driven through [WindowsJobObjectReaper]'s injectable
/// starter, which hands back an in-memory [Process]: the stdio adapter is the
/// one [PosixProcessGroupReaper] uses too, and nothing is spawned.
void main() {
  const plugin = r'C:\plugins\sim\driver.exe';
  final host = SpawnHost(
    windows: true,
    environment: const <String, String>{'PATH': r'C:\plugins'},
    exists: {plugin}.contains,
  );

  group('OS reaper stdio', () {
    test('writeStdin encodes with the spawn encoding and flushes', () async {
      final process = _ByteProcess();
      final reaper = WindowsJobObjectReaper(
        host: host,
        start: (executable, args, {environment, workingDirectory}) async =>
            process,
      );
      final handle = await reaper.spawnGrouped(
        plugin,
        const [],
        encoding: latin1,
      );

      await handle.writeStdin('café\n');

      // latin1 is one byte per character: é is 0xE9, where UTF-8 would
      // write 0xC3 0xA9. The bytes, not the string, show the encoding was
      // honoured.
      expect(process.stdinBytes, [0x63, 0x61, 0x66, 0xE9, 0x0A]);
    });

    test(
      'two writes not awaited in between both arrive, in call order',
      () async {
        // A plugin's run is cancelled while the scheduler shuts down: a
        // `cancel` and a `shutdown` request go to one stdin together. A second
        // add while the first flush is pending used to throw "StreamSink is
        // bound to a stream", and the second request was lost.
        final process = _ByteProcess();
        final reaper = WindowsJobObjectReaper(
          host: host,
          start: (executable, args, {environment, workingDirectory}) async =>
              process,
        );
        final handle = await reaper.spawnGrouped(
          plugin,
          const [],
          encoding: utf8,
        );

        final first = handle.writeStdin('cancel\n');
        final second = handle.writeStdin('shutdown\n');
        await Future.wait([first, second]);

        expect(utf8.decode(process.stdinBytes), 'cancel\nshutdown\n');
      },
    );

    test('a failed write reports to its caller and the next one is still '
        'delivered', () async {
      final process = _ByteProcess();
      final reaper = WindowsJobObjectReaper(
        host: host,
        start: (executable, args, {environment, workingDirectory}) async =>
            process,
      );
      final handle = await reaper.spawnGrouped(
        plugin,
        const [],
        encoding: latin1,
      );

      // U+2713 has no latin1 byte, so the first write fails in the encoder
      // before anything reaches the pipe; the second is plain ASCII.
      final first = handle.writeStdin('✓\n');
      final second = handle.writeStdin('ok\n');
      await Future.wait([
        expectLater(first, throwsA(isA<ArgumentError>())),
        expectLater(second, completes),
      ]);
      expect(process.stdinBytes, [0x6F, 0x6B, 0x0A]);
    });

    test('stdout is decoded with the spawn encoding', () async {
      final process = _ByteProcess(stdoutBytes: utf8.encode('Größe ✓\nok\n'));
      final reaper = WindowsJobObjectReaper(
        host: host,
        start: (executable, args, {environment, workingDirectory}) async =>
            process,
      );
      final handle = await reaper.spawnGrouped(
        plugin,
        const [],
        encoding: utf8,
      );

      expect(await handle.stdout.toList(), ['Größe ✓', 'ok']);
    });

    test('a write to a closed stdin fails the returned future', () async {
      final process = _ByteProcess()..closeStdin();
      final reaper = WindowsJobObjectReaper(
        host: host,
        start: (executable, args, {environment, workingDirectory}) async =>
            process,
      );
      final handle = await reaper.spawnGrouped(plugin, const []);

      await expectLater(handle.writeStdin('x\n'), throwsA(isA<StateError>()));
    });
  });

  group('FakeProcessRunner stdin', () {
    test('records every write, in order', () async {
      final runner = FakeProcessRunner(
        resolveBehavior: (_) => FakeProcessBehavior.hang,
      );
      final handle = await runner.spawnGrouped('driver', const []);

      await handle.writeStdin('one\n');
      await handle.writeStdin('two\n');

      expect(runner.stdinWrites, ['one\n', 'two\n']);
      await runner.terminateTree(handle, grace: Duration.zero);
    });

    test(
      'a reaped process refuses the write the way a closed pipe does',
      () async {
        final runner = FakeProcessRunner(
          resolveBehavior: (_) => FakeProcessBehavior.hang,
        );
        final handle = await runner.spawnGrouped('driver', const []);
        await runner.terminateTree(handle, grace: Duration.zero);

        await expectLater(
          handle.writeStdin('late\n'),
          throwsA(isA<StateError>()),
        );
        expect(runner.stdinWrites, isEmpty);
      },
    );
  });

  test('a launcher spawn has no stdin and says so', () async {
    final reaper = NoopProcessReaper(
      launcher: (executable, args, {environment, workingDirectory}) async =>
          _SilentProcess(),
    );
    final handle = await reaper.spawnGrouped('driver', const []);

    await expectLater(
      handle.writeStdin('x\n'),
      throwsA(isA<UnsupportedError>()),
    );
  });
}

/// An in-memory [Process]: scripted stdout bytes, a recording stdin.
class _ByteProcess implements Process {
  _ByteProcess({this.stdoutBytes = const <int>[]}) {
    _stdin.stream.listen(stdinBytes.addAll);
  }

  /// What the process writes to stdout.
  final List<int> stdoutBytes;
  final StreamController<List<int>> _stdin = StreamController<List<int>>();
  late final IOSink _sink = IOSink(_stdin);

  /// Every byte written to stdin.
  final List<int> stdinBytes = <int>[];

  /// Closes stdin, as the OS does when the child exits.
  void closeStdin() => unawaited(_sink.close());

  @override
  int get pid => 4242;

  @override
  Future<int> get exitCode => Completer<int>().future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;

  @override
  Stream<List<int>> get stdout => Stream<List<int>>.value(stdoutBytes);

  @override
  Stream<List<int>> get stderr => const Stream<List<int>>.empty();

  @override
  IOSink get stdin => _sink;
}

class _SilentProcess implements TestProcess {
  @override
  Stream<String> get stdout => const Stream<String>.empty();

  @override
  Stream<String> get stderr => const Stream<String>.empty();

  @override
  Future<int> get exitCode => Completer<int>().future;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) => true;
}
