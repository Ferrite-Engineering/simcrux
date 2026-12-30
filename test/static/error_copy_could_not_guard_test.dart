// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// House style for English error copy: an action that failed reads
// "Could not ...". No English ARB value opens "Failed to" or "Couldn't".
// There is no allow-list: reword the value instead.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('en: no message value opens "Failed to" or "Couldn\'t"', () {
    final arb =
        jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
            as Map<String, dynamic>;
    final opener = RegExp(r"^\s*(Failed to|Couldn['’]t)\b");
    final offenders = <String>[
      for (final e in arb.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            opener.hasMatch(e.value as String))
          e.key,
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });
}
