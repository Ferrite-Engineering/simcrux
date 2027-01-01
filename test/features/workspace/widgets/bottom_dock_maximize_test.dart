// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// LOCALE_SWEEP_EXEMPT: layout regression test (the bottom region's height
// with the dock maximized and restored); finds the button by key, asserts no
// localized copy.
import 'package:crux_material/crux_material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:simcrux/features/panel_layout/providers/bottom_dock_maximized_provider.dart';
import 'package:simcrux/features/panel_layout/providers/panel_layout_provider.dart';
import 'package:simcrux/features/panel_layout/widgets/simcrux_ide_layout.dart';
import 'package:simcrux/features/settings/providers/app_settings_provider.dart';
import 'package:simcrux/features/workspace/widgets/simcrux_docks.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

/// The bottom dock's maximize button, which only WaveCrux's bottom dock had:
/// it raises the dock to the window's height (less the center floor), and a
/// second press, a divider drag or a collapse restores the stored size.
void main() {
  testWidgets('maximize raises the bottom dock and restore brings it back', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1400, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    SharedPreferences.setMockInitialValues(<String, Object>{});
    late ProviderContainer container;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          localizationsDelegates: L10N.localizationsDelegates,
          supportedLocales: L10N.supportedLocales,
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) {
                container = ProviderScope.containerOf(context);
                return SimcruxIdeLayout(
                  testBrowserBuilder: (_) => const SizedBox(),
                  runResultsBuilder: (_) => const SizedBox.expand(key: _center),
                  runDetailsBuilder: (_) => const SizedBox(),
                  logPanelBuilder: (_) => const SimcruxBottomDock(),
                );
              },
            ),
          ),
        ),
      ),
    );
    await container.read(appSettingsProvider.future);
    await container
        .read(panelLayoutProvider.notifier)
        .setLogPanelVisible(visible: true);
    await tester.pumpAndSettle();

    double dockHeight() =>
        tester.getSize(find.byType(SimcruxBottomDock)).height;
    final normal = dockHeight();
    final button = find.byKey(const ValueKey('cruxDockMaximize'));
    expect(button, findsOneWidget);

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(container.read(bottomDockMaximizedProvider), isTrue);
    // The window less the center floor: far more than the stored share, and
    // the results table keeps its 200 px floor.
    expect(dockHeight(), greaterThan(normal * 2));
    expect(
      tester.getSize(find.byKey(_center)).height,
      greaterThanOrEqualTo(199),
    );

    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(container.read(bottomDockMaximizedProvider), isFalse);
    expect(dockHeight(), closeTo(normal, 1));
    expect(tester.takeException(), isNull);
  });
}

const Key _center = Key('center');
