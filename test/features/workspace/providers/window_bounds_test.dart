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

  test(
    'a launch that did not restore keeps the last session on disk through '
    'a resize, and records the geometry once the user changes something',
    () async {
      final first = launch();
      final firstNotifier = first.read(workspaceProvider.notifier);
      await first.read(workspaceProvider.future);
      await firstNotifier.openTab(displayName: 'cpu', payload: config('cpu'));
      await firstNotifier.setWindowBounds(bounds);
      await firstNotifier.flushPendingSave();
      final file = File(p.join(tempDir.path, 'workspace.json'));
      final kept = file.readAsStringSync();

      // "Restore tabs on launch" off, or `--no-restore`: the resize must not
      // replace the kept session.
      final second = launch(restore: false);
      final notifier = second.read(workspaceProvider.notifier);
      await second.read(workspaceProvider.future);
      await notifier.setWindowBounds(
        const WindowBounds(width: 1000, height: 700),
      );
      await notifier.flushPendingSave();
      expect(file.readAsStringSync(), kept);
      expect(await peek(), bounds);

      // The user opens a project: a new session, and the geometry follows it.
      await notifier.openTab(displayName: 'alu', payload: config('alu'));
      await notifier.setWindowBounds(
        const WindowBounds(width: 1000, height: 700),
      );
      await notifier.flushPendingSave();
      expect(await peek(), const WindowBounds(width: 1000, height: 700));
    },
  );
}
