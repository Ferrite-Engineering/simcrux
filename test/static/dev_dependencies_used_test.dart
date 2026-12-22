// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Every dev_dependency in pubspec.yaml is imported by something.
//
// A declared package nothing imports still resolves, still sits in
// pubspec.lock and NOTICES, and still invites the next contributor to reach
// for it because the repo "uses" it. `mocktail` sat in this pubspec with no
// importer for months. The analyzer's `depend_on_referenced_packages` checks
// the other direction only (an import without a declaration), so this guard
// covers the gap: a dev dependency must be named by a `package:<name>/`
// import somewhere in the tree, or be one of the few that are used without
// an import.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Dev dependencies that do their job without a Dart import: the SDK test
/// harnesses are always present, and the lint package is named from
/// `analysis_options.yaml`, not from Dart.
const Set<String> _usedWithoutImport = <String>{
  'flutter_test',
  'integration_test',
  'very_good_analysis',
};

/// Trees that hold this repository's own Dart sources. Nested checkouts
/// (crux-shared, an open-core submodule) are not walked: their imports do not
/// justify this pubspec's declarations.
const List<String> _roots = <String>[
  'lib',
  'bin',
  'test',
  'integration_test',
  'test_driver',
  'tool',
];

void main() {
  test('every dev_dependency is imported somewhere in this repository', () {
    final devDeps = _devDependencies(
      File('pubspec.yaml').readAsLinesSync(),
    ).where((name) => !_usedWithoutImport.contains(name)).toSet();
    expect(devDeps, isNotEmpty, reason: 'the pubspec parse found nothing');

    final referenced = <String>{};
    final import = RegExp('package:([a-z0-9_]+)/');
    for (final root in _roots) {
      final dir = Directory(root);
      if (!dir.existsSync()) continue;
      for (final entity in dir.listSync(recursive: true)) {
        if (entity is! File || !entity.path.endsWith('.dart')) continue;
        for (final match in import.allMatches(entity.readAsStringSync())) {
          referenced.add(match.group(1)!);
        }
      }
    }

    final unused = devDeps.difference(referenced).toList()..sort();
    expect(
      unused,
      isEmpty,
      reason:
          'declared in pubspec.yaml dev_dependencies but never imported: '
          '$unused. Remove the declaration (and its NOTICES entry), or add '
          'it to _usedWithoutImport with the reason it needs no import.',
    );
  });
}

/// The package names under `dev_dependencies:`, read line by line: a
/// two-space-indented `name:` key until the next top-level key. Kept free of
/// `package:yaml` so the guard adds no dependency of its own.
Iterable<String> _devDependencies(List<String> lines) sync* {
  final key = RegExp('^  ([a-z0-9_]+):');
  var inside = false;
  for (final line in lines) {
    if (line.startsWith('dev_dependencies:')) {
      inside = true;
      continue;
    }
    if (!inside) continue;
    if (line.isNotEmpty && !line.startsWith(' ') && !line.startsWith('#')) {
      return;
    }
    final match = key.firstMatch(line);
    if (match != null) yield match.group(1)!;
  }
}
