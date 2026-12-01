// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:analyzer/dart/analysis/utilities.dart';
import 'package:analyzer/dart/ast/ast.dart';
import 'package:analyzer/dart/ast/visitor.dart';
import 'package:crux_guards/crux_guards.dart'
    show CruxGuardSource, cruxAuditCipherSignatures;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

/// Guards the claim the suite's export-control position rests on:
/// **open core calls TLS and hashes; it does not encrypt.**
///
/// The suite's export-control position answers "which products implement
/// encryption?" with *WaveCrux Pro only*, and "which do not?" with NetCrux,
/// SimCrux and LintCrux in both tiers, WaveCrux open core, and every
/// crux-shared package. That is a claim about every target in the suite, so
/// every target tests it. This is SimCrux open core's copy.
///
/// Two separate things depend on the claim staying true:
///
/// 1. **The App Store declaration.** WaveCrux's `ios/Runner/Info.plist`
///    declares `ITSAppUsesNonExemptEncryption` as `false`, and the store
///    builds are open core. This target ships no iOS runner, so it carries no declaration of its own — but a cipher reaching it through crux-shared would reach WaveCrux too.
/// 2. **The open-core flip.** Publishing encryption *source code* triggers a
///    notification obligation (EAR §742.15(b)) that publishing TLS-calling code
///    does not. Open core is publishable without one only while it contains no
///    cipher.
///
/// Neither failure is loud. The notification obligation has no build-time
/// symptom at all, and a transitive pull-up through some unrelated new package
/// would produce no warning whatsoever. Hence a static guard.
///
/// **Hashing is deliberately allowed.** `crypto` (SHA/HMAC) is already a
/// transitive dependency and stays one — hashing is not encryption. So is
/// calling the platform's HTTPS stack, which is what every network path here
/// does.
///
/// If a cipher genuinely belongs here, the export-control position is what
/// needs revisiting first — do not simply delete an entry from the list below.
///
/// **Two halves.** The package list sees a cipher that arrives as a package
/// with a known name. A cipher written out by hand, or vendored under another
/// name, passes it, so the second half reads the text: every source file in
/// this repository, in any language, and in every package the build resolves,
/// through `cruxAuditCipherSignatures` (crux_guards), for constants no
/// ChaCha20, Salsa20, AES or Poly1305 implementation can avoid. This
/// repository's own sources allow nothing; the resolved packages allow
/// exactly the carriers in `_knownCipherCarriers`, each recorded by the
/// export-control position, and the password test holds the reason the one
/// carrier is acceptable.
void main() {
  test('SimCrux open core bundles no encryption implementation', () {
    final lock = File('pubspec.lock');
    expect(
      lock.existsSync(),
      isTrue,
      reason:
          'pubspec.lock is missing, so this guard cannot see the resolved '
          'dependency set. The lock is tracked on purpose; restore it.',
    );

    final resolved = _resolvedPackages(lock.readAsStringSync());
    final found = _encryptionPackages.where(resolved.contains).toList();

    expect(
      found,
      isEmpty,
      reason:
          'This target resolved an encryption package: ${found.join(', ')}.\n\n'
          'Encryption implementations belong only in WaveCrux Pro, the one '
          'target in the suite that declares one. Landing one here contradicts '
          "the suite's export-control position, and publishing this source "
          'acquires an EAR §742.15(b) notification obligation this repo does '
          'not otherwise have.\n\n'
          'This fires for transitive pull-ups too, which is the case nothing '
          'else would catch. Check `flutter pub deps` for who wants it.',
    );
  });

  test('this product still ships no iOS runner', () {
    // The plist half of WaveCrux's guard has nothing to assert here, and a
    // skipped test would quietly stop guarding the day that changes. So assert
    // the premise instead: if an ios/ runner appears, this fails and points at
    // the declaration that now has to be made.
    expect(
      Directory('ios').existsSync(),
      isFalse,
      reason:
          'An iOS runner appeared. Add the ITSAppUsesNonExemptEncryption=false '
          'assertion from wavecrux/test/static/no_bundled_encryption_test.dart '
          'to this file — App Store Connect prompts for that answer at every '
          'submission when the key is absent.',
    );
  });

  test('no source in this repository implements a cipher by hand', () {
    final result = cruxAuditCipherSignatures(
      sources: _sourcesUnder(Directory.current, label: '.'),
    );
    expect(
      result.isClean,
      isTrue,
      reason:
          'a hand-written cipher is in the open core:\n${result.describe()}\n\n'
          'No package name gives it away, so only this check sees it. It '
          "contradicts the suite's export-control position and owes an "
          'EAR §742.15(b) notification for the published source. Nothing is '
          'allow-listed: remove it, or settle the export-control position '
          'first.',
    );
    // Not vacuous: the walk reached lib/, bin/, test/ and tool/.
    expect(result.filesScanned, greaterThan(1000));
  });

  test('no package the build resolves implements a cipher by hand', () {
    final root = Directory.current.path;
    final config = File(p.join(root, '.dart_tool', 'package_config.json'));
    expect(
      config.existsSync(),
      isTrue,
      reason: 'run pub get: the resolved package set is unknown without it',
    );
    final packages =
        (jsonDecode(config.readAsStringSync())
                as Map<String, Object?>)['packages']!
            as List<Object?>;
    final sources = <CruxGuardSource>[];
    var outside = 0;
    for (final entry in packages.cast<Map<String, Object?>>()) {
      final dir = Directory.fromUri(
        config.uri.resolve(entry['rootUri']! as String),
      );
      // This repository's own sources are the test above.
      if (p.isWithin(root, dir.path) || p.equals(root, dir.path)) continue;
      if (!dir.existsSync()) continue;
      outside++;
      sources.addAll(_sourcesUnder(dir, label: entry['name']! as String));
    }
    final result = cruxAuditCipherSignatures(sources: sources);
    final carriers = {
      for (final finding in result.findings) p.split(finding.path).first,
    };
    expect(
      carriers,
      _knownCipherCarriers.keys.toSet(),
      reason:
          'the resolved packages that carry cipher constants changed:\n'
          '${result.describe()}\n\n'
          'A new one is a cipher under a name _encryptionPackages does not '
          'know: run `flutter pub deps` to find who wants it, and settle the '
          'export-control position before accepting it. One that left '
          '_knownCipherCarriers is good news: remove its entry.',
    );
    expect(outside, greaterThan(20), reason: 'no third-party package read');
  });

  test('no file that imports package:archive passes it a password', () {
    // `archive` is a known cipher carrier (below) only because its AES is
    // unreachable: it runs when a caller passes `password:` to ZipEncoder,
    // ZipFileEncoder, ZipDecoder.decodeBytes / decodeStream or the
    // extract-to-disk helpers, and at no other time. The carrier set sees
    // packages, not callers, so this test holds the other half: read the
    // syntax tree of every lib/ and bin/ file that imports the package (a
    // comment or a string is not an argument) and fail on any `password:`.
    final offenders = <String>[];
    var importers = 0;
    for (final file in _dartFilesUnder(const ['lib', 'bin'])) {
      final source = file.readAsStringSync();
      final unit = parseString(
        content: source,
        path: file.absolute.path,
        throwIfDiagnostics: false,
      ).unit;
      final importsArchive = unit.directives
          .whereType<NamespaceDirective>()
          .any(
            (d) => d.uri.stringValue?.startsWith('package:archive/') ?? false,
          );
      if (!importsArchive) continue;
      importers++;
      final finder = _PasswordArgumentFinder();
      unit.accept(finder);
      for (final argument in finder.found) {
        final line = unit.lineInfo.getLocation(argument.offset).lineNumber;
        offenders.add('${file.path}:$line: ${argument.toSource()}');
      }
    }
    expect(
      offenders,
      isEmpty,
      reason:
          'a password reaches package:archive:\n${offenders.join('\n')}\n\n'
          "That makes archive's ZIP AES reachable: the open core would encrypt "
          "or decrypt with it, and the suite's export-control position (fourth "
          'entry of 2026-11-30, which keeps the package on the ground that the '
          'AES is never called) no longer holds. Settle the export-control '
          'position before passing one.',
    );
    // Not vacuous: the flow archive extractor imports it.
    expect(importers, greaterThanOrEqualTo(1));
  });
}

/// Every `.dart` file under [roots] (relative to the package root), skipping
/// generated build output.
Iterable<File> _dartFilesUnder(List<String> roots) sync* {
  for (final root in roots) {
    final dir = Directory(root);
    if (!dir.existsSync()) continue;
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is File && entity.path.endsWith('.dart')) yield entity;
    }
  }
}

/// Collects every named argument called `password`, whatever it is passed
/// to: in a file that imports `package:archive` none is expected at all.
class _PasswordArgumentFinder extends RecursiveAstVisitor<void> {
  final found = <NamedExpression>[];

  @override
  void visitNamedExpression(NamedExpression node) {
    if (node.name.label.name == 'password') found.add(node);
    super.visitNamedExpression(node);
  }
}

/// Resolved packages known to carry cipher constants, each with why it is
/// here. An exact set: a new carrier fails the guard, and so does an entry
/// that no longer matches anything.
///
/// These are not hand-written ciphers in this tree. They are recorded so the
/// export-control position can rule on them by name, and so that a second
/// one cannot arrive unseen.
const _knownCipherCarriers = <String, String>{
  'archive':
      'ZIP reading for zipped CI artifacts, which the flow archive extractor '
      'opens to import implementation-flow runs. The package also implements '
      'ZIP AES for password-protected archives; SimCrux never passes a '
      'password, so it neither encrypts nor decrypts with it (the password '
      "test above holds that). Recorded in the suite's export-control "
      'position, fourth entry of 2026-11-30: linked but unreachable, the '
      'package kept and guarded.',
};

/// Source files in any language a cipher could be written in.
const _sourceExtensions = <String>{
  '.c',
  '.cc',
  '.cjs',
  '.cpp',
  '.cxx',
  '.dart',
  '.go',
  '.h',
  '.hh',
  '.hpp',
  '.java',
  '.js',
  '.kt',
  '.m',
  '.mjs',
  '.mm',
  '.py',
  '.rs',
  '.swift',
  '.ts',
};

/// Build output, caches and checkouts of other repositories, never sources
/// of this one. `crux-shared` is its own published repository, with its own
/// copy of this guard.
const _skippedDirectories = <String>{
  '.dart_tool',
  '.git',
  '.idea',
  '.symlinks',
  'Pods',
  'build',
  'crux-shared',
  'ephemeral',
  'node_modules',
  'target',
};

List<CruxGuardSource> _sourcesUnder(Directory dir, {required String label}) {
  final found = <CruxGuardSource>[];
  void walk(Directory d) {
    for (final entity in d.listSync(followLinks: false)) {
      final name = p.basename(entity.path);
      if (entity is Directory) {
        if (!_skippedDirectories.contains(name)) walk(entity);
      } else if (entity is File &&
          _sourceExtensions.contains(p.extension(name).toLowerCase())) {
        found.add(
          CruxGuardSource(
            path: p.join(label, p.relative(entity.path, from: dir.path)),
            source: utf8.decode(entity.readAsBytesSync(), allowMalformed: true),
          ),
        );
      }
    }
  }

  walk(dir);
  return found;
}

/// Packages that implement a cipher, as opposed to hashing or calling the
/// platform's TLS.
///
/// Not exhaustive — no fixed list can be — but it covers what a Flutter project
/// realistically reaches for, including the maintained forks that appeared after
/// `cryptography` went quiet. Kept byte-identical to WaveCrux's copy on purpose:
/// a per-repo list that drifts is a per-repo answer to a suite-wide question.
const _encryptionPackages = <String>{
  'cryptography',
  'cryptography_flutter',
  'cryptography_flutter_plus',
  'cryptography_plus',
  'encrypt',
  'flutter_sodium',
  'libsodium',
  'pointycastle',
  'sodium',
  'sodium_libs',
  'steel_crypt',
  'webcrypto',
};

/// Every package name in a `pubspec.lock`, regardless of dependency kind.
///
/// Transitive entries matter as much as direct ones here: the failure this
/// guards against is a cipher arriving as somebody else's dependency, which is
/// invisible in `pubspec.yaml`. Package entries are the two-space-indented keys
/// under `packages:`; the file's other top-level sections (`sdks:`) have no
/// such nesting to confuse.
Set<String> _resolvedPackages(String lock) => RegExp(
  r'^  ([a-z_0-9]+):$',
  multiLine: true,
).allMatches(lock).map((m) => m.group(1)!).toSet();
