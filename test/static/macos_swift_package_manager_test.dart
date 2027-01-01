// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The macOS runner resolves its plugins through Swift Package Manager only.
///
/// Every plugin this app uses on macOS is a Swift package. A Podfile left in
/// `macos/` makes each `flutter build macos` run `pod install`, which rewrites
/// `Runner.xcodeproj` (it drops the `[CP] Embed Pods Frameworks` phase and
/// reorders entries), so every local build left the tree dirty. The project
/// also opts in to Swift Package Manager in its own pubspec, so a machine whose
/// global `flutter config` turns it off still builds the same way.
void main() {
  test('pubspec.yaml enables Swift Package Manager for this project', () {
    expect(
      _flutterSection(File('pubspec.yaml').readAsStringSync()),
      matches(
        RegExp(
          r'^  config:\n(?:    .*\n)*?    enable-swift-package-manager: true$',
          multiLine: true,
        ),
      ),
      reason:
          'flutter.config.enable-swift-package-manager must be true in this '
          "project's pubspec.yaml, not only in a machine's flutter config.",
    );
  });

  test('macos/ has no Podfile', () {
    for (final path in const ['macos/Podfile', 'macos/Podfile.lock']) {
      expect(
        File(path).existsSync(),
        isFalse,
        reason:
            '$path is back. With it, every macOS build runs pod install and '
            'rewrites Runner.xcodeproj. Plugins come from Swift packages.',
      );
    }
  });

  test('the Runner project carries no CocoaPods integration', () {
    final project = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    for (final marker in const [
      '[CP] ',
      'Pods_Runner',
      'Pods-Runner',
      'PODS_ROOT',
      '/* Pods */',
    ]) {
      expect(
        project,
        isNot(contains(marker)),
        reason: 'project.pbxproj still names "$marker".',
      );
    }
    expect(
      project,
      contains('FlutterGeneratedPluginSwiftPackage'),
      reason: 'The Runner target does not link the generated Swift package.',
    );
  });

  test('neither the xcconfigs nor the workspace reach for Pods', () {
    for (final path in const [
      'macos/Flutter/Flutter-Debug.xcconfig',
      'macos/Flutter/Flutter-Release.xcconfig',
      'macos/Runner.xcworkspace/contents.xcworkspacedata',
    ]) {
      expect(
        File(path).readAsStringSync(),
        isNot(contains('Pods')),
        reason: '$path still refers to the Pods project or its xcconfig.',
      );
    }
  });
}

/// The `flutter:` block of a pubspec: from its key to the next top-level key.
String _flutterSection(String pubspec) {
  final lines = pubspec.split('\n');
  final start = lines.indexOf('flutter:');
  if (start == -1) return '';
  final out = StringBuffer();
  for (final line in lines.skip(start + 1)) {
    if (line.isNotEmpty && !line.startsWith(' ') && !line.startsWith('#')) {
      break;
    }
    out.writeln(line);
  }
  return out.toString();
}
