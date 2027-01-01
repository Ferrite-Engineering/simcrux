// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The load-advisories banner's Dismiss action under high contrast. The banner
// is the opaque secondary container under its matched text colour; its
// Dismiss is a tertiary button, whose label is the primary colour. The
// high-contrast theme's scheme makes the primary colour and the container
// both light (dark theme) or both dark (light theme), so there the label
// takes the banner's own text colour.
//
// LOCALE_SWEEP_EXEMPT: colours only; config_load_warnings_banner_test.dart
// renders the banner across the sweep locales.

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/theme/simcrux_theme.dart';
import 'package:simcrux/domain/models/regression_config.dart';
import 'package:simcrux/features/dashboard/providers/config_load_warnings_provider.dart';
import 'package:simcrux/features/dashboard/providers/dashboard_providers.dart';
import 'package:simcrux/features/dashboard/widgets/config_load_warnings_banner.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/config/config_loader.dart';

import '../../../support/wcag_contrast.dart';

/// A config the real loader produced with the post-beta Open Core gate
/// closed: one `seeds:` sweep that ran once, so one advisory.
Future<RegressionConfig> _gatedConfig() => ConfigLoader(
  // Pinned, not defaulted: the advisory needs the post-beta gate.
  // ignore: avoid_redundant_argument_values
  betaPeriod: false,
  readFile: (_) async => '''
version: "1"
suites:
  unit:
    simulator: icarus
    tests:
      - name: sweep
        top: tb
        seeds: [1, 2, 3]
''',
).load('/p/simcrux.yaml');

/// The Dismiss label's contrast on the banner, as the banner draws it under
/// [theme] with the operating system's high contrast [on] or off.
Future<double> _dismissRatio(
  WidgetTester tester,
  RegressionConfig config,
  ThemeData theme, {
  required bool on,
}) async {
  if (on) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
  } else {
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  }
  final container = ProviderContainer(
    overrides: [showConfigLoadWarningsProvider.overrideWithValue(true)],
  );
  addTearDown(container.dispose);
  container.read(activeConfigProvider.notifier).replace(config);
  // A fresh tree for each container.
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(
        theme: theme,
        darkTheme: theme,
        highContrastTheme: theme,
        highContrastDarkTheme: theme,
        localizationsDelegates: const [
          L10N.delegate,
          cruxMaterialLocalizationsDelegate,
          GlobalWidgetsLocalizations.delegate,
          cruxCupertinoLocalizationsDelegate,
        ],
        supportedLocales: L10N.supportedLocales,
        home: const Scaffold(body: ConfigLoadWarningsBanner()),
      ),
    ),
  );
  await tester.pump();
  final l10n = L10N.of(tester.element(find.byType(ConfigLoadWarningsBanner)));
  final label = tester.widget<Text>(find.text(l10n.configLoadWarningsDismiss));
  return wcagContrast(
    label.style!.color!,
    theme.colorScheme.secondaryContainer,
  );
}

void main() {
  late RegressionConfig gated;

  setUpAll(() async {
    gated = await _gatedConfig();
  });

  for (final brightness in Brightness.values) {
    testWidgets('Dismiss reads at least 7:1 on the banner under high contrast '
        'and at least the standard theme, ${brightness.name}', (tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final dark = brightness == Brightness.dark;
      final standard = await _dismissRatio(
        tester,
        gated,
        dark ? SimcruxTheme.dark() : SimcruxTheme.light(),
        on: false,
      );
      final high = await _dismissRatio(
        tester,
        gated,
        dark
            ? SimcruxTheme.highContrastDark()
            : SimcruxTheme.highContrastLight(),
        on: true,
      );
      expect(high, greaterThanOrEqualTo(7));
      expect(high, greaterThanOrEqualTo(standard));
    });
  }
}
