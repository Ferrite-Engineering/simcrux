// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/features/run/screens/run_screen.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

Widget _wrap(Widget child, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    localizationsDelegates: const [
      L10N.delegate,
      cruxMaterialLocalizationsDelegate,
      GlobalWidgetsLocalizations.delegate,
      cruxCupertinoLocalizationsDelegate,
    ],
    supportedLocales: L10N.supportedLocales,
    home: child,
  );
}

void main() {
  group('RunScreen', () {
    testWidgets('renders the localized title and placeholder body', (
      tester,
    ) async {
      await tester.pumpWidget(
        _wrap(const RunScreen(projectId: 'demo', runId: 'run-1')),
      );
      expect(find.text('Run'), findsOneWidget);
      expect(find.textContaining('run picker'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    for (final locale in const [
      Locale('zh', 'CN'),
      Locale('ja'),
      Locale('ko'),
    ]) {
      testWidgets('renders without exception for ${locale.toLanguageTag()}', (
        tester,
      ) async {
        await tester.pumpWidget(
          _wrap(
            const RunScreen(projectId: 'demo', runId: 'run-1'),
            locale: locale,
          ),
        );
        expect(tester.takeException(), isNull);
      });
    }
  });
}
