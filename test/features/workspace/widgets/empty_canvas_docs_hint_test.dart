// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/help_urls.dart';
import 'package:simcrux/features/workspace/widgets/empty_canvas_docs_hint.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

void main() {
  Widget harness(Locale locale, {VoidCallback? onTap}) => MaterialApp(
    locale: locale,
    localizationsDelegates: L10N.localizationsDelegates,
    supportedLocales: L10N.supportedLocales,
    home: Scaffold(
      // Keyed by locale so each locale gets a fresh recognizer bound to its
      // own onTap.
      body: Center(
        child: EmptyCanvasDocsHint(key: ValueKey(locale), onTap: onTap),
      ),
    ),
  );

  testWidgets('every locale renders the hint with the domain linked', (
    tester,
  ) async {
    for (final locale in L10N.supportedLocales) {
      var tapped = false;
      await tester.pumpWidget(harness(locale, onTap: () => tapped = true));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: 'locale $locale');
      await tester.tapOnText(
        find.textRange.ofSubstring(EmptyCanvasDocsHint.linkText),
      );
      expect(tapped, isTrue, reason: 'locale $locale');
    }
  });

  test('the link text is the docs site HelpUrls.docs opens', () {
    expect(HelpUrls.docs, 'https://${EmptyCanvasDocsHint.linkText}');
  });

  test('the welcome screen shows the hint', () {
    // The same place WaveCrux puts it: after the actions, above the suite
    // peers.
    final source = File(
      'lib/features/workspace/widgets/empty_canvas_content.dart',
    ).readAsStringSync();
    expect(source, contains('EmptyCanvasDocsHint(),'));
  });
}
