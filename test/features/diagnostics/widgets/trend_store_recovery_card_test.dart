// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_ide_layout/crux_ide_layout_testing.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_material/crux_material_localizations.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart' show Override;
import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:simcrux/domain/interfaces/trend_store.dart';
import 'package:simcrux/domain/models/trend_store_corruption_notice.dart';
import 'package:simcrux/features/diagnostics/widgets/trend_store_recovery_card.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/trend_store/trend_store_corruption_provider.dart';
import 'package:simcrux/services/trend_store/trend_store_provider.dart';

/// The card is the ONLY place a quarantine becomes visible. `renameAside`
/// opens a fresh, empty database over the damaged one, so without this surface
/// a user whose year of history was moved aside sees a working product with an
/// empty chart — indistinguishable from a project that has never been run.
///
/// These tests hold the two things that must be true of it: it says where the
/// bytes went (both when the rename worked and when it did not), and it never
/// claims more than it can deliver.
void main() {
  TrendStoreCorruptionNotice notice({
    String? quarantinedPath = '/db/trends.db.corrupt-20260820T101500Z',
    String? backupPath,
  }) => TrendStoreCorruptionNotice(
    path: '/db/trends.db',
    quarantinedPath: quarantinedPath,
    backupPath: backupPath,
    occurredAt: DateTime.utc(2026, 8, 20, 10, 15),
    causeDescription: 'DatabaseException(file is not a database)',
  );

  Future<ProviderContainer> pump(
    WidgetTester tester, {
    TrendStoreCorruptionNotice? pending,
    Locale locale = const Locale('en'),
    List<Override> overrides = const [],
  }) async {
    final container = ProviderContainer(overrides: overrides);
    addTearDown(container.dispose);
    if (pending != null) {
      container.read(trendStoreCorruptionProvider.notifier).report(pending);
    }
    await tester.pumpWidget(
      UncontrolledProviderScope(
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
          home: const Scaffold(
            body: SingleChildScrollView(child: TrendStoreRecoveryCard()),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return container;
  }

  testWidgets('renders nothing when the store opened cleanly', (tester) async {
    await pump(tester);
    expect(find.byType(SelectableText), findsNothing);
    expect(find.byType(FilledButton), findsNothing);
  });

  testWidgets('names the quarantined file and offers the rebuild', (
    tester,
  ) async {
    await pump(tester, pending: notice());
    final l10n = L10N.of(tester.element(find.byType(TrendStoreRecoveryCard)));

    expect(find.text(l10n.diagnosticsTrendRecoveryTitle), findsOneWidget);
    expect(
      find.text(
        l10n.diagnosticsTrendRecoveryQuarantined(
          '/db/trends.db',
          '/db/trends.db.corrupt-20260820T101500Z',
        ),
      ),
      findsOneWidget,
      reason: 'the user must be told where their bytes went',
    );
    // The honesty clause: what a rebuild will and will not bring back.
    expect(
      find.text(l10n.diagnosticsTrendRecoveryRebuildExplainer),
      findsOneWidget,
    );
    expect(
      findCruxButton(l10n.diagnosticsTrendRecoveryRebuildAction),
      findsOneWidget,
    );
  });

  testWidgets('says so when the rename itself failed', (tester) async {
    await pump(tester, pending: notice(quarantinedPath: null));
    final l10n = L10N.of(tester.element(find.byType(TrendStoreRecoveryCard)));

    expect(
      find.text(l10n.diagnosticsTrendRecoveryUnmoved('/db/trends.db')),
      findsOneWidget,
    );
    expect(
      find.text(
        l10n.diagnosticsTrendRecoveryQuarantined('/db/trends.db', ''),
      ),
      findsNothing,
    );
  });

  testWidgets('names the pre-upgrade backup only when one exists', (
    tester,
  ) async {
    await pump(tester);
    await pump(
      tester,
      pending: notice(backupPath: '/db/trends.db.pre-v3-20260819T090000Z.bak'),
    );
    final l10n = L10N.of(tester.element(find.byType(TrendStoreRecoveryCard)));

    expect(
      find.text(
        l10n.diagnosticsTrendRecoveryBackup(
          '/db/trends.db.pre-v3-20260819T090000Z.bak',
        ),
      ),
      findsOneWidget,
      reason:
          'a complete database next to the damaged one is the better offer '
          'and must be named, not left for the user to find',
    );
  });

  testWidgets('no backup line when there is no backup', (tester) async {
    await pump(tester, pending: notice());
    expect(find.textContaining('.bak'), findsNothing);
  });

  testWidgets('dismissing clears the notice', (tester) async {
    final container = await pump(tester, pending: notice());
    final l10n = L10N.of(tester.element(find.byType(TrendStoreRecoveryCard)));

    await tester.tap(find.text(l10n.diagnosticsTrendRecoveryDismiss));
    await tester.pumpAndSettle();

    expect(container.read(trendStoreCorruptionProvider), isNull);
    expect(find.text(l10n.diagnosticsTrendRecoveryTitle), findsNothing);
  });

  testWidgets('shows the button busy while rebuilding', (
    tester,
  ) async {
    final previousPicker = FilePickerPlatform.instance;
    FilePickerPlatform.instance = _PickedArchive();
    addTearDown(() => FilePickerPlatform.instance = previousPicker);
    // The store never opens, so the rebuild stays in flight.
    final storeOpen = Completer<TrendStore>();
    await pump(
      tester,
      pending: notice(),
      overrides: [trendStoreProvider.overrideWith((ref) => storeOpen.future)],
    );
    final l10n = L10N.of(tester.element(find.byType(TrendStoreRecoveryCard)));
    expect(find.byType(CircularProgressIndicator), findsNothing);

    await tester.tap(
      findCruxButton(l10n.diagnosticsTrendRecoveryRebuildAction),
    );
    await tester.pump();
    await tester.pump();

    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    final button = tester.widget<CruxButton>(
      findCruxButton(l10n.diagnosticsTrendRecoveryRebuildAction),
    );
    expect(
      button.busy,
      isTrue,
      reason:
          "the spinner is the button's own busy state, which also "
          'ignores presses while the rebuild runs',
    );
    expect(button.busyLabel, l10n.diagnosticsTrendRecoveryRebuilding);
    expect(
      find.descendant(
        of: findCruxButton(l10n.diagnosticsTrendRecoveryRebuildAction),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
      reason: 'the spinner is inside the button, not beside it',
    );
  });

  // Locale sweep — the card is a text-heavy error surface, so an overflow or
  // a missing translation here lands in front of a user already having a bad
  // day.
  for (final locale in L10N.supportedLocales) {
    testWidgets('renders in $locale without overflow', (tester) async {
      await pump(
        tester,
        pending: notice(
          backupPath: '/db/trends.db.pre-v3-20260819T090000Z.bak',
        ),
        locale: locale,
      );
      expect(tester.takeException(), isNull);
      expect(find.byType(TrendStoreRecoveryCard), findsOneWidget);
    });
  }
}

/// The native open dialog, answered with one archive.
class _PickedArchive extends FilePickerPlatform
    with MockPlatformInterfaceMixin {
  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    void Function(FilePickerStatus)? onFileLoading,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
    bool cancelUploadOnWindowBlur = true,
    AndroidSAFOptions? androidSafOptions,
  }) async => FilePickerResult([
    PlatformFile(name: 'run.ndjson', size: 0, path: '/archives/run.ndjson'),
  ]);
}
