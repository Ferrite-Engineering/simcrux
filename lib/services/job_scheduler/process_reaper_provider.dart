// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:simcrux/services/job_scheduler/process_reaper.dart';

/// Open-core seam for the active [ProcessReaper].
///
/// Defaults to [defaultProcessReaper] so production builds reap process
/// trees on every desktop platform (POSIX descendant chain / Windows
/// `taskkill /T`). Unit tests override this with a `FakeProcessRunner`
/// (a faithful in-process model of OS tree behaviour).
///
/// Two paths read it:
///
/// - `jobSchedulerProvider`, which hands it to every built-in driver the
///   scheduler runs, so an engine and everything it forks are reaped on
///   timeout and cancellation.
/// - The Pro overlay's plugin path, which spawns each driver plugin
///   through it ([ProcessReaper.spawnGrouped] with
///   [ReapableProcess.writeStdin] for the wire protocol) and, when it has
///   to end a plugin (a heartbeat timeout, a failed handshake, or a plugin
///   still running after the shutdown grace), ends it with
///   [ProcessReaper.terminateTree], so a plugin's simulator children get
///   the same escalation as a built-in driver's.
///
/// The headless CLI and the flow toolchain probe run outside a provider
/// container and call [defaultProcessReaper] directly.
///
/// The interface, the escalation control flow, and the platform reapers
/// live in `process_reaper.dart` with no Flutter dependency so the
/// orchestration corpus generator and soak harness can replay scenarios
/// under a plain `dart run`.
final Provider<ProcessReaper> processReaperProvider = Provider<ProcessReaper>(
  (_) => defaultProcessReaper(),
);
