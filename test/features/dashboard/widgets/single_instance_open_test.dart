// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0
// LOCALE_SWEEP_EXEMPT: asserts which tabs a handed-over file opens, not what
// any label says; the bootstrapper's locale sweep is in
// cli_regression_bootstrapper_test.dart.

@TestOn('vm')
library;

import 'dart:async';
import 'dart:io';

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:crux_settings/crux_settings.dart';
import 'package:crux_single_instance/crux_single_instance.dart';
import 'package:crux_workspace/crux_workspace.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simcrux/core/cli/cli_args.dart';
import 'package:simcrux/core/cli/cli_args_provider.dart';
import 'package:simcrux/core/platform/incoming_file_service.dart';
import 'package:simcrux/core/platform/linux_desktop_identity.dart';
import 'package:simcrux/core/platform/single_instance_handoff.dart';
import 'package:simcrux/domain/models/app_settings.dart';
import 'package:simcrux/features/dashboard/widgets/cli_regression_bootstrapper.dart';
import 'package:simcrux/features/settings/providers/app_settings_provider.dart';
import 'package:simcrux/features/workspace/domain/simcrux_tab_payload.dart';
import 'package:simcrux/features/workspace/providers/workspace_provider.dart';
import 'package:simcrux/features/workspace/services/simcrux_workspace_codec.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/settings/simcrux_settings_codec.dart';

import '../../../support/answered_telemetry.dart';

// What a later launch on Windows or Linux hands the running SimCrux opens in
// the running window, by the route a file macOS opens the app with takes:
// `CliRegressionBootstrapper` reads `incomingFileServiceProvider`, which the
// running instance overrides with a `ForwardedIncomingFileService`. So a
// handed-over project loads through the same config loader, with the same
// project-tooling gate, the same manifest refusals and the same `cli`
// telemetry route as a command-line or Finder open, and nothing here is a
// second open path.

/// In-memory workspace store whose futures complete on the microtask queue,
/// for the reason `cli_regression_bootstrapper_test.dart` gives.
class _InMemoryWorkspaceService extends WorkspaceService<SimcruxTabPayload> {
  _InMemoryWorkspaceService() : super(codec: const SimcruxWorkspaceCodec());

  Workspace<SimcruxTabPayload> _auto = Workspace<SimcruxTabPayload>.empty();

  @override
  Future<Workspace<SimcruxTabPayload>> load() async => _auto;

  @override
  Future<void> save(Workspace<SimcruxTabPayload> workspace) async =>
      _auto = workspace;

  @override
  Future<Workspace<SimcruxTabPayload>> loadFromPath(String path) async =>
      throw WorkspaceLoadException(path: path, reason: 'no such document');

  @override
  Future<void> clear() async => _auto = Workspace<SimcruxTabPayload>.empty();

  @override
  Future<String?> sidecarPathFor(
    String tabId, {
    String extension = '.json',
  }) async => null;

  @override
  Future<void> deleteSidecar(
    String tabId, {
    String extension = '.json',
  }) async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;
  late Directory tmp;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    prefs = await SharedPreferences.getInstance();
    tmp = Directory.systemTemp.createTempSync('scsi_open');
  });

  tearDown(() {
    try {
      tmp.deleteSync(recursive: true);
    } on FileSystemException {
      // A socket still closing; the directory is in the system temp.
    }
  });

  /// Mounts the bootstrapper as the running instance's app does, with
  /// [service] standing where the claim puts it.
  Future<ProviderContainer> pump(
    WidgetTester tester,
    IncomingFileService service, {
    CliArgs args = const CliArgs(),
  }) async {
    final container = ProviderContainer(
      overrides: [
        ...answeredTelemetryOverrides(),
        cliArgsProvider.overrideWithValue(args),
        incomingFileServiceProvider.overrideWithValue(service),
        settingsServiceProvider.overrideWithValue(
          SettingsService<AppSettings>(
            const SimcruxSettingsCodec(),
            prefsOverride: prefs,
          ),
        ),
        simcruxWorkspaceServiceProvider.overrideWithValue(
          _InMemoryWorkspaceService(),
        ),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          localizationsDelegates: [
            L10N.delegate,
            cruxMaterialLocalizationsDelegate,
            GlobalWidgetsLocalizations.delegate,
            cruxCupertinoLocalizationsDelegate,
          ],
          supportedLocales: L10N.supportedLocales,
          home: CliRegressionBootstrapper(child: Scaffold(body: SizedBox())),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  List<String> openTabs(ProviderContainer container) => <String>[
    for (final tab in container.read(workspaceProvider).requireValue.tabs)
      tab.payload.configPath,
  ];

  Future<void> flush(ProviderContainer container) =>
      container.read(workspaceProvider.notifier).flushPendingSave();

  testWidgets('a project another launch handed over opens in a tab', (
    tester,
  ) async {
    final deliveries = StreamController<SingleInstanceDelivery>();
    var forward = 0;
    final service = ForwardedIncomingFileService(
      deliveries.stream,
      onFiles: () => forward++,
    );
    addTearDown(service.close);
    final container = await pump(tester, service);
    expect(openTabs(container), isEmpty);

    final project = p.join(tmp.path, 'cpu', 'simcrux.yaml');
    deliveries.add(SingleInstanceFiles(<String>[project]));
    await tester.pumpAndSettle();

    expect(openTabs(container), <String>[project]);
    expect(forward, 1, reason: 'the window comes forward');
    await flush(container);
  });

  testWidgets('a real second launch hands its project to this window', (
    tester,
  ) async {
    final dir = p.join(tmp.path, 'd');
    final project = p.join(tmp.path, 'simcrux.yaml');
    File(project).writeAsStringSync("version: '1'\n");
    SingleInstance instance() => SingleInstance(
      appId: 'sc.open',
      policy: simcruxSingleInstanceLinkPolicy(),
      filePolicy: simcruxSingleInstanceFilePolicy(),
      directory: dir,
      transport: Platform.isWindows
          ? SingleInstanceTransport.loopbackTcp
          : SingleInstanceTransport.unixSocket,
    );

    // The claim and the hand-over are real socket I/O, so they run on the
    // real event loop, and so does the running side's listener; what arrives
    // is held until the bootstrapper listens.
    final arrived = Completer<void>();
    final primary =
        (await tester.runAsync(
              () => instance().claim(),
            ))!
            as SingleInstancePrimary;
    addTearDown(() => tester.runAsync(primary.close));
    final service = (await tester.runAsync(
      () async => ForwardedIncomingFileService(
        primary.deliveries,
        onFiles: arrived.complete,
      ),
    ))!;
    addTearDown(service.close);
    final second = await tester.runAsync(
      () => claimSingleInstance(
        desktopApp: kSimcruxLinuxDesktopApp,
        launchFiles: <String>[project],
        singleInstance: instance(),
      ),
    );
    expect(second, isA<SingleInstanceDelivered>());
    // The running side has taken the delivery.
    await tester.runAsync(
      () => arrived.future.timeout(const Duration(seconds: 5)),
    );

    final container = await pump(tester, service);

    expect(openTabs(container), <String>[project]);
    await flush(container);
  });

  testWidgets('several files open in the order they were handed over, '
      'after the command line', (tester) async {
    final deliveries = StreamController<SingleInstanceDelivery>();
    final service = ForwardedIncomingFileService(deliveries.stream);
    addTearDown(service.close);
    final first = p.join(tmp.path, 'cpu', 'simcrux.yaml');
    final second = p.join(tmp.path, 'mem', 'regress.yml');
    final session = p.join(tmp.path, 'debug.simcrux-session');
    final launched = p.join(tmp.path, 'own', 'simcrux.yaml');
    // Handed over during startup, before the bootstrapper listens.
    deliveries
      ..add(SingleInstanceFiles(<String>[first, second]))
      ..add(SingleInstanceFiles(<String>[session]));

    final container = await pump(
      tester,
      service,
      args: CliArgs(projectPaths: <String>[launched]),
    );
    await tester.pumpAndSettle();

    expect(openTabs(container), <String>[launched, first, second, session]);
    await flush(container);
  });

  testWidgets('a handed-over manifest opens the config it names', (
    tester,
  ) async {
    final design = Directory(p.join(tmp.path, 'uart'))..createSync();
    File(p.join(design.path, 'sim', 'simcrux.yaml'))
      ..parent.createSync()
      ..writeAsStringSync('');
    final manifest = p.join(design.path, 'uart.crux-project');
    File(manifest).writeAsStringSync(
      'version: 1\nname: uart\nartifacts:\n  simulation: sim/simcrux.yaml\n',
    );
    final deliveries = StreamController<SingleInstanceDelivery>();
    final service = ForwardedIncomingFileService(deliveries.stream);
    addTearDown(service.close);
    final container = await pump(tester, service);

    deliveries.add(SingleInstanceFiles(<String>[manifest]));
    await tester.pumpAndSettle();

    expect(openTabs(container).single, endsWith(p.join('sim', 'simcrux.yaml')));
    await flush(container);
  });

  testWidgets('a malformed manifest is refused with the existing message and '
      'opens nothing', (tester) async {
    final design = Directory(p.join(tmp.path, 'uart'))..createSync();
    final manifest = p.join(design.path, 'uart.crux-project');
    File(manifest).writeAsStringSync('version: [this is not a manifest\n');
    final deliveries = StreamController<SingleInstanceDelivery>();
    final service = ForwardedIncomingFileService(deliveries.stream);
    addTearDown(service.close);
    final container = await pump(tester, service);

    deliveries.add(SingleInstanceFiles(<String>[manifest]));
    await tester.pumpAndSettle();

    expect(openTabs(container), isEmpty);
    expect(find.byType(SnackBar), findsOneWidget);
    // Let the snack bar's timer run out so no timer outlives the test.
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpAndSettle();
    await flush(container);
  });

  testWidgets('a link or an activation request opens nothing', (tester) async {
    final deliveries = StreamController<SingleInstanceDelivery>();
    var forward = 0;
    final service = ForwardedIncomingFileService(
      deliveries.stream,
      onFiles: () => forward++,
    );
    addTearDown(service.close);
    final container = await pump(tester, service);

    deliveries
      ..add(
        SingleInstanceLink(
          'simcrux://open?file=${p.join(tmp.path, 'simcrux.yaml')}',
        ),
      )
      ..add(const SingleInstanceActivate());
    await tester.pumpAndSettle();

    expect(openTabs(container), isEmpty);
    expect(forward, 0);
    await flush(container);
  });
}
