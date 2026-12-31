// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:crux_settings/crux_settings.dart';
import 'package:crux_workspace/crux_workspace.dart' as crux;
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simcrux/domain/models/app_settings.dart';
import 'package:simcrux/features/settings/providers/app_settings_provider.dart';
import 'package:simcrux/features/workspace/domain/simcrux_tab_payload.dart';
import 'package:simcrux/features/workspace/providers/container_managers.dart';
import 'package:simcrux/features/workspace/providers/simcrux_pane_overrides.dart';
import 'package:simcrux/features/workspace/providers/simcrux_tab_overrides.dart';
import 'package:simcrux/features/workspace/providers/workspace_provider.dart';
import 'package:simcrux/features/workspace/screens/workspace_screen.dart';
import 'package:simcrux/features/workspace/services/simcrux_workspace_codec.dart';
import 'package:simcrux/features/workspace/widgets/pane_trailing_actions.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/settings/simcrux_settings_codec.dart';

import '../../../support/answered_telemetry.dart';

/// The two-phase container wiring from `bootstrap()` in `lib/app.dart`, as in
/// `workspace_screen_test.dart`, over a workspace directory the test owns.
class _Harness {
  _Harness._(this.scoped);

  final ProviderContainer scoped;

  static Future<_Harness> create({
    required Directory workspaceDir,
    required SharedPreferences prefs,
  }) async {
    late final WorkspaceContainerManagers managers;
    final root = ProviderContainer(
      retry: (_, _) => null,
      overrides: [
        ...answeredTelemetryOverrides(),
        settingsServiceProvider.overrideWithValue(
          SettingsService<AppSettings>(
            const SimcruxSettingsCodec(),
            prefsOverride: prefs,
          ),
        ),
        simcruxWorkspaceServiceProvider.overrideWithValue(
          crux.WorkspaceService<SimcruxTabPayload>(
            codec: const SimcruxWorkspaceCodec(),
            directoryFactory: () async => workspaceDir,
          ),
        ),
        workspaceContainerManagersProvider.overrideWith((_) => managers),
      ],
    );
    addTearDown(root.dispose);
    managers = WorkspaceContainerManagers(
      tabs: crux.TabContainerManager(
        rootContainer: root,
        overridesFactory: root.read(simcruxTabOverridesFactoryProvider),
      ),
      panes: crux.PaneContainerManager(
        rootContainer: root,
        overridesFactory: simcruxPaneOverrides,
      ),
    );
    addTearDown(managers.dispose);
    final scoped = ProviderContainer(
      parent: root,
      overrides: [
        workspaceContainerManagersProvider.overrideWithValue(managers),
      ],
    );
    addTearDown(scoped.dispose);
    await scoped.read(workspaceProvider.future);
    return _Harness._(scoped);
  }

  Widget wrap({Locale locale = const Locale('en')}) =>
      UncontrolledProviderScope(
        container: scoped,
        child: MaterialApp(
          locale: locale,
          localizationsDelegates: const [
            L10N.delegate,
            cruxMaterialLocalizationsDelegate,
            GlobalWidgetsLocalizations.delegate,
            cruxCupertinoLocalizationsDelegate,
          ],
          supportedLocales: L10N.supportedLocales,
          home: const WorkspaceScreen(),
        ),
      );

  crux.Workspace<SimcruxTabPayload> get workspace =>
      scoped.read(workspaceProvider).requireValue;
}

/// The tab bar's Split Pane Right button, the resizable divider between the two
/// panes it makes, and the ratio the divider leaves in the saved workspace.
void main() {
  late Directory workspaceDir;
  late SharedPreferences prefs;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    workspaceDir = Directory.systemTemp.createTempSync('simcrux_split_pane_');
  });

  tearDown(() {
    if (workspaceDir.existsSync()) {
      workspaceDir.deleteSync(recursive: true);
    }
  });

  const splitter = ValueKey<String>('paneSplitter');

  Future<_Harness> boot(WidgetTester tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    // Hydrating reads workspace.json, real file I/O, which never completes
    // inside the fake-async test zone.
    final harness = (await tester.runAsync(
      () => _Harness.create(workspaceDir: workspaceDir, prefs: prefs),
    ))!;
    await tester.pumpWidget(harness.wrap());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    return harness;
  }

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  /// The button's tap starts the split on the real event loop (it writes the
  /// workspace); poll, with a bound, until the second pane is there.
  Future<void> awaitSplit(WidgetTester tester, _Harness h) async {
    for (var i = 0; i < 100 && h.workspace.panes.length < 2; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump();
    }
    await settle(tester);
  }

  Future<void> openTab(WidgetTester tester, _Harness h, String name) async {
    // openTab's save path does real file I/O, which never completes inside the
    // fake-async test zone.
    await tester.runAsync(
      () => h.scoped
          .read(workspaceProvider.notifier)
          .openTab(
            displayName: name,
            payload: SimcruxTabPayload(configPath: ''),
          ),
    );
    await settle(tester);
  }

  /// Writes what is pending, then unmounts so no timer stays pending.
  Future<void> finish(WidgetTester tester, _Harness h) async {
    await tester.runAsync(
      h.scoped.read(workspaceProvider.notifier).flushPendingSave,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(milliseconds: 100));
  }

  Future<void> drag(WidgetTester tester, double dx, int steps) async {
    final gesture = await tester.startGesture(
      tester.getCenter(find.byKey(splitter)),
      kind: PointerDeviceKind.mouse,
    );
    for (var i = 0; i < steps; i++) {
      await gesture.moveBy(Offset(dx, 0));
      await tester.pump();
    }
    await gesture.up();
    await tester.pump(kDoubleTapTimeout);
    await settle(tester);
  }

  testWidgets('the split button appears with a second tab in the one pane, '
      'and carries the action name and its shortcut', (tester) async {
    final h = await boot(tester);
    await openTab(tester, h, 'a.yaml');
    expect(find.byKey(kTabBarSplitPaneRightButtonKey), findsNothing);

    await openTab(tester, h, 'b.yaml');
    final button = find.byKey(kTabBarSplitPaneRightButtonKey);
    expect(button, findsOneWidget);
    final l10n = L10N.of(tester.element(find.byType(Scaffold).first));
    final tooltip = tester.widget<CruxIconButton>(button).tooltip;
    expect(tooltip, startsWith(l10n.actionSplitPaneRight));
    expect(tooltip, contains('('));
    expect(
      tester.widget<CruxIconButton>(button).icon,
      isA<Icon>().having((i) => i.icon, 'icon', Icons.vertical_split),
    );
    await finish(tester, h);
  });

  testWidgets('the button is named in every shipped locale', (tester) async {
    final h = await boot(tester);
    await openTab(tester, h, 'a.yaml');
    await openTab(tester, h, 'b.yaml');
    for (final locale in const [
      Locale('en'),
      Locale('zh', 'CN'),
      Locale('zh'),
      Locale('ja'),
      Locale('ko'),
    ]) {
      await tester.pumpWidget(h.wrap(locale: locale));
      await settle(tester);
      final l10n = L10N.of(tester.element(find.byType(Scaffold).first));
      expect(l10n.localeName, locale.toString(), reason: '$locale');
      final button = find.byKey(kTabBarSplitPaneRightButtonKey);
      expect(button, findsOneWidget, reason: '$locale');
      expect(
        tester.widget<CruxIconButton>(button).tooltip,
        startsWith(l10n.actionSplitPaneRight),
        reason: '$locale',
      );
      expect(tester.takeException(), isNull, reason: '$locale');
    }
    await finish(tester, h);
  });

  testWidgets('tapping it makes a second pane, and the button goes with the '
      'single pane', (tester) async {
    final h = await boot(tester);
    await openTab(tester, h, 'a.yaml');
    await openTab(tester, h, 'b.yaml');
    expect(h.workspace.panes, hasLength(1));

    await tester.tap(find.byKey(kTabBarSplitPaneRightButtonKey));
    await awaitSplit(tester, h);

    final ws = h.workspace;
    expect(ws.panes, hasLength(2));
    expect(
      ws.panes.map((p) => ws.tabsForPane(p.id).length),
      everyElement(1),
      reason: 'no pane is left empty',
    );
    expect(find.byKey(splitter), findsOneWidget);
    expect(find.byKey(kTabBarSplitPaneRightButtonKey), findsNothing);
    await finish(tester, h);
  });

  testWidgets('dragging the divider resizes the panes and stores the ratio '
      'when the drag ends', (tester) async {
    final h = await boot(tester);
    await openTab(tester, h, 'a.yaml');
    await openTab(tester, h, 'b.yaml');
    await tester.tap(find.byKey(kTabBarSplitPaneRightButtonKey));
    await awaitSplit(tester, h);
    expect(h.workspace.splitFraction, isNull);

    final before = tester.getCenter(find.byKey(splitter)).dx;
    await drag(tester, -40, 8);

    final after = tester.getCenter(find.byKey(splitter)).dx;
    expect(after, lessThan(before - 200));
    final stored = h.workspace.splitFraction;
    expect(stored, isNotNull);
    expect(stored, lessThan(0.5));
    await finish(tester, h);
  });

  testWidgets('the ratio is in the saved workspace and a relaunch restores '
      'it', (tester) async {
    final first = await boot(tester);
    await openTab(tester, first, 'a.yaml');
    await openTab(tester, first, 'b.yaml');
    await tester.tap(find.byKey(kTabBarSplitPaneRightButtonKey));
    await awaitSplit(tester, first);
    await drag(tester, 40, 6);
    final stored = first.workspace.splitFraction;
    expect(stored, isNotNull);
    expect(stored, greaterThan(0.5));
    await finish(tester, first);

    final file = File(
      '${workspaceDir.path}${Platform.pathSeparator}workspace.json',
    );
    final json = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    expect(json['splitFraction'], closeTo(stored!, 1e-9));

    final second = await boot(tester);
    expect(second.workspace.panes, hasLength(2));
    expect(second.workspace.splitFraction, closeTo(stored, 1e-9));
    await finish(tester, second);
  });
}
