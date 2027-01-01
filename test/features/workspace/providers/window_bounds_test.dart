// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// SimCrux remembers its window's size and place on Windows and Linux: the
/// geometry persister calls `setWindowBounds`, and the next launch reads it
/// back with `peekPersistedWindowBounds` before the first frame. The shared
/// half (the peek, the display fitting, the debounce, the platform gate) is
/// tested in `crux_window_chrome`; this pins SimCrux's half, that the two
/// agree on the file and that a launch which kept the last session on disk
/// keeps it.
library;

import 'dart:async';
import 'dart:io';

import 'package:crux_window_chrome/crux_window_chrome.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/features/workspace/domain/simcrux_tab_payload.dart';
import 'package:simcrux/features/workspace/providers/workspace_provider.dart';
import 'package:simcrux/features/workspace/services/simcrux_workspace_codec.dart';

import '../../../support/answered_telemetry.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('simcrux-window-bounds-');
  });

  tearDown(() async {
    if (tempDir.existsSync()) await tempDir.delete(recursive: true);
  });

  ProviderContainer launch({bool restore = true}) {
    final dir = tempDir;
    final container = ProviderContainer(
      overrides: [
        ...answeredTelemetryOverrides(),
        simcruxWorkspaceServiceProvider.overrideWithValue(
          WorkspaceService<SimcruxTabPayload>(
            codec: const SimcruxWorkspaceCodec(),
            directoryFactory: () async => dir,
            logger: (_) {},
          ),
        ),
        workspaceProvider.overrideWith(
          () => SimcruxWorkspaceNotifier(restoreGate: () async => restore),
        ),
      ],
    );
    addTearDown(container.dispose);
    return container;
  }

  Future<WindowBounds?> peek() =>
      peekPersistedWindowBounds(directoryFactory: () async => tempDir);

  SimcruxTabPayload config(String name) =>
      SimcruxTabPayload(configPath: p.join(tempDir.path, name, 'simcrux.yaml'));

  const bounds = WindowBounds(
    left: 2560,
    top: 30,
    width: 1700,
    height: 1050,
    maximized: true,
  );

  test('the launch-time peek reads back what setWindowBounds saved', () async {
    final c = launch();
    final notifier = c.read(workspaceProvider.notifier);
    await c.read(workspaceProvider.future);

    await notifier.setWindowBounds(bounds);
    await notifier.flushPendingSave();

    expect(await peek(), bounds);
  });

  test('recording the geometry keeps the tabs and a later call wins', () async {
    final c = launch();
    final notifier = c.read(workspaceProvider.notifier);
    await c.read(workspaceProvider.future);
    await notifier.openTab(displayName: 'cpu', payload: config('cpu'));

    await notifier.setWindowBounds(const WindowBounds(width: 900, height: 600));
    await notifier.setWindowBounds(bounds);
    await notifier.flushPendingSave();

    final ws = c.read(workspaceProvider).requireValue;
    expect(ws.tabs, hasLength(1));
    expect(windowBoundsFromExtras(ws.extras), bounds);
    expect(await peek(), bounds);
  });

  group('a launch that did not restore', () {
    const resized = WindowBounds(width: 1000, height: 700);

    /// The previous session: one tab and [bounds]. Returns the document.
    Future<String> previousSession() async {
      final first = launch();
      final notifier = first.read(workspaceProvider.notifier);
      await first.read(workspaceProvider.future);
      await notifier.openTab(displayName: 'cpu', payload: config('cpu'));
      await notifier.setWindowBounds(bounds);
      await notifier.flushPendingSave();
      return File(p.join(tempDir.path, 'workspace.json')).readAsStringSync();
    }

    /// "Restore tabs on launch" off, or `--no-restore`, with the window
    /// persister's recorder writing through setWindowBounds, as
    /// `lib/app.dart` wires it. Returns the notifier, the recorder and a
    /// future for its first write.
    Future<(SimcruxWorkspaceNotifier, WindowGeometryRecorder, Future<void>)>
    preservedLaunch(WindowBounds Function() window) async {
      final c = launch(restore: false);
      final notifier = c.read(workspaceProvider.notifier);
      await c.read(workspaceProvider.future);
      final firstWrite = Completer<void>();
      final recorder = WindowGeometryRecorder(
        read: () async => window(),
        write: (b) async {
          await notifier.setWindowBounds(b);
          if (!firstWrite.isCompleted) firstWrite.complete();
        },
        debounce: const Duration(milliseconds: 1),
      );
      addTearDown(recorder.dispose);
      return (notifier, recorder, firstWrite.future);
    }

    test('keeps the last session on disk through a resize', () async {
      final kept = await previousSession();
      var window = bounds;
      final (notifier, recorder, written) = await preservedLaunch(
        () => window,
      );

      window = resized;
      recorder.schedule();
      await written.timeout(const Duration(seconds: 5));
      await notifier.flushPendingSave();
      expect(
        File(p.join(tempDir.path, 'workspace.json')).readAsStringSync(),
        kept,
      );
      expect(notifier.preservesPreviousSession, isTrue);
    });

    test('a resize recorded before the first change reaches the disk with '
        'it, and the close-time write keeps it', () async {
      await previousSession();
      var window = bounds;
      final (notifier, recorder, written) = await preservedLaunch(
        () => window,
      );

      window = resized;
      recorder.schedule();
      await written.timeout(const Duration(seconds: 5));

      // The user opens a project: a new session. Nothing calls
      // setWindowBounds again until the window closes.
      await notifier.openTab(displayName: 'alu', payload: config('alu'));
      await notifier.flushPendingSave();
      expect(await peek(), resized, reason: 'saved with the first change');

      await recorder.flush();
      await notifier.flushPendingSave();
      expect(await peek(), resized);
    });

    test(
      'with no resize, the first change keeps the previous geometry',
      () async {
        await previousSession();
        final (notifier, _, _) = await preservedLaunch(() => bounds);

        await notifier.openTab(displayName: 'alu', payload: config('alu'));
        await notifier.flushPendingSave();
        expect(await peek(), bounds);
      },
    );
  });
}
