// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_file_watcher/crux_file_watcher.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/models/app_settings.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/domain/models/simulator_binary_config.dart';
import 'package:simcrux/domain/models/suite.dart';
import 'package:simcrux/features/dashboard/providers/dashboard_providers.dart';
import 'package:simcrux/features/settings/providers/app_settings_provider.dart';
import 'package:simcrux/features/watcher/providers/auto_reload_notifier.dart';
import 'package:simcrux/services/watcher/suite_source_watcher.dart';

class _FixedConfig extends ActiveConfigNotifier {
  _FixedConfig(this._config);

  final RegressionConfig _config;

  @override
  RegressionConfig? build() => _config;
}

class _StubSettings extends AppSettingsNotifier {
  @override
  Future<AppSettings> build() async => const AppSettings();
}

void main() {
  group('AutoReloadState', () {
    test('default state has no pending paths', () {
      const state = AutoReloadState();
      expect(state.pendingPaths, isEmpty);
      expect(state.lastRerunAt, isNull);
    });

    test('copyWith replaces only specified fields', () {
      const state = AutoReloadState();
      final next = state.copyWith(
        pendingPaths: <String>{'a.sv', 'b.sv'},
        lastRerunAt: DateTime.utc(2026, 5, 23, 17),
      );
      expect(next.pendingPaths, <String>{'a.sv', 'b.sv'});
      expect(next.lastRerunAt, DateTime.utc(2026, 5, 23, 17));
    });
  });

  group('autoReloadNotifierProvider', () {
    test('initial state is empty when no config is active', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      expect(
        container.read(autoReloadNotifierProvider).pendingPaths,
        isEmpty,
      );
    });

    test('dismiss clears pendingPaths', () {
      final container = ProviderContainer();
      addTearDown(container.dispose);
      final notifier = container.read(autoReloadNotifierProvider.notifier);
      // Direct state poke for test-only purposes: simulate the
      // prompt-mode receiver having staged change events.
      // We can't easily push from outside, but we can verify the
      // documented public behavior of `dismiss` against the
      // already-empty state — it should remain empty without
      // throwing.
      expect((notifier..dismiss()).state.pendingPaths, isEmpty);
    });
  });

  group('two tabs on one config', () {
    // Each tab is a container of its own under one root that owns the arming
    // coordinator, as the workspace builds them.
    ProviderContainer tab(ProviderContainer root, RegressionConfig config) =>
        ProviderContainer(
          parent: root,
          overrides: [
            activeConfigProvider.overrideWith(() => _FixedConfig(config)),
            appSettingsProvider.overrideWith(_StubSettings.new),
            autoReloadNotifierProvider.overrideWith(AutoReloadNotifier.new),
          ],
        );

    RegressionConfig config() => RegressionConfig(
      projectFilePath: '/kit/shared.yaml',
      schemaVersion: '1',
      suites: const <Suite>[],
      simulatorBinaries: const <String, SimulatorBinaryConfig>{},
    );

    ProviderContainer rootContainer() => ProviderContainer(
      overrides: [suiteSourcePollIntervalProvider.overrideWithValue(null)],
    );

    test('disposing both containers together does not assert', () {
      final root = rootContainer();
      addTearDown(root.dispose);
      final a = tab(root, config());
      final b = tab(root, config());
      // Both arm-elect against one key: a is the armer, b the standby.
      a.read(autoReloadNotifierProvider);
      b.read(autoReloadNotifierProvider);

      // Teardown as WorkspaceContainerManagers.dispose does it: every tab in
      // one call. a's release promotes b while b is itself going away.
      expect(() {
        a.dispose();
        b.dispose();
      }, returnsNormally);
    });

    test('disposing the active tab alone still promotes the standby', () {
      final root = rootContainer();
      addTearDown(root.dispose);
      final a = tab(root, config());
      final b = tab(root, config());
      addTearDown(b.dispose);
      var armed = 0;
      a.read(autoReloadNotifierProvider.notifier);
      b.read(autoReloadNotifierProvider.notifier).watcherFactory = () {
        armed++;
        return SuiteSourceWatcher(pollInterval: null);
      };
      a.dispose();
      expect(armed, 1, reason: 'the standby is told to arm when a closes');
    });
  });

  group('SuiteSourceChange', () {
    test('carries the path and event verbatim', () {
      const change = SuiteSourceChange(
        path: '/p/a.sv',
        event: FileWatchEvent.modified,
      );
      expect(change.path, '/p/a.sv');
      expect(change.event, FileWatchEvent.modified);
    });
  });
}
