// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_sqlite/crux_sqlite.dart' show CruxSqliteException;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:simcrux/domain/interfaces/trend_store.dart';
import 'package:simcrux/domain/models/trend_store_rebuild_report.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/trend_store/trend_store_corruption_provider.dart';
import 'package:simcrux/services/trend_store/trend_store_provider.dart';
import 'package:simcrux/services/trend_store/trend_store_rebuild.dart';
import 'package:sqflite_common/sqlite_api.dart' show DatabaseException;

/// The App Diagnostics dialog's trend-database recovery card.
///
/// Renders nothing in the healthy case, which is every case until a
/// `trends.db` fails to open. When one has, this is the only place in SimCrux
/// that says so — the quarantine is otherwise invisible, because
/// `CruxDbRecovery.renameAside` opens a fresh, empty database in the damaged
/// file's place and an empty trend chart looks exactly like a project that has
/// never been run.
///
/// It offers the user up to two ways back, and is careful about which it
/// recommends:
///
///  * **The pre-upgrade backup**, when one exists. A `VACUUM INTO` snapshot
///    taken before the last schema change is a complete database. It is the
///    better recovery whenever it is on disk, and it is named by absolute path
///    so the user can copy it into place themselves — SimCrux does not do that
///    for them, because moving a database over another database is not a thing
///    an app should do behind a dialog.
///  * **A rebuild from `results.ndjson`**, always. Explicit, never automatic,
///    and stated honestly: it recovers the runs whose streaming archives the
///    user still has, and nothing else. A rebuild that quietly produced a
///    partial history looking like a complete one would be a worse bug than
///    the corruption it recovered from.
class TrendStoreRecoveryCard extends ConsumerStatefulWidget {
  /// Creates a [TrendStoreRecoveryCard].
  const TrendStoreRecoveryCard({super.key});

  @override
  ConsumerState<TrendStoreRecoveryCard> createState() =>
      _TrendStoreRecoveryCardState();
}

class _TrendStoreRecoveryCardState
    extends ConsumerState<TrendStoreRecoveryCard> {
  bool _rebuilding = false;
  TrendStoreRebuildReport? _report;
  String? _failure;

  @override
  Widget build(BuildContext context) {
    final notice = ref.watch(trendStoreCorruptionProvider);
    if (notice == null) return const SizedBox.shrink();
    final l10n = L10N.of(context);
    final theme = Theme.of(context);
    final onError = theme.colorScheme.onErrorContainer;
    final quarantined = notice.quarantinedPath;
    final backup = notice.backupPath;

    return Material(
      color: theme.colorScheme.errorContainer,
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.warning_amber_outlined, color: onError),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    l10n.diagnosticsTrendRecoveryTitle,
                    style: theme.textTheme.titleSmall?.copyWith(color: onError),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            SelectableText(
              quarantined != null
                  ? l10n.diagnosticsTrendRecoveryQuarantined(
                      notice.path,
                      quarantined,
                    )
                  : l10n.diagnosticsTrendRecoveryUnmoved(notice.path),
              style: theme.textTheme.bodySmall?.copyWith(color: onError),
            ),
            if (backup != null) ...[
              const SizedBox(height: 8),
              SelectableText(
                l10n.diagnosticsTrendRecoveryBackup(backup),
                style: theme.textTheme.bodySmall?.copyWith(color: onError),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              l10n.diagnosticsTrendRecoveryRebuildExplainer,
              style: theme.textTheme.bodySmall?.copyWith(color: onError),
            ),
            if (_report case final report?) ...[
              const SizedBox(height: 8),
              Text(
                _summaryOf(report, l10n),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: onError,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
            if (_failure case final failure?) ...[
              const SizedBox(height: 8),
              Text(
                l10n.diagnosticsTrendRecoveryRebuildFailed(failure),
                style: theme.textTheme.bodySmall?.copyWith(color: onError),
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                CruxButton(
                  variant: CruxButtonVariant.primary,
                  onPressed: _rebuilding ? null : _pickAndRebuild,
                  icon: _rebuilding ? null : Icons.restore_page_outlined,
                  label: _rebuilding
                      ? l10n.diagnosticsTrendRecoveryRebuilding
                      : l10n.diagnosticsTrendRecoveryRebuildAction,
                ),
                if (_rebuilding) ...[
                  const SizedBox(width: 8),
                  // A CruxButton has no busy slot; the indicator sits beside
                  // it, as the old button showed it while rebuilding.
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: onError,
                    ),
                  ),
                ],
                const SizedBox(width: 8),
                CruxButton(
                  variant: CruxButtonVariant.tertiary,
                  // A tertiary label is the primary colour, which a
                  // high-contrast theme makes as light (or as dark) as this
                  // container: there it takes the card's own text colour.
                  foregroundColor: MediaQuery.highContrastOf(context)
                      ? onError
                      : null,
                  onPressed: _rebuilding
                      ? null
                      : () => ref
                            .read(trendStoreCorruptionProvider.notifier)
                            .dismiss(),
                  label: l10n.diagnosticsTrendRecoveryDismiss,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Localized arithmetic, not reassurance: how much came back, and how many
  /// of the chosen archives gave nothing.
  String _summaryOf(TrendStoreRebuildReport report, L10N l10n) {
    if (report.isEmpty) {
      return l10n.diagnosticsTrendRecoveryRebuildNothing(
        report.archives.length,
      );
    }
    final recovered = l10n.diagnosticsTrendRecoveryRebuildResult(
      report.pointsRecovered,
      report.runsRecovered,
    );
    if (report.archivesSkipped == 0) return recovered;
    return '$recovered '
        '${l10n.diagnosticsTrendRecoverySkipped(report.archivesSkipped)}';
  }

  Future<void> _pickAndRebuild() async {
    final l10n = L10N.of(context);
    final FilePickerResult? picked;
    try {
      // Multi-select is the default and the point: a rebuild is only as good
      // as the number of archives the user can hand it at once.
      picked = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ndjson'],
        dialogTitle: l10n.diagnosticsTrendRecoveryPickerTitle,
      );
    } on Object catch (error) {
      if (!mounted) return;
      setState(() => _failure = '$error');
      return;
    }
    if (picked == null) return;
    final paths = <String>[for (final file in picked.files) ?file.path];
    if (paths.isEmpty || !mounted) return;
    // The container, not `ref`, past the rebuild's awaits: a rebuild runs as
    // long as its archives take and can outlive this card, and the storage
    // figures it changes must be re-read even if the card is gone by then.
    final container = ProviderScope.containerOf(context, listen: false);

    setState(() {
      _rebuilding = true;
      _failure = null;
      _report = null;
    });
    // The open is caught by fault, as G5b asks: the store's own (a version
    // skew, a failed migration, a failed pre-upgrade backup) and SQLite's on
    // a file that is fine (busy, locked, read-only). Each has a message worth
    // showing under the card; anything else is a bug and propagates.
    final TrendStore store;
    try {
      store = await container.read(trendStoreProvider.future);
    } on CruxSqliteException catch (error) {
      _failRebuild(error);
      return;
    } on DatabaseException catch (error) {
      _failRebuild(error);
      return;
    }
    try {
      final report = await const TrendStoreRebuilder().rebuild(
        store: store,
        archivePaths: paths,
      );
      // The dialog's own storage line is computed from a provider that has
      // already resolved; without this the user reads "0 data points"
      // directly under a message saying how many just came back.
      container.invalidate(trendStorageStatsProvider);
      if (!mounted) return;
      setState(() {
        _rebuilding = false;
        _report = report;
      });
    } on Object catch (error) {
      // The archives: unreadable, not ndjson, a row the store refused.
      _failRebuild(error);
    }
  }

  void _failRebuild(Object error) {
    if (!mounted) return;
    setState(() {
      _rebuilding = false;
      _failure = '$error';
    });
  }
}
