// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_table/crux_table.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:meta/meta.dart';
import 'package:simcrux/web/web_results_document.dart';

/// The web results table's columns, in display order.
enum WebResultColumn {
  /// The test's status.
  status,

  /// The test id.
  test,

  /// The owning suite.
  suite,

  /// The simulator.
  simulator,

  /// The wall-clock runtime.
  duration,
}

/// The web results table's column widths: `crux_table`'s providers over
/// [WebResultColumn], kept in the browser's preferences. `main_web.dart`
/// loads them before the first frame.
final CruxColumnLayoutProviders<WebResultColumn> webResultColumnLayout =
    CruxColumnLayoutProviders<WebResultColumn>(
      columns: const CruxTableColumns<WebResultColumn>(
        columns: WebResultColumn.values,
        defaultWeights: <WebResultColumn, double>{
          WebResultColumn.status: 1.2,
          WebResultColumn.test: 3,
          WebResultColumn.suite: 2,
          WebResultColumn.simulator: 1.6,
          WebResultColumn.duration: 1.2,
        },
      ),
      prefsKey: 'simcrux.webResultColumnWeights',
      name: 'webResultColumnLayout',
    );

/// The column the web results table is sorted by, and the direction.
@immutable
class WebSort {
  /// Creates a [WebSort].
  const WebSort(this.column, {this.ascending = true});

  /// The sort column.
  final WebResultColumn column;

  /// Smallest first when true.
  final bool ascending;

  /// [rows] in this order. Rows that compare equal keep their order in the
  /// results document.
  List<WebResultRow> apply(List<WebResultRow> rows) {
    final indexed = rows.indexed.toList()
      ..sort((a, b) {
        final order = _compare(a.$2, b.$2);
        if (order == 0) return a.$1.compareTo(b.$1);
        return ascending ? order : -order;
      });
    return <WebResultRow>[for (final entry in indexed) entry.$2];
  }

  int _compare(WebResultRow a, WebResultRow b) => switch (column) {
    WebResultColumn.status => a.status.index.compareTo(b.status.index),
    WebResultColumn.test => a.testId.compareTo(b.testId),
    WebResultColumn.suite => a.suiteName.compareTo(b.suiteName),
    WebResultColumn.simulator => a.simulatorId.compareTo(b.simulatorId),
    WebResultColumn.duration => a.runtime.compareTo(b.runtime),
  };

  @override
  bool operator ==(Object other) =>
      other is WebSort &&
      other.column == column &&
      other.ascending == ascending;

  @override
  int get hashCode => Object.hash(column, ascending);
}

/// The web results table's sort. Null until a header is clicked: the rows are
/// then in the results document's order.
final NotifierProvider<WebSortNotifier, WebSort?> webSortProvider =
    NotifierProvider<WebSortNotifier, WebSort?>(WebSortNotifier.new);

/// Notifier backing [webSortProvider].
class WebSortNotifier extends Notifier<WebSort?> {
  @override
  WebSort? build() => null;

  /// Sorts by [column], or reverses the order when it is already the sort
  /// column.
  void toggle(WebResultColumn column) {
    final sort = state;
    state = sort?.column == column
        ? WebSort(column, ascending: !sort!.ascending)
        : WebSort(column);
  }
}
