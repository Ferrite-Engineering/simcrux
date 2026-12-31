// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:simcrux/core/cli/simcrux_cli.dart';

/// The headless `simcrux` binary.
///
/// Deliberately thin: everything testable lives in [SimcruxCli] under
/// `lib/`, so the CI behavior is covered by `flutter test` rather than
/// only by spawning processes. This file owns exactly the two things a
/// `lib/` file must not: reading the real argument vector, and calling
/// [exit]. Mirrors LintCrux's `bin/lintcrux.dart`.
///
/// Build it with:
///
/// ```bash
/// tool/build_cli.sh
/// # the bundle's executable, with its lib/ beside it:
/// build/cli/bundle/bin/simcrux --help
/// ```
///
/// (`dart compile exe` refuses to run while any package in the
/// resolution declares a build hook — Flutter plugins pulled in by the
/// desktop app do. `dart build cli` is the supported replacement; it emits
/// `bundle/bin/` and `bundle/lib/`, which travel together: on Linux the
/// executable loads its compiled program from `../lib/`.)
Future<void> main(List<String> args) async {
  // `run` and `mcp` cancel their runs, killing the simulators, on SIGINT and
  // SIGTERM; the handlers are process-wide, so only the binary installs them.
  final cli = SimcruxCli(installSignalHandlers: true);
  final code = await cli.run(
    args,
    stdoutSink: stdout.writeln,
    stderrSink: stderr.writeln,
  );
  // Flush before exiting: `exit()` does not wait for buffered stdout,
  // and a CI log missing its summary line because the process raced the
  // pipe is a genuinely miserable thing to debug.
  await stdout.flush();
  await stderr.flush();
  exit(code);
}
