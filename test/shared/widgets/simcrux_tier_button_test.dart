// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_license/crux_license.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/shared/widgets/simcrux_feature_tier_badge.dart';
import 'package:simcrux/shared/widgets/simcrux_tier_button.dart';

import '../../support/crux_control_finders.dart';

Widget _wrap(Widget child) => MaterialApp(
  localizationsDelegates: const [
    L10N.delegate,
    cruxMaterialLocalizationsDelegate,
    GlobalWidgetsLocalizations.delegate,
    cruxCupertinoLocalizationsDelegate,
  ],
  supportedLocales: L10N.supportedLocales,
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets('a tier button is one CruxButton with the badge beside it', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      _wrap(
        SimCruxTierButton(
          buttonKey: const ValueKey('tier'),
          label: 'Delays',
          icon: Icons.replay,
          requiredTier: LicenseTier.pro,
          onPressed: () => taps++,
        ),
      ),
    );
    final button = find.byKey(const ValueKey('tier'));
    expect(button, findsOneWidget);
    expect(tester.widget<CruxButton>(button).label, 'Delays');
    expect(findCruxButton('Delays'), findsOneWidget);
    expect(find.byType(SimCruxFeatureTierBadge), findsOneWidget);
    // The badge is no part of the button: not under it, not in its label.
    expect(
      find.descendant(
        of: button,
        matching: find.byType(SimCruxFeatureTierBadge),
      ),
      findsNothing,
    );

    await tester.tap(button);
    expect(taps, 1);
  });

  testWidgets('without a callback the button is disabled and keeps its '
      'badge', (tester) async {
    await tester.pumpWidget(
      _wrap(
        const SimCruxTierButton(
          buttonKey: ValueKey('tier'),
          label: 'Delays',
          requiredTier: LicenseTier.enterprise,
          onPressed: null,
        ),
      ),
    );
    expect(
      tester.widget<CruxButton>(find.byKey(const ValueKey('tier'))).onPressed,
      isNull,
    );
    expect(find.byType(SimCruxFeatureTierBadge), findsOneWidget);
  });
}
