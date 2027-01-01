// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:ui' show AppExitResponse;

import 'package:crux_linux_integration/crux_linux_integration.dart'
    show LinuxDesktopApp;
import 'package:crux_single_instance/crux_single_instance.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/core/platform/incoming_file_service.dart';

final Logger _log = Logger('simcrux.platform');

/// Whether this host opens a file by starting a new process: Windows and
/// Linux. macOS hands the file to the running application itself
/// ([IncomingFileService]), and the browser has no command line.
bool get handsFilesToRunningInstance =>
    !kIsWeb && (Platform.isWindows || Platform.isLinux);

/// The extensions a launch may hand to the running instance, lowercase and
/// without the leading `.`: the files a file manager opens SimCrux with, the
/// types `kSimcruxLinuxFileTypes` names for the desktop entry and
/// `macos/Runner/Info.plist` registers.
///
/// A design directory (which the command line also opens, through the one
/// manifest in it) is not a file, so a launch that names one runs on its own,
/// as every launch did before.
const List<String> kSimcruxHandedOverExtensions = <String>[
  'yaml',
  'yml',
  'crux-project',
  'simcrux-session',
  'simcrux-workspace',
];

/// What the running instance accepts as files from a later launch: absolute
/// paths of existing regular files named with [kSimcruxHandedOverExtensions].
/// The package checks it on both sides; the running instance's answer
/// decides. What is in the files is checked by the path that opens them.
SingleInstanceFilePolicy simcruxSingleInstanceFilePolicy() =>
    SingleInstanceFilePolicy(extensions: kSimcruxHandedOverExtensions);

/// The link policy the package requires of every running instance.
///
/// SimCrux registers no URL scheme, so no launch carries a link. A link
/// another process delivers anyway is dropped ([singleInstanceFilesToOpen]);
/// the scheme only keeps the policy valid.
SingleInstanceLinkPolicy simcruxSingleInstanceLinkPolicy() =>
    SingleInstanceLinkPolicy(schemes: const <String>['simcrux']);

/// The claim for the build whose freedesktop identity is [desktopApp]: the
/// rendezvous is named by its application id, so the open-core build and the
/// Pro build, which keep separate settings, each have their own.
SingleInstance simcruxSingleInstance(LinuxDesktopApp desktopApp) =>
    SingleInstance(
      appId: desktopApp.appId,
      policy: simcruxSingleInstanceLinkPolicy(),
      filePolicy: simcruxSingleInstanceFilePolicy(),
    );

/// The files this launch hands to a running instance: every argument made
/// absolute against [workingDirectory], when every argument names a file.
/// Empty otherwise, and the launch then hands nothing over.
///
/// [args] is the launch's whole command line. A launch that carries any
/// option (`--reset`, `--no-restore`, `--workspace`, `--session`, `--ci`,
/// `--allow-project-tooling`, a `--` separator, ...) asks for something the
/// running instance would not do with the files alone, so it runs on its
/// own, exactly as before. Relative paths are made absolute here because the
/// running instance has a different working directory.
List<String> singleInstanceLaunchFiles(
  List<String> args, {
  required String workingDirectory,
}) {
  if (args.isEmpty) return const <String>[];
  for (final arg in args) {
    if (arg.isEmpty || arg.startsWith('-')) return const <String>[];
  }
  // join keeps an absolute argument as it is and puts a relative one under
  // the working directory.
  return List<String>.unmodifiable(<String>[
    for (final arg in args) p.join(workingDirectory, arg),
  ]);
}

/// The files the running instance opens for [delivery]: the paths of a
/// files delivery, in order; nothing for a link (SimCrux has no scheme) or an
/// activation request (SimCrux never asks for one).
List<String> singleInstanceFilesToOpen(SingleInstanceDelivery delivery) =>
    switch (delivery) {
      SingleInstanceFiles(:final paths) => paths,
      SingleInstanceLink() => const <String>[],
      SingleInstanceActivate() => const <String>[],
    };

/// Claims the single running instance, or hands this launch's files to it.
///
/// Returns null where nothing is claimed: on a host that delivers files to
/// the running application already (macOS), on one with no command line (the
/// browser), and under `flutter test` (`FLUTTER_TEST` set), so a test never
/// hands files to, or takes the claim from, a SimCrux the developer has open.
/// Otherwise the claim: [SingleInstanceDelivered] means the running instance
/// has the files and this process should exit; [SingleInstancePrimary] means
/// this is the running instance; [SingleInstanceStandalone] means carry on as
/// a launch that knows nothing of any other.
///
/// Files the policy refuses on this side (a directory, a missing file, a
/// type SimCrux does not register) are not offered: the launch claims as one
/// with nothing to hand over, so it becomes the running instance when there
/// is none and otherwise opens its own window, where the open path reports
/// what is wrong with them. A launch with nothing to hand over never waits.
///
/// [singleInstance] replaces the platform's claim and, being given, switches
/// the claim on for any host; it exists for tests.
Future<SingleInstanceClaim?> claimSingleInstance({
  required LinuxDesktopApp desktopApp,
  required List<String> launchFiles,
  SingleInstance? singleInstance,
  Map<String, String>? environment,
}) async {
  if (singleInstance == null) {
    if (!handsFilesToRunningInstance) return null;
    final env = environment ?? Platform.environment;
    if (env.containsKey('FLUTTER_TEST')) return null;
  }
  final instance = singleInstance ?? simcruxSingleInstance(desktopApp);
  final policy = instance.filePolicy;
  final offered =
      launchFiles.isNotEmpty && policy != null && policy.accepts(launchFiles);
  return await instance.claim(files: offered ? launchFiles : null);
}

/// The [IncomingFileService] of a running instance on Windows and Linux: the
/// files later launches hand over, each through the route a file macOS opens
/// the app with takes (`CliRegressionBootstrapper`).
///
/// It listens to [deliveries] at once and holds what arrives until the app
/// listens to [openedFiles], so files handed over during startup wait rather
/// than being lost; a later listener (the bootstrapper remounted under the
/// first-run agreement) picks up from there.
///
/// Used only where the runner delivers no files itself (Windows and Linux),
/// so there is no platform channel to merge with. What this process was
/// launched with is on its own command line.
class ForwardedIncomingFileService extends IncomingFileService {
  /// Receives the files in [deliveries].
  ForwardedIncomingFileService(
    Stream<SingleInstanceDelivery> deliveries, {
    this.onFiles,
  }) : super(supported: false) {
    _subscription = deliveries.listen(_take);
  }

  /// Runs once per delivery that carries files, before they are passed on:
  /// the app brings its window forward here.
  final void Function()? onFiles;
  late final StreamSubscription<SingleInstanceDelivery> _subscription;
  final List<String> _pending = <String>[];
  MultiStreamController<String>? _listener;

  void _take(SingleInstanceDelivery delivery) {
    final paths = singleInstanceFilesToOpen(delivery);
    if (paths.isEmpty) {
      _log.info('Ignored a single-instance delivery SimCrux does not take.');
      return;
    }
    onFiles?.call();
    final listener = _listener;
    if (listener == null) {
      _pending.addAll(paths);
    } else {
      paths.forEach(listener.add);
    }
  }

  @override
  Stream<String> openedFiles() => Stream<String>.multi((controller) {
    _listener = controller;
    _pending
      ..forEach(controller.add)
      ..clear();
    controller.onCancel = () {
      if (identical(_listener, controller)) _listener = null;
    };
  });

  /// Stops receiving; files still held are dropped. For tests.
  Future<void> close() => _subscription.cancel();
}

/// How long an exit request waits for the claim to be released.
const Duration _releaseBudget = Duration(seconds: 2);

/// Releases [primary] when the app is asked to exit, then lets the exit go
/// ahead. Never vetoes.
///
/// An orderly quit (a window close, a quit from the system, and on Linux
/// SIGTERM and SIGHUP, which reach Dart as the same request) closes the claim
/// here, which removes the socket, the advert and the lock file instead of
/// leaving them for the next launch to clear.
///
/// Needs the widgets binding. Returns the listener, which stays registered
/// with the binding until disposed.
AppLifecycleListener releaseSingleInstanceOnExit(
  SingleInstancePrimary primary,
) => AppLifecycleListener(
  onExitRequested: () async {
    try {
      await primary.close().timeout(_releaseBudget);
    } on Object {
      // Best effort: the process ending releases the lock as well.
    }
    return AppExitResponse.exit;
  },
);
