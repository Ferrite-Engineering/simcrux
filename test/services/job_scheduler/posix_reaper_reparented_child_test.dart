// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Real processes: a shell and a `sleep`. POSIX only; the Windows reaper's
// `taskkill /T` is not exercised here.
@TestOn('mac-os || linux')
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/enums/kill_signal.dart';
import 'package:simcrux/services/job_scheduler/process_reaper.dart';

import '../../support/poll_until.dart';

/// [PosixProcessGroupReaper] reaps a descendant whose parent honoured
/// `SIGTERM` and exited during the grace.
///
/// The spawned child is a shell that starts a second shell in the
/// background and waits for it. The second shell sets its own `SIGTERM`
/// disposition first and then becomes `sleep 600` (an ignored signal stays
/// ignored across `exec`), standing in for a simulator that ignores or
/// traps `SIGTERM` under a wrapper that does not. `SIGTERM` ends the
/// wrapper at once; the sleep is reparented to init, where `pgrep -P` on
/// the wrapper's pid no longer finds it. The expected outcome is POSIX
/// signal semantics, not the reaper's code: only `SIGKILL` ends a process
/// that ignores `SIGTERM`, and the reaper must send it.
void main() {
  final spawned = <int>[];

  tearDown(() {
    // A failed case must not leave a ten-minute sleep behind it.
    for (final pid in spawned) {
      if (_alive(pid)) Process.killPid(pid, ProcessSignal.sigkill);
    }
    spawned.clear();
  });

  /// Spawns the wrapper with [childScript] as the background shell's body
  /// and returns the handle, the wrapper's pid and the child's once the
  /// child has printed its pid,
  /// which it does only after its own setup.
  Future<(ReapableProcess, int, int)> spawn(
    PosixProcessGroupReaper reaper,
    String childScript,
  ) async {
    final script = 'echo "\$\$"\nsh -c \'$childScript\' &\nwait\n';
    final handle = await reaper.spawnGrouped('/bin/sh', <String>[
      '-c',
      script,
    ]);
    final lines = await handle.stdout
        .take(2)
        .toList()
        .timeout(const Duration(seconds: 10));
    final [wrapper, child] = lines.map((l) => int.parse(l.trim())).toList();
    spawned.addAll([wrapper, child]);
    expect(_alive(wrapper), isTrue);
    expect(_alive(child), isTrue);
    return (handle, wrapper, child);
  }

  test('a descendant that ignores SIGTERM is SIGKILLed after its parent '
      'exits', () async {
    final reaper = PosixProcessGroupReaper();
    final (handle, wrapper, child) = await spawn(
      reaper,
      r'trap "" TERM; echo "$$"; exec sleep 600',
    );

    await reaper.terminateTree(
      handle,
      grace: const Duration(milliseconds: 500),
    );

    // Bounded: the window covers init collecting the reparented child on a
    // loaded runner.
    final gone = await pollUntil(
      () => !_alive(wrapper) && !_alive(child),
      timeout: const Duration(seconds: 15),
      interval: const Duration(milliseconds: 50),
    );
    expect(
      gone,
      isTrue,
      reason:
          'wrapper ${_alive(wrapper) ? 'alive' : 'gone'}, '
          'child ${_alive(child) ? 'alive (orphaned)' : 'gone'}',
    );
    expect(handle.killSignal, KillSignal.sigkill);
  });

  test('a tree that honours SIGTERM is not escalated', () async {
    final reaper = PosixProcessGroupReaper();
    final (handle, wrapper, child) = await spawn(
      reaper,
      r'echo "$$"; exec sleep 600',
    );

    // A generous grace, so a slow exit is not read as an ignored SIGTERM.
    await reaper.terminateTree(handle, grace: const Duration(seconds: 3));

    final gone = await pollUntil(
      () => !_alive(wrapper) && !_alive(child),
      timeout: const Duration(seconds: 15),
      interval: const Duration(milliseconds: 50),
    );
    expect(gone, isTrue);
    expect(handle.killSignal, KillSignal.sigterm);
  });
}

/// Whether [pid] names a live process: `kill -0` signals nothing and fails
/// for a pid that does not exist.
bool _alive(int pid) => Process.runSync('kill', ['-0', '$pid']).exitCode == 0;
