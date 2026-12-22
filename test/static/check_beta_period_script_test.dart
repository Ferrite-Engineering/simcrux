// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

// Static guard: this repository's own release paths cannot ship with the beta
// flag in the wrong position for the version.
//
// `kBetaPeriod` opens every tier gate while the public beta runs. A 1.x build
// with it still on ships every paid feature free, and nothing else notices.
// `scripts/check_beta_period.sh` reads the version from pubspec.yaml and the
// default from the crux_license source this pubspec resolves, and refuses a
// disagreement; the web deploy script and its workflow run it before they build. Until this test
// nothing ran the script outside a release, so a change that broke it, or a
// caller that stopped running it, would surface on release day or not at all.
//
// Three things are pinned: the script's refuse and pass cases on synthetic
// checkouts; that it can read this checkout's real version and pinned
// source; and that each release path still runs it on a line that executes.

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

const _script = 'scripts/check_beta_period.sh';

/// The release paths that run the gate before they build.
const List<String> _callers = <String>[
  'scripts/deploy_web.sh',
  '.github/workflows/web-deploy.yml',
];

const _defaultOn = '''
const bool kBetaPeriod = bool.fromEnvironment(
  'BETA_PERIOD',
  defaultValue: true,
);
''';

const _defaultOff = '''
const bool kBetaPeriod = bool.fromEnvironment(
  'BETA_PERIOD',
  defaultValue: false,
);
''';

void main() {
  group('the release paths run it', () {
    for (final caller in _callers) {
      test(caller, () {
        final file = File(caller);
        expect(file.existsSync(), isTrue, reason: '$caller is missing.');
        final runs = file
            .readAsLinesSync()
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty && !line.startsWith('#'))
            .where((line) => line.contains(_script));
        expect(
          runs,
          isNotEmpty,
          reason:
              '$caller no longer runs $_script on a line that executes, so '
              'it can ship a build whose beta flag disagrees with its '
              'version.',
        );
        expect(
          runs.any((line) => line.contains('|| true')),
          isFalse,
          reason: '$caller ignores the gate.',
        );
      });
    }
  });

  group(
    _script,
    skip: Platform.isWindows
        ? 'the release paths run on macOS and Linux; bash is not assumed here'
        : false,
    () {
      late Directory tmp;

      setUp(() => tmp = Directory.systemTemp.createTempSync('beta_flag_'));
      tearDown(() => tmp.deleteSync(recursive: true));

      /// A minimal checkout: a pubspec at [version] resolving crux_license
      /// from a nested crux-shared whose flag is [declaration].
      String checkout(String version, String declaration) {
        final root = p.join(tmp.path, 'repo');
        final src = p.join(
          root,
          'crux-shared',
          'packages',
          'crux_license',
          'lib',
          'src',
        );
        Directory(src).createSync(recursive: true);
        Directory(p.join(root, 'scripts')).createSync();
        File(p.join(root, 'pubspec.yaml')).writeAsStringSync('''
name: fixture
version: $version

dependencies:
  crux_license:
    path: ./crux-shared/packages/crux_license
''');
        File(p.join(src, 'beta_period.dart')).writeAsStringSync(declaration);
        File(p.join(root, 'scripts', 'deploy_web.sh')).writeAsStringSync(
          'flutter build web --release '
          r'--dart-define=BETA_EXPIRY="$BETA_EXPIRY"'
          '\n',
        );
        return root;
      }

      Future<ProcessResult> check(
        String root, {
        bool advisory = false,
        bool printFlag = false,
      }) => Process.run('bash', [
        _script,
        if (advisory) '--advisory',
        if (printFlag) '--print-flag',
        '--root',
        root,
      ]);

      test('reads this checkout: version, pinned source, no define', () async {
        final result = await Process.run('bash', [_script, '--advisory']);
        expect(
          result.exitCode,
          0,
          reason:
              'The gate could not read this repository: a pinned crux-shared '
              'that reshaped the kBetaPeriod declaration, or a submodule that '
              'is not checked out:\n${result.stderr}',
        );
        expect('${result.stderr}', isNot(contains('BETA_PERIOD define')));
      });

      test('refuses 1.0.0 while the default is still true', () async {
        final result = await check(checkout('1.0.0+1', _defaultOn));
        expect(result.exitCode, 1, reason: '${result.stderr}');
        expect(
          '${result.stderr}',
          contains('every paid feature would ship free'),
        );
      });

      test('refuses a 1.0 release candidate too', () async {
        final result = await check(checkout('1.0.0-rc.1+1', _defaultOn));
        expect(result.exitCode, 1, reason: '${result.stderr}');
      });

      test('passes 0.9.0 while the default is true', () async {
        final result = await check(checkout('0.9.0+1', _defaultOn));
        expect(result.exitCode, 0, reason: '${result.stderr}');
      });

      test('passes 1.0.0 once the default is flipped', () async {
        final result = await check(checkout('1.0.0+1', _defaultOff));
        expect(result.exitCode, 0, reason: '${result.stderr}');
      });

      test('refuses a 0.x beta once the default is flipped', () async {
        final result = await check(checkout('0.9.0+1', _defaultOff));
        expect(result.exitCode, 1, reason: '${result.stderr}');
      });

      test('only warns on a dry run', () async {
        final result = await check(
          checkout('1.0.0+1', _defaultOn),
          advisory: true,
        );
        expect(result.exitCode, 0, reason: '${result.stderr}');
        expect('${result.stderr}', contains('warning:'));
      });

      test('refuses a BETA_PERIOD define in a release build script', () async {
        final root = checkout('1.0.0+1', _defaultOff);
        File(p.join(root, 'scripts', 'build_macos.sh')).writeAsStringSync(
          'flutter build macos --release --dart-define=BETA_PERIOD=true\n',
        );
        final result = await check(root);
        expect(result.exitCode, 1, reason: '${result.stderr}');
        expect('${result.stderr}', contains('build_macos.sh'));
      });

      test('fails closed on a declaration it cannot read', () async {
        final result = await check(
          checkout('1.0.0+1', 'final bool kBetaPeriod = _resolve();\n'),
          advisory: true,
        );
        expect(
          result.exitCode,
          2,
          reason:
              'An unreadable flag must stop even a dry run: a gate that '
              'cannot see the flag must not wave a release through.',
        );
      });

      test('fails closed on a pubspec with no version', () async {
        final root = checkout('1.0.0+1', _defaultOff);
        File(p.join(root, 'pubspec.yaml')).writeAsStringSync('name: fixture\n');
        final result = await check(root, advisory: true);
        expect(result.exitCode, 2, reason: '${result.stderr}');
      });

      test('--print-flag reports the compiled default', () async {
        expect(
          '${(await check(checkout('1.0.0+1', _defaultOn), printFlag: true)).stdout}'
              .trim(),
          'true',
        );
        tmp.deleteSync(recursive: true);
        tmp = Directory.systemTemp.createTempSync('beta_flag_');
        expect(
          '${(await check(checkout('1.0.0+1', _defaultOff), printFlag: true)).stdout}'
              .trim(),
          'false',
        );
      });

      test('--print-flag still fails closed on an unreadable flag', () async {
        final result = await check(
          checkout('1.0.0+1', 'final bool kBetaPeriod = _resolve();\n'),
          printFlag: true,
        );
        expect(
          result.exitCode,
          2,
          reason:
              'A caller deciding from the printed flag must never read an '
              'unreadable flag as false.',
        );
      });
    },
  );
}
