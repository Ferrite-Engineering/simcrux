// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crux_io/crux_io.dart';
import 'package:simcrux/domain/enums/kill_signal.dart';
import 'package:simcrux/services/job_scheduler/local_job_scheduler.dart'
    show ProcessLauncher, ProcessStarter, TestProcess, defaultProcessLauncher;

/// A spawned process together with the descendant tree it may fork.
///
/// Extends [TestProcess] so drivers consume `stdout` / `stderr` /
/// `exitCode` exactly as before; the only addition is [killSignal],
/// which records the terminal signal the reaper delivered (or `null`
/// while the process has not been terminated by the reaper — it either
/// exited on its own or is still live).
abstract class ReapableProcess implements TestProcess {
  /// The terminal signal [ProcessReaper.terminateTree] delivered to this
  /// process tree, or `null` if the reaper never terminated it.
  KillSignal? get killSignal;

  /// Writes [data] to the process's standard input and flushes it.
  ///
  /// For a child that speaks a line protocol on stdin, such as the Pro
  /// overlay's driver plugins. [data] is encoded with the `encoding` given
  /// to [ProcessReaper.spawnGrouped]. Completes with an error when stdin
  /// is closed (the process has exited), or with an [UnsupportedError]
  /// when the spawn offers no stdin ([NoopProcessReaper] over a
  /// [ProcessLauncher]).
  Future<void> writeStdin(String data);
}

/// Spawns processes so their entire descendant tree can be reaped, and
/// terminates that tree under timeout / cancellation.
///
/// The compute hot loop (the actual HDL simulation) runs in a *child*
/// process the driver spawns; for Cocotb that child (`make`) itself
/// forks grandchildren (`python` → the wrapped simulator). Killing only
/// the parent PID orphans the grandchildren. The reaper exists to make
/// the kill target the whole **process tree**, not just the parent PID:
/// on POSIX by reaping the process group / descendant chain, on Windows
/// via `taskkill /T`.
///
/// Open-Core Extension Point: this seam lives in open-core so both the
/// open-core scheduler and the Pro overlay's plugin path reuse it. The
/// production default is the platform reaper ([processReaperProvider]);
/// unit tests inject a `FakeProcessRunner` (a faithful in-process model
/// of OS tree behaviour) so the vast majority of process-lifecycle
/// robustness tests need **no real simulator and no real OS process**.
abstract class ProcessReaper {
  /// Spawn [executable] with [args] such that [terminateTree] can later
  /// reap the whole descendant tree. [environment] / [workingDirectory]
  /// mirror `Process.start`.
  ///
  /// [encoding] is the child's stdio encoding: stdout and stderr are
  /// decoded with it and [ReapableProcess.writeStdin] encodes with it.
  /// Null keeps the system encoding the built-in drivers read engine
  /// output with; a child with a UTF-8 wire protocol passes `utf8`, since
  /// the system encoding on Windows is the active code page.
  Future<ReapableProcess> spawnGrouped(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    Encoding? encoding,
  });

  /// Terminate [handle]'s process tree: deliver `SIGTERM` to every tree
  /// member, then — if any member is still alive after [grace] —
  /// escalate to `SIGKILL`. Records the terminal signal on the handle's
  /// [ReapableProcess.killSignal]. Idempotent: a second call (or a call
  /// after the tree already exited) is a no-op.
  Future<void> terminateTree(
    ReapableProcess handle, {
    Duration grace = const Duration(seconds: 5),
  });
}

/// Internal mutable view of a [ReapableProcess] that the shared
/// [EscalatingProcessReaper] control flow stamps the kill signal onto.
/// Every concrete reaper's handle implements this.
abstract class MutableReapableProcess implements ReapableProcess {
  KillSignal? _killSignal;

  @override
  KillSignal? get killSignal => _killSignal;

  /// Records [signal] as the terminal signal delivered to this tree.
  // ignore: use_setters_to_change_properties
  void markKilledWith(KillSignal signal) => _killSignal = signal;
}

/// Shared SIGTERM → grace → SIGKILL escalation **and** whole-tree
/// control flow for every concrete reaper (real and fake).
///
/// This is the single production code path the process-lifecycle corpus
/// mutation-tests:
///
/// - Deleting the SIGKILL-escalation loop makes a process that ignores
///   SIGTERM hang past the grace window (the `timeoutSigkillEscalation`
///   case goes red — it hangs to the per-test timeout instead).
/// - Replacing `treeMembers(handle)` with `[handle]` reaps only the
///   parent PID, leaving grandchildren orphaned (the
///   `cocotbGrandchildOrphan` case goes red — surviving descendants).
///
/// Concrete reapers supply only the leaf operations
/// ([treeMembers] / [signalOne] / [isAlive]); the escalation policy
/// lives here once.
abstract class EscalatingProcessReaper implements ProcessReaper {
  @override
  Future<void> terminateTree(
    ReapableProcess handle, {
    Duration grace = const Duration(seconds: 5),
  }) async {
    final mutable = handle as MutableReapableProcess;
    // Idempotent: a tree already signalled is not signalled again.
    if (mutable.killSignal != null) return;
    final members = treeMembers(handle);
    // cancel-after-complete: nothing alive to signal.
    if (members.every((m) => !isAlive(m))) return;

    for (final member in members) {
      signalOne(member, KillSignal.sigterm);
    }
    mutable.markKilledWith(KillSignal.sigterm);

    // Always wait the grace window, then escalate only if a tree member
    // ignored SIGTERM and is still alive. The wait also covers the
    // asynchronous exit of a process that *did* honour SIGTERM, so a
    // graceful exit is never mis-escalated to SIGKILL.
    await Future<void>.delayed(grace);
    if (members.any(isAlive)) {
      for (final member in members) {
        signalOne(member, KillSignal.sigkill);
      }
      mutable.markKilledWith(KillSignal.sigkill);
    }
  }

  /// Every process in [handle]'s tree that must receive the signal.
  /// Real reapers return `[handle]` and reap descendants inside
  /// [signalOne] (via the OS process group / `taskkill /T`); the fake
  /// returns the parent plus its modelled grandchildren so the orphan
  /// invariant is observable without an OS.
  List<ReapableProcess> treeMembers(ReapableProcess handle);

  /// Deliver [signal] to one tree [member] (and, for real reapers, its
  /// OS descendants).
  void signalOne(ReapableProcess member, KillSignal signal);

  /// Whether [member]'s process is still alive.
  bool isAlive(ReapableProcess member);
}

/// Maps a domain [KillSignal] to the `dart:io` [ProcessSignal].
ProcessSignal processSignalFor(KillSignal signal) => switch (signal) {
  KillSignal.sigterm => ProcessSignal.sigterm,
  KillSignal.sigkill => ProcessSignal.sigkill,
};

/// The current behaviour, preserved: single-process spawn (no grouping)
/// with SIGTERM → grace → SIGKILL on the lone PID.
///
/// Used as the drivers' default reaper so existing behaviour and the
/// existing driver test suites are unchanged, and as the documented
/// fallback on platforms where neither the POSIX nor the Windows
/// strategy applies. Spawns through a [ProcessLauncher] so tests that
/// already inject a launcher keep working untouched.
class NoopProcessReaper extends EscalatingProcessReaper {
  /// Creates a [NoopProcessReaper] spawning via [launcher] (defaults to
  /// the `dart:io`-backed [defaultProcessLauncher]).
  NoopProcessReaper({ProcessLauncher? launcher})
    : _launcher = launcher ?? defaultProcessLauncher;

  final ProcessLauncher _launcher;

  /// [encoding] is not honoured: a [ProcessLauncher] decodes its own
  /// output and offers no stdin.
  @override
  Future<ReapableProcess> spawnGrouped(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    Encoding? encoding,
  }) async {
    final process = await _launcher(
      executable,
      args,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    return _LauncherReapable(process);
  }

  @override
  List<ReapableProcess> treeMembers(ReapableProcess handle) =>
      <ReapableProcess>[handle];

  @override
  void signalOne(ReapableProcess member, KillSignal signal) {
    (member as _LauncherReapable)._inner.kill(processSignalFor(signal));
  }

  @override
  bool isAlive(ReapableProcess member) =>
      !(member as _LauncherReapable)._exited;
}

/// [ReapableProcess] adapter over a launcher-produced [TestProcess].
class _LauncherReapable extends MutableReapableProcess {
  _LauncherReapable(this._inner);

  final TestProcess _inner;
  bool _exited = false;
  Future<int>? _exitFuture;

  @override
  Stream<String> get stdout => _inner.stdout;

  @override
  Stream<String> get stderr => _inner.stderr;

  // Memoized so the underlying exit is observed lazily on first access
  // (preserving the driver's "subscribe to stdout, then await exit"
  // ordering) and self-exit is tracked for [NoopProcessReaper.isAlive].
  @override
  Future<int> get exitCode => _exitFuture ??= _inner.exitCode.then((code) {
    _exited = true;
    return code;
  });

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _inner.kill(signal);

  @override
  Future<void> writeStdin(String data) async =>
      throw UnsupportedError('a ProcessLauncher spawn offers no stdin');
}

/// POSIX reaper: kills the whole descendant chain.
///
/// Best-effort and exercised only by the real-simulator integration
/// tests (which skip when the simulator binary is absent) — the
/// unit-level robustness sweep runs against the in-process
/// `FakeProcessRunner`. On terminate it walks descendants via `pgrep -P`
/// (present on Linux and macOS) depth-first and signals each PID, so a
/// Cocotb `make → python → vvp` chain is reaped rather than orphaned.
/// Dart cannot `setpgid` a child, so descendant discovery — not a
/// negative-PGID signal — is the portable, footgun-free strategy.
///
/// The `SIGTERM` pass records every descendant pid it finds on the handle.
/// A child that honours `SIGTERM` while a descendant ignores it leaves that
/// descendant reparented to init, where `pgrep -P <child>` no longer finds
/// it; so [isAlive] also counts a recorded descendant that is still running
/// (a zombie is not running), and the `SIGKILL` pass signals the recorded
/// pids directly as well as walking the child again. A descendant forked
/// after the `SIGTERM` pass by a child that has since exited is not known
/// and is not reaped.
class PosixProcessGroupReaper extends EscalatingProcessReaper {
  @override
  Future<ReapableProcess> spawnGrouped(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    Encoding? encoding,
  }) async {
    final process = await Process.start(
      executable,
      args,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    return _OsReapable(process, encoding);
  }

  @override
  List<ReapableProcess> treeMembers(ReapableProcess handle) =>
      <ReapableProcess>[handle];

  @override
  void signalOne(ReapableProcess member, KillSignal signal) {
    final handle = member as _OsReapable;
    final osSignal = processSignalFor(signal);
    final recorded = handle._descendants;
    // An exited child's pid may already name an unrelated process.
    if (!handle._exited) _killTree(handle._process.pid, osSignal, recorded);
    if (signal == KillSignal.sigkill) {
      // Reparented descendants are no longer under the child's pid: signal
      // what the SIGTERM pass recorded, with whatever each has forked.
      for (final pid in recorded.toList()) {
        if (_running(pid)) _killTree(pid, osSignal, recorded);
      }
    }
  }

  @override
  bool isAlive(ReapableProcess member) {
    final handle = member as _OsReapable;
    return !handle._exited || handle._descendants.any(_running);
  }

  /// Signals [pid] and, depth first, every descendant `pgrep -P` lists,
  /// adding each descendant's pid to [recorded].
  void _killTree(int pid, ProcessSignal signal, Set<int> recorded) {
    try {
      final probe = Process.runSync('pgrep', <String>['-P', '$pid']);
      if (probe.exitCode == 0) {
        for (final line in (probe.stdout as String).split('\n')) {
          final child = int.tryParse(line.trim());
          if (child != null) {
            recorded.add(child);
            _killTree(child, signal, recorded);
          }
        }
      }
    } on Object {
      // pgrep absent / unusable: fall through to the direct kill.
    }
    Process.killPid(pid, signal);
  }

  /// Whether [pid] is a running process. `ps` exits non-zero for a pid that
  /// does not exist; a zombie (state `Z`) has already exited and only waits
  /// for its parent to collect it, so it is not running. When `ps` cannot be
  /// run the pid counts as gone, as the walk itself needs `pgrep`.
  static bool _running(int pid) {
    try {
      final probe = Process.runSync('ps', <String>[
        '-o',
        'stat=',
        '-p',
        '$pid',
      ]);
      if (probe.exitCode != 0) return false;
      final state = (probe.stdout as String).trim();
      return state.isNotEmpty && !state.startsWith('Z');
    } on Object {
      return false;
    }
  }
}

/// Windows reaper: `taskkill /T` reaps the child and its descendants.
///
/// Both of its spawns, the engine and `taskkill`, resolve the executable
/// through `crux_io` first ([SpawnHost.requireExecutable]): `CreateProcess`
/// searches the directory SimCrux was launched from before `PATH`, and that
/// is usually the repository whose tests are running, so a same-named binary
/// committed there would otherwise run. An engine found nowhere throws the
/// `ProcessException` a missing binary throws, which the drivers report as
/// "not available"; a `taskkill` found nowhere falls back to the direct kill.
///
/// The tree reaping itself is best-effort and integration-tested only (see
/// [PosixProcessGroupReaper]). [host], [start] and [runSync] default to the
/// live process and exist so the resolution can be tested on any machine.
/// Unlike the POSIX reaper it records no descendants: when the child itself
/// exits during the grace, `taskkill /F /T` is not sent, and a descendant
/// that outlived it is not reaped.
class WindowsJobObjectReaper extends EscalatingProcessReaper {
  /// Creates a [WindowsJobObjectReaper].
  WindowsJobObjectReaper({
    this.host,
    this.start = Process.start,
    this.runSync = _defaultRunSync,
  });

  /// The host facts executables are resolved against; null means the live
  /// process.
  final SpawnHost? host;

  /// Starts the engine process.
  final ProcessStarter start;

  /// Runs `taskkill` to completion.
  final ProcessResult Function(String executable, List<String> args) runSync;

  static ProcessResult _defaultRunSync(String executable, List<String> args) =>
      Process.runSync(executable, args);

  SpawnHost get _liveHost => host ?? SpawnHost.current();

  @override
  Future<ReapableProcess> spawnGrouped(
    String executable,
    List<String> args, {
    Map<String, String>? environment,
    String? workingDirectory,
    Encoding? encoding,
  }) async {
    final process = await start(
      _liveHost.requireExecutable(executable, childEnvironment: environment),
      args,
      environment: environment,
      workingDirectory: workingDirectory,
    );
    return _OsReapable(process, encoding);
  }

  @override
  List<ReapableProcess> treeMembers(ReapableProcess handle) =>
      <ReapableProcess>[handle];

  @override
  void signalOne(ReapableProcess member, KillSignal signal) {
    final pid = (member as _OsReapable)._process.pid;
    final args = <String>[
      if (signal == KillSignal.sigkill) '/F',
      '/T',
      '/PID',
      '$pid',
    ];
    try {
      runSync(_liveHost.requireExecutable('taskkill'), args);
    } on Object {
      // taskkill unavailable, or not on PATH: best-effort direct kill. Never
      // retried by bare name, which is the search the resolution prevents.
      member.kill(processSignalFor(signal));
    }
  }

  @override
  bool isAlive(ReapableProcess member) => !(member as _OsReapable)._exited;
}

/// [ReapableProcess] over a real `dart:io` [Process] (carries a PID for
/// the OS reapers).
class _OsReapable extends MutableReapableProcess {
  _OsReapable(this._process, Encoding? encoding)
    : _encoding = encoding ?? const SystemEncoding() {
    unawaited(_process.exitCode.then((_) => _exited = true));
  }

  final Process _process;
  final Encoding _encoding;
  bool _exited = false;

  /// Descendant pids [PosixProcessGroupReaper] found while signalling this
  /// tree, kept so a descendant reparented after its parent exited can
  /// still be checked and killed.
  final Set<int> _descendants = <int>{};

  @override
  Stream<String> get stdout => _process.stdout
      .transform(_encoding.decoder)
      .transform(const LineSplitter());

  @override
  Stream<String> get stderr => _process.stderr
      .transform(_encoding.decoder)
      .transform(const LineSplitter());

  @override
  Future<int> get exitCode => _process.exitCode;

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) =>
      _process.kill(signal);

  /// The latest [writeStdin], which the next one waits for.
  Future<void> _lastWrite = Future<void>.value();

  // Encoded here rather than by setting the sink's encoding, so a handle
  // whose stdin is never written never touches the sink.
  //
  // Serialised: an `add` while the previous write's `flush` is pending
  // throws "StreamSink is bound to a stream", so two requests sent together
  // (a plugin's `cancel` and `shutdown`) would lose the second. Each write
  // waits for the one before it, so both arrive, in call order. A failed
  // write reports to its own caller and does not stop the next being tried.
  @override
  Future<void> writeStdin(String data) {
    final previous = _lastWrite;
    final write = () async {
      try {
        await previous;
      } on Object {
        // The earlier caller has this error; this write is tried on its own.
      }
      _process.stdin.add(_encoding.encode(data));
      await _process.stdin.flush();
    }();
    _lastWrite = write;
    return write;
  }
}

/// The platform-appropriate production reaper.
///
/// Kept free of any Flutter / Riverpod dependency so the corpus
/// generator (`tool/generate_orchestration_fixtures.dart`) and the soak
/// harness can replay scenarios under a plain `dart run`. The Riverpod
/// [processReaperProvider] (in `process_reaper_provider.dart`) wraps this.
ProcessReaper defaultProcessReaper() {
  if (Platform.isWindows) return WindowsJobObjectReaper();
  if (Platform.isLinux || Platform.isMacOS) {
    return PosixProcessGroupReaper();
  }
  // Unknown/unsupported platform: degrade to single-PID behaviour.
  return NoopProcessReaper();
}
