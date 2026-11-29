// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

/// The version to report for the running app, given what the platform says
/// ([platformVersion], from `package_info_plus`) and the version this source
/// declares ([declared], equal to `pubspec.yaml`'s by a test).
///
/// On macOS and iOS, `flutter build` deletes every character of the build name
/// that is not a digit or a dot (`validatedBuildNameForPlatform` in
/// flutter_tools), so `2.0.0-beta.1` reaches `CFBundleShortVersionString` as
/// `2.0.0.1`. That reads wrong in the About dialog, and the update check cannot
/// parse it as semver, so a pre-release on macOS was never offered the release
/// that followed it. When [platformVersion] is exactly that rewrite of
/// [declared], [declared] is returned; any other value passes through.
String resolveRunningVersion(String platformVersion, String declared) {
  if (platformVersion == declared) return platformVersion;
  return platformVersion == appleBuildName(declared)
      ? declared
      : platformVersion;
}

/// What `flutter build macos` or `ios` makes of [buildName]: every character
/// other than a digit or a dot removed, empty segments dropped, padded to three
/// segments with `0`.
String appleBuildName(String buildName) {
  final segments = buildName
      .replaceAll(RegExp(r'[^\d.]'), '')
      .split('.')
      .where((s) => s.isNotEmpty)
      .toList();
  while (segments.length < 3) {
    segments.add('0');
  }
  return segments.join('.');
}
