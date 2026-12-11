// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:crux_io/crux_io.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/services/formal/formal_containment.dart';
import 'package:simcrux/services/formal/formal_reconciliation.dart';

/// The identity across runs of a property that carries no label.
///
/// A label (yosys-slang keeps the user's) is the identity when there is one.
/// For an unlabelled property it is the shared `crux-fnv1a64/1` signature
/// ([CruxSignature]) over the task, the kind, the project-relative file and
/// the property's source text, which is the scheme LintCrux baselines and
/// the SARIF fingerprints use. The line number is never a field: an edit
/// above a property must not make it a new property.
///
/// The text is the source lines the property's location spans, from the line
/// it starts on to the line it ends on (`file:12.5-13.30` reads lines 12 and
/// 13). Yosys can start a property's span at the statement before it, so the
/// first line alone could be the same line for two asserts written one after
/// the other; the span's last line is the property's own. A property whose
/// source cannot be read gets no id rather than a guessed one: an id that
/// moved with the checkout would split a property's history.
///
/// **One id per property.** Two properties of one run that still come to the
/// same signature (the same text twice, or two asserts written on one line)
/// each get a signature that also covers their location, so each id names
/// one property. Only those ids then move when lines are added above.
abstract final class FormalPropertyIdentity {
  /// The longest source file read, in bytes. A property in a file larger
  /// than this has no id.
  static const int kMaxSourceBytes = 4 * 1024 * 1024;

  /// The most lines one property's text is read from. A span longer than
  /// this is read from its first line only.
  static const int kMaxSpanLines = 64;

  /// `<file>:<line>.<column>-<line>.<column>`, the span Yosys writes.
  static final RegExp _span = RegExp(r':(\d+)\.\d+-(\d+)\.\d+$');

  /// The line [property]'s span ends on, or its start line when the location
  /// names no end.
  static int _endLine(FormalPropertyResult property, int line) {
    final match =
        _span.firstMatch(property.rawLocation) ??
        _span.firstMatch(property.location);
    if (match == null || int.tryParse(match.group(1)!) != line) return line;
    final end = int.tryParse(match.group(2)!) ?? line;
    if (end < line || end - line >= kMaxSpanLines) return line;
    return end;
  }

  /// The signature of one property, from its fields and source line.
  static String signature({
    required String task,
    required String kind,
    required String file,
    required String sourceText,
  }) => CruxSignature.compute(<String>[
    task,
    kind.toUpperCase(),
    file,
  ], sourceText);

  /// The signature for every unlabelled property in [properties] whose
  /// source is readable, keyed by [FormalPropertyResult.key].
  ///
  /// A source is looked for, contained, under [projectRoot] (the file the
  /// result names); then where the `.sby` file's `[files]` ([files], relative
  /// to [sbyDirectory]) puts it, inside [projectRoot] or, with none, inside
  /// [sbyDirectory]; then in the task directory's `src/` copy that `sby`
  /// made. Reads are streamed and bounded, never a whole file on the calling
  /// isolate.
  static Future<Map<String, String>> signatures({
    required Iterable<FormalPropertyResult> properties,
    required String? projectRoot,
    required String taskDirectory,
    String? sbyDirectory,
    Map<String, String> files = const <String, String>{},
  }) async {
    final lines = <String, List<String>?>{};
    final out = <String, String>{};
    final read = <FormalPropertyResult>[];
    for (final property in properties) {
      if (property.label != null) continue;
      final file = property.file;
      final line = property.line;
      if (file == null || line == null || line < 1) continue;
      final candidates = <String>[
        if (projectRoot != null) ?_contained(projectRoot, file),
        if (sbyDirectory != null)
          ?_contained(
            projectRoot ?? sbyDirectory,
            p.isAbsolute(files[file] ?? file)
                ? files[file] ?? file
                : p.join(sbyDirectory, files[file] ?? file),
          ),
        ?_contained(p.join(taskDirectory, 'src'), file),
      ];
      final end = _endLine(property, line);
      String? text;
      for (final candidate in candidates) {
        final source = lines[candidate] ??= await _readLines(candidate);
        if (source != null && line <= source.length) {
          text = source
              .sublist(line - 1, end <= source.length ? end : line)
              .join('\n');
          break;
        }
      }
      if (text == null || text.trim().isEmpty) continue;
      out[property.key] = signature(
        task: property.task,
        kind: property.kind,
        file: file,
        sourceText: text,
      );
      read.add(property);
    }
    _separateShared(read, out);
    return out;
  }

  /// Gives every property in [properties] whose signature in [out] another
  /// property also has a signature that covers its location as well.
  ///
  /// Properties are told apart by [FormalPropertyResult.key] (task, kind and
  /// location), so two entries with one key are one property and keep one id.
  static void _separateShared(
    List<FormalPropertyResult> properties,
    Map<String, String> out,
  ) {
    final byKey = <String, FormalPropertyResult>{
      for (final property in properties) property.key: property,
    };
    final keysBySignature = <String, Set<String>>{};
    for (final key in byKey.keys) {
      keysBySignature.putIfAbsent(out[key]!, () => <String>{}).add(key);
    }
    for (final property in byKey.values) {
      final shared = out[property.key]!;
      if (keysBySignature[shared]!.length < 2) continue;
      out[property.key] = CruxSignature.compute(<String>[
        property.task,
        property.kind.toUpperCase(),
        property.location,
      ], shared);
    }
  }

  static String? _contained(String root, String file) {
    final path = p.isAbsolute(file) ? file : p.join(root, file);
    return FormalContainment.containedPath(root, path);
  }

  static Future<List<String>?> _readLines(String path) async {
    try {
      final handle = File(path);
      if (!handle.existsSync() || handle.lengthSync() > kMaxSourceBytes) {
        return null;
      }
      return await handle
          .openRead()
          .transform(const Utf8Decoder(allowMalformed: true))
          .transform(const LineSplitter())
          .toList();
    } on FileSystemException {
      return null;
    }
  }
}
