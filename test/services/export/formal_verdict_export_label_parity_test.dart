// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/models/formal_diagnostic.dart';
import 'package:simcrux/domain/models/formal_result_summary.dart';
import 'package:simcrux/features/dashboard/widgets/formal_verdict_label.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/services/export/formal_verdict_export_label.dart';

/// The CSV and HTML exports cannot read the app's localizations (they are
/// written by the headless CLI too), so their verdict words are spelled in
/// `formal_verdict_export_label.dart`. This test holds those words to
/// `lib/l10n/app_en.arb`: directly for the fixed strings, and for every
/// branch of the wording (plural forms included) through the app's own
/// `formalVerdictLabel` on the English localizations generated from that
/// ARB. A bounded pass worded as "Proved" in an export, while the app says
/// "Proved over 20 steps", is the defect this prevents.
void main() {
  final arb =
      jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
          as Map<String, Object?>;
  final en = lookupL10N(const Locale('en'));

  FormalResultSummary s(
    String token, {
    String tool = FormalResultSummary.kToolSby,
    String? mode,
    int? depth,
    int? properties,
    int? failed,
    int? undecided,
    FormalNotRunReason? notRun,
  }) => FormalResultSummary(
    tool: tool,
    verdictToken: token,
    mode: mode,
    depthConfigured: depth,
    properties: properties,
    propertiesFailed: failed,
    propertiesUndecided: undecided,
    notRunReason: notRun,
  );

  const eqy = FormalResultSummary.kToolEqy;
  const riscv = FormalResultSummary.kToolRiscvFormal;

  // Every branch of the wording, both plural forms where there are two.
  final cases = <String, FormalResultSummary>{
    'prove pass': s('PASS', mode: 'prove', properties: 3),
    'live pass': s('PASS', mode: 'live', properties: 1),
    'riscv prove pass': s('PASS', tool: riscv, mode: 'prove'),
    'bmc pass, 1 step': s('PASS', mode: 'bmc', depth: 1, properties: 2),
    'bmc pass, 20 steps': s('PASS', mode: 'bmc', depth: 20, properties: 2),
    'bmc pass, no depth': s('PASS', mode: 'bmc', properties: 2),
    'bmc pass, depth 0': s('PASS', mode: 'bmc', depth: 0, properties: 2),
    'pass, no mode': s('PASS', properties: 2),
    'riscv bmc pass': s('PASS', tool: riscv, mode: 'bmc', depth: 12),
    'cover reached': s('PASS', mode: 'cover', properties: 2),
    'vacuous pass': s('PASS', mode: 'prove', properties: 0),
    'eqy vacuous pass': s('PASS', tool: eqy, properties: 0),
    'eqy pass, 1 partition': s('PASS', tool: eqy, properties: 1),
    'eqy pass, 4 partitions': s('PASS', tool: eqy, properties: 4),
    'counterexample': s('FAIL', mode: 'bmc', depth: 20, failed: 1),
    'cover not reached': s('FAIL', mode: 'cover', failed: 1),
    'eqy fail, 1 partition': s('FAIL', tool: eqy, properties: 1, failed: 1),
    'eqy fail, 5 partitions': s(
      'FAIL',
      tool: eqy,
      properties: 5,
      failed: 1,
      undecided: 2,
    ),
    'eqy fail, count unknown': s('FAIL', tool: eqy),
    'unknown': s('UNKNOWN', mode: 'prove'),
    'engine timeout': s('TIMEOUT', mode: 'prove'),
    'error': s('ERROR', mode: 'prove'),
    'no outcome': s('NO_OUTCOME', mode: 'bmc'),
    'unsupported SVA': s(
      'ERROR',
      mode: 'prove',
      notRun: FormalNotRunReason.svaUnsupported,
    ),
    'property dropped': s(
      'PASS',
      mode: 'prove',
      notRun: FormalNotRunReason.dropped,
    ),
    'unrecognised token': s('MAYBE', mode: 'prove'),
  };

  group('every branch matches the app on the English ARB', () {
    for (final entry in cases.entries) {
      test(entry.key, () {
        expect(
          formalVerdictExportLabel(entry.value),
          formalVerdictLabel(en, entry.value),
        );
      });
    }
  });

  test('the cases reach every wording and every not-run reason', () {
    expect(
      cases.values.map((c) => c.wording).toSet(),
      FormalVerdictWording.values.toSet(),
    );
    expect(
      cases.values.map((c) => c.notRunReason).whereType<Object>().toSet(),
      FormalNotRunReason.values.toSet(),
    );
  });

  group('the fixed strings are the ARB values', () {
    final fixed = <String, String>{
      'prove pass': 'formalVerdictProved',
      'bmc pass, no depth': 'formalVerdictProvedBounded',
      'cover reached': 'formalVerdictReached',
      'vacuous pass': 'formalVerdictNoPropertiesChecked',
      'eqy vacuous pass': 'formalVerdictNoPartitionsChecked',
      'counterexample': 'formalVerdictCounterexample',
      'cover not reached': 'formalVerdictNotReached',
      'engine timeout': 'formalVerdictInconclusive',
      'error': 'formalVerdictDidNotRun',
      'unsupported SVA': 'formalVerdictDidNotRunSva',
      'property dropped': 'formalVerdictDidNotRunDropped',
      'unrecognised token': 'formalVerdictUnrecognized',
    };
    for (final entry in fixed.entries) {
      test('${entry.key} is ${entry.value}', () {
        expect(arb[entry.value], isA<String>());
        expect(formalVerdictExportLabel(cases[entry.key]!), arb[entry.value]);
      });
    }
  });

  test('a bounded pass is never worded as the proof label', () {
    final proved = arb['formalVerdictProved'];
    for (final key in [
      'bmc pass, 1 step',
      'bmc pass, 20 steps',
      'bmc pass, no depth',
      'bmc pass, depth 0',
      'pass, no mode',
      'riscv bmc pass',
    ]) {
      expect(formalVerdictExportLabel(cases[key]!), isNot(proved), reason: key);
    }
    expect(
      formalVerdictExportLabel(cases['bmc pass, 20 steps']!),
      'Proved over 20 steps',
    );
  });
}
