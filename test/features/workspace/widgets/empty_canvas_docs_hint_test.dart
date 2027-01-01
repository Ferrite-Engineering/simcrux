// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:crux_material/crux_material.dart';
import 'package:flutter/services.dart';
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
      // Keyed by locale so each locale gets a fresh widget bound to its own
      // onTap.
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

  // Accessibility verification 7.1 item 10: everything the pointer does has
  // a key. A recognizer on a TextSpan takes no focus, so the line must be
  // one focusable node that Tab reaches and Enter or Space activates.
  for (final (name, key) in <(String, LogicalKeyboardKey)>[
    ('Enter', LogicalKeyboardKey.enter),
    ('Space', LogicalKeyboardKey.space),
  ]) {
    testWidgets('Tab reaches the link and $name follows it', (
      tester,
    ) async {
      var taps = 0;
      await tester.pumpWidget(
        harness(const Locale('en'), onTap: () => taps++),
      );
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focused = FocusManager.instance.primaryFocus?.context;
      expect(focused, isNotNull, reason: 'Tab focused nothing');
      expect(
        find.descendant(
          of: find.byKey(EmptyCanvasDocsHint.rowKey),
          matching: find.byWidget(focused!.widget),
        ),
        findsOneWidget,
        reason: 'Tab did not land on the docs link',
      );
      await tester.sendKeyEvent(key);
      await tester.pump();
      expect(taps, 1);
    });
  }

  testWidgets('the line is one semantics node announced as a link', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(harness(const Locale('en'), onTap: () {}));
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.byKey(EmptyCanvasDocsHint.rowKey)),
      isSemantics(
        isLink: true,
        isFocusable: true,
        hasTapAction: true,
        label: 'Need help getting started? Visit docs.simcrux.app',
      ),
    );
    handle.dispose();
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
