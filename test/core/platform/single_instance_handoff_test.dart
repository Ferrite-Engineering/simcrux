// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crux_single_instance/crux_single_instance.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/app.dart';
import 'package:simcrux/core/platform/linux_desktop_identity.dart';
import 'package:simcrux/core/platform/single_instance_handoff.dart';

// On Windows and Linux every file a file manager opens starts a new process.
// A launch that names only files hands them to the running instance and
// ends; the running instance opens them by the route a file macOS opens the
// app with takes. Run over a real claim in a private directory, on the
// transport this host has, so every case here runs on Linux.

/// The transport this host would use.
SingleInstanceTransport get _transport => Platform.isWindows
    ? SingleInstanceTransport.loopbackTcp
    : SingleInstanceTransport.unixSocket;

/// A claim in a private directory of its own. The id is short because a Unix
/// socket path must fit `sun_path`.
SingleInstance _instance(String directory) => SingleInstance(
  appId: 'sc.test',
  policy: simcruxSingleInstanceLinkPolicy(),
  filePolicy: simcruxSingleInstanceFilePolicy(),
  directory: directory,
  transport: _transport,
);

/// A fake claim: records what each launch offered, then claims for real in
/// the private directory.
class _RecordingInstance extends SingleInstance {
  _RecordingInstance(String directory)
    : super(
        appId: 'sc.test',
        policy: simcruxSingleInstanceLinkPolicy(),
        filePolicy: simcruxSingleInstanceFilePolicy(),
        directory: directory,
        transport: _transport,
      );

  /// The files each claim offered, null for a launch with none.
  final List<List<String>?> offered = <List<String>?>[];

  @override
  Future<SingleInstanceClaim> claim({
    String? link,
    List<String>? files,
    bool activateIfRunning = false,
    bool? acceptActivation,
  }) {
    offered.add(files);
    return super.claim(
      link: link,
      files: files,
      activateIfRunning: activateIfRunning,
      acceptActivation: acceptActivation,
    );
  }
}

void main() {
  late Directory tmp;
  late String dir;
  late String project;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('scsi');
    dir = p.join(tmp.path, 'd');
    project = p.join(tmp.path, 'simcrux.yaml');
    File(project).writeAsStringSync("version: '1'\n");
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // A socket still closing; the directory is in the system temp.
    }
  });

  group('what a launch hands over', () {
    // Expected values are written out by hand from the rule: every argument
    // a file, made absolute against the launch's working directory.
    final base = p.join(Directory.systemTemp.path, 'w');
    final absolute = p.join(Directory.systemTemp.path, 'a', 'cpu.yaml');

    test('every argument a file: all of them, absolute', () {
      expect(
        singleInstanceLaunchFiles(<String>[
          absolute,
          'regress.yml',
        ], workingDirectory: base),
        <String>[absolute, p.join(base, 'regress.yml')],
      );
    });

    test('nothing named: nothing handed over', () {
      expect(
        singleInstanceLaunchFiles(const <String>[], workingDirectory: base),
        isEmpty,
      );
    });

    for (final args in <List<String>>[
      <String>['--reset', 'simcrux.yaml'],
      <String>['simcrux.yaml', '--no-restore'],
      <String>['--workspace', 'team.simcrux-workspace'],
      <String>['--session', 'debug.simcrux-session'],
      <String>['--ci', 'simcrux.yaml'],
      <String>['--allow-project-tooling', 'simcrux.yaml'],
      <String>['--', 'simcrux.yaml'],
      <String>['-h'],
      <String>[''],
    ]) {
      test('$args carries more than files: nothing handed over', () {
        expect(
          singleInstanceLaunchFiles(args, workingDirectory: base),
          isEmpty,
        );
      });
    }
  });

  group('what the running instance opens', () {
    test('the paths of a files delivery, in order', () {
      expect(
        singleInstanceFilesToOpen(
          SingleInstanceFiles(const <String>['/w/b.yaml', '/w/a.crux-project']),
        ),
        <String>['/w/b.yaml', '/w/a.crux-project'],
      );
    });

    test('nothing for a link: SimCrux registers no scheme', () {
      expect(
        singleInstanceFilesToOpen(
          const SingleInstanceLink('simcrux://open?file=/w/simcrux.yaml'),
        ),
        isEmpty,
      );
    });

    test('nothing for an activation request: SimCrux never asks for one', () {
      expect(
        singleInstanceFilesToOpen(const SingleInstanceActivate()),
        isEmpty,
      );
    });
  });

  group('the file policy', () {
    test('it accepts exactly the extensions the desktop entry claims', () {
      // The desktop entry's declared types carry their own extensions; the two
      // YAML types are named only, and stand for `.yaml` and `.yml`.
      final claimed = <String>{
        for (final type in kSimcruxLinuxFileTypes) ...type.extensions,
        for (final list in kSimcruxLinuxYamlExtensions.values) ...list,
      };
      expect(kSimcruxHandedOverExtensions.toSet(), claimed);
    });

    test('every kind the desktop entry opens is accepted', () {
      final policy = simcruxSingleInstanceFilePolicy();
      for (final name in <String>[
        'simcrux.yaml',
        'regress.yml',
        'uart.crux-project',
        'debug.simcrux-session',
        'team.simcrux-workspace',
      ]) {
        final file = File(p.join(tmp.path, name))..writeAsStringSync('x');
        expect(policy.check(<String>[file.path]), isNull, reason: name);
      }
    });

    test('a stranger, a directory and a missing file are refused', () {
      final policy = simcruxSingleInstanceFilePolicy();
      final notes = File(p.join(tmp.path, 'notes.txt'))..writeAsStringSync('x');
      final design = Directory(p.join(tmp.path, 'uart.crux-project'))
        ..createSync();
      expect(
        policy.check(<String>[notes.path]),
        SingleInstanceFileRejection.extensionNotDeclared,
      );
      expect(policy.check(<String>[design.path]), isNotNull);
      expect(
        policy.check(<String>[p.join(tmp.path, 'gone.yaml')]),
        SingleInstanceFileRejection.notFound,
      );
    });
  });

  test('the rendezvous is named by the desktop identity', () {
    expect(
      simcruxSingleInstance(kSimcruxLinuxDesktopApp).appId,
      'com.ferriteengineering.simcrux',
    );
  });

  group('bootstrap', () {
    late int savedExitCode;
    setUp(() => savedExitCode = exitCode);
    tearDown(() => exitCode = savedExitCode);

    test('a launch naming a project hands it over and ends before a window, '
        'with exit status 0', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      final running = await _instance(dir).claim() as SingleInstancePrimary;
      addTearDown(running.close);
      final received = <SingleInstanceDelivery>[];
      final sub = running.deliveries.listen(received.add);
      addTearDown(sub.cancel);
      exitCode = 3;

      final handled = await bootstrap(
        args: <String>[project],
        singleInstance: _instance(dir),
      );

      expect(handled, isTrue, reason: 'the process ends; no app is mounted');
      expect(exitCode, 0);
      await _until(() => received.isNotEmpty);
      expect(received, <SingleInstanceDelivery>[
        SingleInstanceFiles(<String>[project]),
      ]);
    });

    test('a headless --ci run never claims the desktop instance', () async {
      // The desktop executable also runs `--ci` jobs, and CI runs those in
      // parallel: none of them may take the GUI's claim or hand its project
      // to a running window.
      TestWidgetsFlutterBinding.ensureInitialized();
      final fake = _RecordingInstance(dir);

      final handled = await IOOverrides.runZoned(
        () => bootstrap(
          args: <String>['--ci', p.join(tmp.path, 'missing', 'simcrux.yaml')],
          singleInstance: fake,
        ),
        stdout: _NullStdout.new,
        stderr: _NullStdout.new,
      );

      expect(handled, isTrue);
      expect(fake.offered, isEmpty, reason: '--ci took the claim');
      expect(File(p.join(dir, 'sc.test.lock')).existsSync(), isFalse);
    });
  });

  group('claimSingleInstance', () {
    test('a launch with no files is not delivered anywhere: a plain second '
        'launch keeps its own window', () async {
      final running = await _instance(dir).claim() as SingleInstancePrimary;
      addTearDown(running.close);

      final claim = await claimSingleInstance(
        desktopApp: kSimcruxLinuxDesktopApp,
        launchFiles: const <String>[],
        singleInstance: _instance(dir),
      );

      expect(
        (claim! as SingleInstanceStandalone).reason,
        SingleInstanceStandaloneReason.anotherInstanceRuns,
      );
    });

    test('a launch with an option beside its file runs on its own', () async {
      final running = await _instance(dir).claim() as SingleInstancePrimary;
      addTearDown(running.close);
      final received = <SingleInstanceDelivery>[];
      final sub = running.deliveries.listen(received.add);
      addTearDown(sub.cancel);

      final claim = await claimSingleInstance(
        desktopApp: kSimcruxLinuxDesktopApp,
        launchFiles: singleInstanceLaunchFiles(<String>[
          '--reset',
          project,
        ], workingDirectory: tmp.path),
        singleInstance: _instance(dir),
      );

      expect(claim, isA<SingleInstanceStandalone>());
      expect(received, isEmpty);
    });

    for (final (what, path) in <(String, String Function(String))>[
      ('a missing file', (root) => p.join(root, 'gone.yaml')),
      (
        'a file SimCrux does not open',
        (root) {
          final notes = p.join(root, 'notes.txt');
          File(notes).writeAsStringSync('x');
          return notes;
        },
      ),
      (
        'a design directory',
        (root) {
          final design = p.join(root, 'uart');
          Directory(design).createSync();
          return design;
        },
      ),
    ]) {
      test('$what is not handed over: the launch opens it in its own window, '
          'where the open path reports it', () async {
        final running = await _instance(dir).claim() as SingleInstancePrimary;
        addTearDown(running.close);
        final received = <SingleInstanceDelivery>[];
        final sub = running.deliveries.listen(received.add);
        addTearDown(sub.cancel);
        final fake = _RecordingInstance(dir);

        final claim = await claimSingleInstance(
          desktopApp: kSimcruxLinuxDesktopApp,
          launchFiles: <String>[path(tmp.path)],
          singleInstance: fake,
        );

        expect(
          (claim! as SingleInstanceStandalone).reason,
          SingleInstanceStandaloneReason.anotherInstanceRuns,
        );
        expect(fake.offered, <List<String>?>[null]);
        expect(received, isEmpty);
      });
    }

    test('a refused file does not stop the launch becoming the running '
        'instance when there is none', () async {
      final claim = await claimSingleInstance(
        desktopApp: kSimcruxLinuxDesktopApp,
        launchFiles: <String>[p.join(tmp.path, 'gone.yaml')],
        singleInstance: _instance(dir),
      );

      expect(claim, isA<SingleInstancePrimary>());
      await (claim! as SingleInstancePrimary).close();
    });

    test('the running instance refuses a file that went away after the '
        'launch checked it', () async {
      // The running instance checks again, and its answer decides: the
      // launch runs on its own and opens (and reports) the file itself.
      final running = await SingleInstance(
        appId: 'sc.test',
        policy: simcruxSingleInstanceLinkPolicy(),
        // Only `.yml`: the running instance does not take this `.yaml`.
        filePolicy: SingleInstanceFilePolicy(extensions: const <String>['yml']),
        directory: dir,
        transport: _transport,
      ).claim();
      final primary = running as SingleInstancePrimary;
      addTearDown(primary.close);
      final received = <SingleInstanceDelivery>[];
      final sub = primary.deliveries.listen(received.add);
      addTearDown(sub.cancel);

      final claim = await claimSingleInstance(
        desktopApp: kSimcruxLinuxDesktopApp,
        launchFiles: <String>[project],
        singleInstance: _instance(dir),
      );

      expect(
        (claim! as SingleInstanceStandalone).reason,
        SingleInstanceStandaloneReason.refused,
      );
      expect(received, isEmpty);
    });

    test(
      'macOS, the browser and flutter test make no claim of their own',
      () async {
        // Under `flutter test` FLUTTER_TEST is set, so the platform's claim is
        // skipped on every host: a test never reaches a SimCrux the developer
        // has running.
        expect(
          await claimSingleInstance(
            desktopApp: kSimcruxLinuxDesktopApp,
            launchFiles: <String>[project],
            environment: const <String, String>{'FLUTTER_TEST': 'true'},
          ),
          isNull,
        );
        if (!handsFilesToRunningInstance) {
          expect(
            await claimSingleInstance(
              desktopApp: kSimcruxLinuxDesktopApp,
              launchFiles: <String>[project],
              environment: const <String, String>{},
            ),
            isNull,
          );
        }
      },
    );
  });

  group('ForwardedIncomingFileService', () {
    test('files handed over before anyone listens are held, not lost, and '
        'each delivery brings the window forward once', () async {
      final deliveries = StreamController<SingleInstanceDelivery>();
      var forward = 0;
      final service = ForwardedIncomingFileService(
        deliveries.stream,
        onFiles: () => forward++,
      );
      addTearDown(service.close);

      deliveries
        ..add(
          SingleInstanceFiles(const <String>['/w/a.yaml', '/w/b.crux-project']),
        )
        ..add(const SingleInstanceLink('simcrux://x'))
        ..add(const SingleInstanceActivate());
      await _until(() => forward > 0);
      // Let the link and the activation arrive too.
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final seen = <String>[];
      final sub = service.openedFiles().listen(seen.add);
      await _until(() => seen.length >= 2);
      expect(seen, <String>['/w/a.yaml', '/w/b.crux-project']);
      expect(forward, 1, reason: 'the link and the activation open nothing');

      // The bootstrapper remounted listens again and gets what comes next.
      await sub.cancel();
      final later = <String>[];
      final again = service.openedFiles().listen(later.add);
      addTearDown(again.cancel);
      deliveries.add(SingleInstanceFiles(const <String>['/w/c.yml']));
      await _until(() => later.isNotEmpty);
      expect(later, <String>['/w/c.yml']);
      expect(seen, hasLength(2));
    });

    test(
      "a real hand-over arrives on the running instance's opened files",
      () async {
        final primary = await _instance(dir).claim() as SingleInstancePrimary;
        addTearDown(primary.close);
        final service = ForwardedIncomingFileService(primary.deliveries);
        addTearDown(service.close);
        final arrived = service.openedFiles().first;

        final second = await claimSingleInstance(
          desktopApp: kSimcruxLinuxDesktopApp,
          launchFiles: <String>[project],
          singleInstance: _instance(dir),
        );

        expect(second, isA<SingleInstanceDelivered>());
        expect(await arrived.timeout(const Duration(seconds: 5)), project);
      },
    );
  });

  test('an exit request releases the running instance and lets the exit go '
      'ahead', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final primary = await _instance(dir).claim() as SingleInstancePrimary;
    addTearDown(primary.close);
    final listener = releaseSingleInstanceOnExit(primary);
    addTearDown(listener.dispose);
    final advert = File(p.join(dir, 'sc.test.json'));
    expect(advert.existsSync(), isTrue);

    // What the engine sends Dart when it is asked to quit.
    final reply = Completer<Object?>();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          SystemChannels.platform.name,
          SystemChannels.platform.codec.encodeMethodCall(
            const MethodCall('System.requestAppExit'),
          ),
          (data) => reply.complete(
            data == null
                ? null
                : SystemChannels.platform.codec.decodeEnvelope(data),
          ),
        );

    expect(await reply.future, <String, Object?>{'response': 'exit'});
    expect(advert.existsSync(), isFalse, reason: 'the advert left with it');
    // The lock is free again: the next launch becomes the running instance.
    final next = await _instance(dir).claim();
    expect(next, isA<SingleInstancePrimary>());
    await (next as SingleInstancePrimary).close();
  });

  // The running instance's wiring ends in runApp, so its shape is checked: the
  // claim is made from the launch's whole command line and named by the
  // build's identity, a delivered launch ends, the running instance releases
  // on exit, and what later launches hand over reaches the incoming-file
  // route.
  test(
    'bootstrap claims, ends a delivered launch, and routes what arrives',
    () {
      final app = File(p.join('lib', 'app.dart')).readAsStringSync();
      expect(app, contains('claimSingleInstance('));
      expect(
        app,
        matches(RegExp(r'singleInstanceLaunchFiles\(\s*args,')),
        reason: 'the claim is made from the whole command line',
      );
      expect(app, contains('desktopApp: linuxDesktopApp ?? '));
      expect(app, contains('is SingleInstanceDelivered'));
      expect(app, contains('releaseSingleInstanceOnExit(claim)'));
      expect(app, contains('ForwardedIncomingFileService('));
      expect(
        app,
        contains(
          'incomingFileServiceProvider.overrideWithValue(forwardedFiles)',
        ),
      );
    },
  );
}

/// A [Stdout] that drops what is written to it.
class _NullStdout implements Stdout {
  @override
  void write(Object? object) {}

  @override
  void writeln([Object? object = '']) {}

  @override
  void writeAll(Iterable<Object?> objects, [String separator = '']) {}

  @override
  Future<void> flush() async {}

  @override
  Object? noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Waits on the real event loop, a few milliseconds at a time, until [done]
/// holds or five seconds pass.
Future<void> _until(bool Function() done) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!done() && DateTime.now().isBefore(deadline)) {
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
