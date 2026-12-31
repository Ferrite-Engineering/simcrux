// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// The trend-database recovery card's Dismiss action under high contrast. The
// card is the opaque error container under its matched text colour; its
// Dismiss is a tertiary button, whose label is the primary colour. The
// high-contrast theme's scheme makes the primary colour and the container
// both light (dark theme) or both dark (light theme), so there the label
// takes the card's own text colour.
//
// LOCALE_SWEEP_EXEMPT: colours only; trend_store_recovery_card_test.dart
// renders the card across the sweep locales.

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/theme/simcrux_theme.dart';
import 'package:simcrux/domain/models/trend_store_corruption_notice.dart';
import 'package:simcrux/features/diagnostics/widgets/trend_store_recovery_card.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/trend_store/trend_store_corruption_provider.dart';

import '../../../support/wcag_contrast.dart';

TrendStoreCorruptionNotice _notice() => TrendStoreCorruptionNotice(
  path: '/db/trends.db',
  quarantinedPath: '/db/trends.db.corrupt-20260820T101500Z',
  backupPath: null,
  occurredAt: DateTime.utc(2026, 8, 20, 10, 15),
  causeDescription: 'DatabaseException(file is not a database)',
);

/// The Dismiss label's contrast on the card, as the card draws it under
/// [theme] with the operating system's high contrast [on] or off.
Future<double> _dismissRatio(
  WidgetTester tester,
  ThemeData theme, {
  required bool on,
}) async {
  if (on) {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(highContrast: true);
  } else {
    tester.platformDispatcher.clearAccessibilityFeaturesTestValue();
  }
  final container = ProviderContainer();
  addTearDown(container.dispose);
  container.read(trendStoreCorruptionProvider.notifier).report(_notice());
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
        home: const Scaffold(
          body: SingleChildScrollView(child: TrendStoreRecoveryCard()),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  final l10n = L10N.of(tester.element(find.byType(TrendStoreRecoveryCard)));
  final label = tester.widget<Text>(
    find.text(l10n.diagnosticsTrendRecoveryDismiss),
  );
  return wcagContrast(label.style!.color!, theme.colorScheme.errorContainer);
}

void main() {
  for (final brightness in Brightness.values) {
    testWidgets('Dismiss reads at least 7:1 on the card under high contrast '
        'and at least the standard theme, ${brightness.name}', (tester) async {
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      final dark = brightness == Brightness.dark;
      final standard = await _dismissRatio(
        tester,
        dark ? SimcruxTheme.dark() : SimcruxTheme.light(),
        on: false,
      );
      final high = await _dismissRatio(
        tester,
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
