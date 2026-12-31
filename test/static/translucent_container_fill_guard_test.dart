// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

@TestOn('vm')
library;

import 'package:crux_guards/crux_guards.dart';
import 'package:flutter_test/flutter_test.dart';

import 'crux_guard_sources.dart';

// No accent container is laid over the surface at part alpha outside a
// high-contrast branch. The high-contrast theme's maximum-contrast scheme
// turns `primaryContainer`, `secondaryContainer`, `tertiaryContainer` and
// `errorContainer` the other way (light on dark, dark on light), so a
// translucent fill of one lands mid-tone and no text colour reads on it.
// The scanner is crux_guards' `cruxAuditTranslucentContainerFills`; a site
// whose `MediaQuery.highContrastOf` branch draws the cue another way carries
// `// crux-hc: guarded, <where>` above its argument.

void main() {
  test('no translucent accent-container fill outside a high-contrast '
      'branch', () {
    final result = cruxAuditTranslucentContainerFills(
      sources: cruxGuardSourcesUnder('lib'),
    );

    expect(result.filesScanned, greaterThan(100));
    expect(result.isClean, isTrue, reason: result.describe());
    // Four sites, each marked: the log viewer's current match
    // (`logLineRowPaint`), the results table's open and checked rows
    // (`dashboardRowPaint`, two tints) and the Flow tables' current row
    // (`flowTableRowPaint`); each high-contrast branch rings the row
    // instead. Exact, so the scan is never vacuous and a new marked site is
    // a reviewed change here.
    expect(result.matchesSeen, 4);
  });
}
