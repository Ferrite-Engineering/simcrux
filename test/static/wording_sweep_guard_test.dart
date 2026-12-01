// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Wording canon for the labels the 2026-11 suite audit found worded
// differently across the four products (D51, D52). "Cross-Probe Selection…" is
// hyphenated and capitalised like the other Title Case cross-probe labels, and
// "license" is the spelling in every English string.

import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

const _locales = ['en', 'zh_CN', 'zh', 'ja', 'ko'];

Map<String, dynamic> _load(String locale) {
  final file = File('lib/l10n/app_$locale.arb');
  if (!file.existsSync()) {
    throw StateError('missing ${file.path}');
  }
  return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
}

void main() {
  final arbs = {for (final l in _locales) l: _load(l)};
  final en = arbs['en']!;

  for (final locale in _locales) {
    test('$locale: Cross-Probe Selection ends in an ellipsis', () {
      expect(
        (arbs[locale]!['actionCrossProbeSelection'] as String).endsWith('…'),
        isTrue,
      );
    });
  }

  test('en: Cross-Probe Selection… is hyphenated and capitalised', () {
    expect(en['actionCrossProbeSelection'], 'Cross-Probe Selection…');
  });

  test('en: the not-available notice names the build', () {
    expect(
      en['snackActionUnavailableInThisBuild'],
      '{action} is not available in this build.',
    );
  });

  test('en: no user-visible string spells "licence"', () {
    final offenders = <String>[
      for (final e in en.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            (e.value as String).toLowerCase().contains('licence'))
          e.key,
    ];
    expect(offenders, isEmpty);
  });

  test('en: every user-visible string is in American English', () {
    final offenders = <String>[
      for (final e in en.entries)
        if (!e.key.startsWith('@') && e.value is String)
          for (final m in kBritishSpelling.allMatches(e.value as String))
            '${e.key}: ${m.group(0)}',
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('en: no user-visible string holds an em dash', () {
    // The suite's copy rule: ": " where the second half explains the first,
    // ", " for an aside, ". " between sentences, brackets for a qualifier.
    // A value that is only the dash is a glyph (an unbound shortcut's empty
    // cell), not prose, and stays.
    final offenders = <String>[
      for (final e in en.entries)
        if (!e.key.startsWith('@') &&
            e.value is String &&
            e.value != '—' &&
            (e.value as String).contains('—'))
          e.key,
    ];
    expect(offenders, isEmpty, reason: offenders.join('\n'));
  });

  test('the American-English check finds each British form', () {
    for (final word in <String>[
      'Licence',
      'Organisation',
      'Not analysed',
      'analyse',
      'behaviour',
      'Colour scheme',
      'cancelled',
      'cancelling',
      'catalogue',
      'Unrecognised',
      'judgement',
      'honoured',
    ]) {
      expect(kBritishSpelling.hasMatch(word), isTrue, reason: word);
    }
    for (final word in <String>[
      'License',
      'Organization',
      'analyses',
      'behavior',
      'canceled',
      'catalog',
      'Unrecognized',
      'cancel',
    ]) {
      expect(kBritishSpelling.hasMatch(word), isFalse, reason: word);
    }
  });
}

/// British spellings of the words the suite's English strings use, which
/// read in American English (License, Organization, analyzed, behavior,
/// color, canceled, catalog). "analyses", a plural noun, is American too.
final RegExp kBritishSpelling = RegExp(
  r'\b(licences?|organis(e|ed|es|ing|ation|ations)|analys(e|ed|ing)|'
  'behaviours?|colours?|coloured|cancell(ed|ing)|catalogues?|'
  r'\w*recognis\w*|judgements?|honour(s|ed|ing)?|favour\w*)\b',
  caseSensitive: false,
);
