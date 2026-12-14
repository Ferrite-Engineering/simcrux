// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:path/path.dart' as p;

/// A project's own scratch: `<project>/.simcrux/scratch`, where `run` keeps
/// its work folders (`runs/<run_id>/<test>/`, with each test's waveform and
/// logs) when it is given a root, as `simcrux mcp` gives every call. The
/// project is the directory of its `simcrux.yaml`, and the folder sits
/// beside the project's other `.simcrux/` files.
///
/// Inside the project, a waveform `run` reports can be opened by any tool
/// held to the same root, and a link to it stays valid: it is not in the
/// system temporary directory, and only this project's own runs prune it.
///
/// When SimCrux makes the folder it writes a `.gitignore` holding `*` into
/// it, so the folder ignores itself and nothing in it is committed. A
/// `.gitignore` of the project's own is never read or changed. A folder on
/// the way (`.simcrux`, `scratch`, `runs`) that is a symbolic link or not a
/// directory is refused with a [FileSystemException] naming it, and nothing
/// is made inside it, so a project cannot point the work folders, or what
/// retention deletes, somewhere else.
abstract final class ProjectScratch {
  /// The project's SimCrux folder.
  static const String kProjectDir = '.simcrux';

  /// The scratch folder inside it.
  static const String kName = 'scratch';

  /// What the `.gitignore` SimCrux writes into the folder holds.
  static const String kGitignore = '*\n';

  /// The scratch folder of the project whose `simcrux.yaml` is
  /// [configPath]. Nothing is made.
  static String pathFor(String configPath) => p.join(
    p.dirname(p.normalize(p.absolute(configPath))),
    kProjectDir,
    kName,
  );

  /// Makes the scratch folder of the project whose `simcrux.yaml` is
  /// [configPath] when it is missing, with its `.gitignore`, and returns it.
  /// Throws a [FileSystemException] naming a folder on the way that is a
  /// symbolic link or not a directory.
  static String prepare(String configPath) {
    final scratch = pathFor(configPath);
    final dot = p.dirname(scratch);
    if (_typeOf(dot) == FileSystemEntityType.notFound) {
      Directory(dot).createSync();
    }
    _check(dot);
    if (_typeOf(scratch) == FileSystemEntityType.notFound) _make(scratch);
    _check(scratch);
    final runs = p.join(scratch, 'runs');
    if (_typeOf(runs) != FileSystemEntityType.notFound) _check(runs);
    return scratch;
  }

  static FileSystemEntityType _typeOf(String path) =>
      FileSystemEntity.typeSync(path, followLinks: false);

  /// Makes [scratch] with its `.gitignore` already inside, under its own
  /// name only once complete, so the folder is never seen without it.
  static void _make(String scratch) {
    final fresh = Directory(p.dirname(scratch)).createTempSync('.$kName-');
    File(p.join(fresh.path, '.gitignore')).writeAsStringSync(kGitignore);
    try {
      fresh.renameSync(scratch);
    } on FileSystemException {
      // Made by another SimCrux process in between: it is checked like any
      // existing folder.
      try {
        fresh.deleteSync(recursive: true);
      } on FileSystemException {
        // Left behind; its own `.gitignore` keeps it out of the project's
        // history too.
      }
    }
  }

  static void _check(String path) {
    final type = _typeOf(path);
    final why = type == FileSystemEntityType.link
        ? 'it is a symbolic link'
        : type != FileSystemEntityType.directory
        ? 'it is not a directory'
        : null;
    if (why != null) {
      throw FileSystemException(
        "SimCrux will not keep this project's work folders here: $why",
        path,
      );
    }
  }
}
