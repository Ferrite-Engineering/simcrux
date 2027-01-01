// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:crux_settings_ui/crux_settings_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simcrux/domain/models/app_settings.dart';
import 'package:simcrux/features/settings/providers/app_settings_provider.dart';
import 'package:simcrux/features/settings/widgets/settings_simulators_section.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/job_scheduler/job_scheduler_provider.dart';
import 'package:simcrux/services/job_scheduler/simulator_budget_provider.dart';

Widget _wrap({
  required ProviderContainer container,
  required AppSettings settings,
  Locale? locale,
}) {
  return UncontrolledProviderScope(
    container: container,
    child: MaterialApp(
      locale: locale,
      localizationsDelegates: const [
        L10N.delegate,
        cruxMaterialLocalizationsDelegate,
        GlobalWidgetsLocalizations.delegate,
        cruxCupertinoLocalizationsDelegate,
      ],
      supportedLocales: L10N.supportedLocales,
      home: Scaffold(
        body: SingleChildScrollView(
          child: SettingsSimulatorsSection(settings: settings),
        ),
      ),
    ),
  );
}

/// The path-override [TextField] in the row labelled [simulatorId].
Finder _fieldFor(String simulatorId) => find.descendant(
  of: find
      .ancestor(of: find.text(simulatorId), matching: find.byType(Row))
      .first,
  matching: find.byType(TextField),
);

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  Future<ProviderContainer> makeContainer() async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await container.read(appSettingsProvider.future);
    return container;
  }

  testWidgets('renders one path field per registered simulator', (
    tester,
  ) async {
    final container = await makeContainer();
    await tester.pumpWidget(
      _wrap(container: container, settings: const AppSettings()),
    );
    await tester.pump();

    final registry = container.read(simulatorDriverRegistryProvider);
    expect(registry.simulatorIds, isNotEmpty);
    for (final id in registry.simulatorIds) {
      // Formal and flow engines have their own groups (Settings > Engines).
      if (kEngineIdsOutsideSimulators.contains(id)) {
        expect(find.text(id), findsNothing, reason: id);
        continue;
      }
      expect(find.text(id), findsOneWidget, reason: id);
      expect(_fieldFor(id), findsOneWidget, reason: id);
    }
    final l10n = L10N.of(tester.element(find.byType(Scaffold)));
    expect(find.text(l10n.settingsSimulatorBinaryLabel), findsOneWidget);
  });

  testWidgets('pre-fills fields from the settings override map', (
    tester,
  ) async {
    final container = await makeContainer();
    const settings = AppSettings(
      simulatorBinaryOverrides: {'icarus': '/opt/iverilog/bin/vvp'},
    );
    await tester.pumpWidget(_wrap(container: container, settings: settings));
    await tester.pump();

    expect(find.text('/opt/iverilog/bin/vvp'), findsOneWidget);
    expect(
      tester.widget<TextField>(_fieldFor('icarus')).controller?.text,
      '/opt/iverilog/bin/vvp',
    );
    // Other simulators stay blank.
    expect(
      tester.widget<TextField>(_fieldFor('verilator')).controller?.text,
      isEmpty,
    );
  });

  testWidgets('submitting a path persists the override for that simulator', (
    tester,
  ) async {
    final container = await makeContainer();
    await tester.pumpWidget(
      _wrap(container: container, settings: const AppSettings()),
    );
    await tester.pump();

    await tester.enterText(_fieldFor('verilator'), '/opt/verilator/bin');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await container.read(appSettingsProvider.future);

    expect(
      container.read(appSettingsProvider).value!.simulatorBinaryOverrides,
      {'verilator': '/opt/verilator/bin'},
    );
  });

  testWidgets('submitting an empty value removes the override', (
    tester,
  ) async {
    final container = await makeContainer();
    const settings = AppSettings(
      simulatorBinaryOverrides: {'icarus': '/opt/iverilog/bin/vvp'},
    );
    await tester.pumpWidget(_wrap(container: container, settings: settings));
    await tester.pump();

    await tester.enterText(_fieldFor('icarus'), '');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await container.read(appSettingsProvider.future);

    expect(
      container.read(appSettingsProvider).value!.simulatorBinaryOverrides,
      isNot(contains('icarus')),
    );
  });

  group('project-defined tooling switch', () {
    // The user-facing half of the `simcrux.yaml` code-execution gate:
    // `simulators.<id>.path` / `.env` and the `riscv.*.command` argv
    // lists are refused until this is on. See
    // `AppSettings.allowProjectDefinedTooling`.
    testWidgets('is OFF for default settings', (tester) async {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(container: container, settings: const AppSettings()),
      );
      await tester.pump();

      final tile = tester.widget<CruxFormRow>(
        find.byKey(const Key('settings.allowProjectDefinedTooling')),
      );
      expect(tile.value, isFalse);
    });

    testWidgets('reflects a settings value of true', (tester) async {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(
          container: container,
          settings: const AppSettings(allowProjectDefinedTooling: true),
        ),
      );
      await tester.pump();

      expect(
        tester
            .widget<CruxFormRow>(
              find.byKey(const Key('settings.allowProjectDefinedTooling')),
            )
            .value,
        isTrue,
      );
    });

    testWidgets('toggling it persists the decision', (tester) async {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(container: container, settings: const AppSettings()),
      );
      await tester.pump();

      // The path fields are the touch-sized control under a plain Material
      // theme, so the switch row sits below the 600 px test window.
      await tester.ensureVisible(
        find.byKey(const Key('settings.allowProjectDefinedTooling')),
      );
      await tester.tap(
        find.byKey(const Key('settings.allowProjectDefinedTooling')),
      );
      await tester.pump();
      await container.read(appSettingsProvider.future);

      expect(
        container.read(appSettingsProvider).value!.allowProjectDefinedTooling,
        isTrue,
      );
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getBool('simcrux.allowProjectDefinedTooling'), isTrue);
    });
  });

  group('simulator processes at once, across all tabs', () {
    final field = find.byKey(const Key('settings.maxTotalSimulators'));
    final textField = find.descendant(
      of: field,
      matching: find.byType(TextField),
    );

    testWidgets('shows the stored total', (tester) async {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(
          container: container,
          settings: const AppSettings(maxTotalSimulators: 6),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(textField).controller!.text, '6');
    });

    testWidgets('submitting a total persists it and resizes the live budget', (
      tester,
    ) async {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(container: container, settings: const AppSettings()),
      );
      await tester.pumpAndSettle();
      expect(container.read(simulatorBudgetProvider).limit, 4);

      await tester.enterText(field, '8');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(container.read(appSettingsProvider).value!.maxTotalSimulators, 8);
      expect(container.read(simulatorBudgetProvider).limit, 8);
    });

    testWidgets('a total outside 1..64 is clamped, never zero', (tester) async {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(container: container, settings: const AppSettings()),
      );
      await tester.pumpAndSettle();

      await tester.enterText(field, '0');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(container.read(appSettingsProvider).value!.maxTotalSimulators, 1);
      expect(container.read(simulatorBudgetProvider).limit, 1);

      await tester.enterText(field, '500');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(container.read(appSettingsProvider).value!.maxTotalSimulators, 64);
    });

    testWidgets('text that is not a number is put back', (tester) async {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(
          container: container,
          settings: const AppSettings(maxTotalSimulators: 5),
        ),
      );
      await tester.pumpAndSettle();
      await tester.enterText(field, 'many');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(textField).controller!.text, '5');
      expect(container.read(simulatorBudgetProvider).limit, 4);
    });
  });

  testWidgets('locale sweep renders without exceptions', (tester) async {
    for (final locale in const [
      Locale('en'),
      Locale('zh', 'CN'),
      Locale('zh'),
      Locale('ja'),
      Locale('ko'),
    ]) {
      final container = await makeContainer();
      await tester.pumpWidget(
        _wrap(
          container: container,
          settings: const AppSettings(),
          locale: locale,
        ),
      );
      await tester.pump();
      expect(tester.takeException(), isNull, reason: '$locale');
    }
  });
}
