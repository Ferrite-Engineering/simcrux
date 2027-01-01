// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

/// The names of the named scopes at the top of the VCD at [path], in the
/// order the header declares them, without repeats.
///
/// Only the header is read, up to `$enddefinitions` or [maxBytes], whichever
/// comes first; no value change is ever parsed. Variables declared above every
/// scope (a solver's clock, say) are not scopes and are skipped.
///
/// Empty when the file is missing, unreadable or declares no scope.
///
/// A formal run's trace is rooted at the design the job script elaborated
/// (`prep -top handshake`), which is not the name SimCrux gave the test: the
/// importers name a test after its task or check. This is how a hand-off
/// finds the scope that actually holds the design's signals.
Future<List<String>> vcdTopLevelScopes(
  String path, {
  int maxBytes = 64 * 1024 * 1024,
}) async => <String>[
  for (final scope in await vcdTopScopeTree(path, maxBytes: maxBytes))
    scope.name,
];

/// One scope at the top of a VCD header and the scopes declared directly
/// inside it.
class VcdTopScope {
  /// Creates a top scope entry.
  const VcdTopScope(this.name, this.children);

  /// The scope's name, as the header spells it.
  final String name;

  /// The names of the scopes one level down, in header order, without
  /// repeats. Scopes further down are not read.
  final List<String> children;
}

/// The scopes at the top of the VCD at [path] with their direct child scopes:
/// the same scopes as [vcdTopLevelScopes], in the same order, read the same
/// way (header only, up to `$enddefinitions` or [maxBytes]).
///
/// A top scope the header opens twice is one entry holding the children of
/// both. Empty when the file is missing, unreadable or declares no scope.
///
/// Verilator wraps its whole model in one `TOP` scope, so the testbench a
/// test names in `top:` is a child of it (`TOP.tb.clk`), where Icarus puts
/// the testbench at the top (`tb.clk`). This is how a simulation row's
/// hand-off tells the two apart without reading past the header.
Future<List<VcdTopScope>> vcdTopScopeTree(
  String path, {
  int maxBytes = 64 * 1024 * 1024,
}) async {
  final tokens = _VcdHeaderTokens();
  try {
    final file = File(path);
    if (!file.existsSync()) return const <VcdTopScope>[];
    var read = 0;
    await for (final chunk in file.openRead().transform(latin1.decoder)) {
      read += chunk.length;
      if (tokens.feed(chunk) || read >= maxBytes) break;
    }
  } on Object {
    // A trace that cannot be read has no scopes to offer; the hand-off still
    // opens it. What was read before the failure is kept.
  }
  return <VcdTopScope>[
    for (final entry in tokens.tree.entries)
      VcdTopScope(entry.key, List<String>.unmodifiable(entry.value)),
  ];
}

/// What the first bytes of a trace file say it holds.
enum TraceContent {
  /// An FST: the file opens with an FST header block.
  fst,

  /// A text VCD: the first byte after leading whitespace is `$`.
  vcdText,

  /// Neither, or the file is missing, too short or unreadable.
  unknown,
}

/// The first nine bytes of every FST (FST format specification, header
/// block): block type 0, then the header block's length, 329 (0x149), as a
/// big-endian u64. Spelled as bytes: a u64 does not fit a web int.
const List<int> _fstHead = <int>[0, 0, 0, 0, 0, 0, 0, 0x01, 0x49];

/// What the trace at [path] holds, from its first bytes, whatever its name.
///
/// The extension cannot decide it: Verilator writes FST bytes into whatever
/// file the testbench's `$dumpfile` names, and testbenches usually name that
/// file `.vcd`. An FST opens with byte 0 and then its header block's length,
/// 329, as a big-endian u64; a VCD is text that opens with a `$` keyword (IEEE 1364
/// section 18), possibly after whitespace. Only the first [headBytes] are
/// read.
Future<TraceContent> traceContentOf(String path, {int headBytes = 4096}) async {
  RandomAccessFile? raf;
  try {
    raf = await File(path).open();
    final head = await raf.read(headBytes);
    if (head.length >= _fstHead.length) {
      var matches = true;
      for (var i = 0; i < _fstHead.length; i++) {
        if (head[i] != _fstHead[i]) {
          matches = false;
          break;
        }
      }
      if (matches) return TraceContent.fst;
    }
    for (final byte in head) {
      if (byte == 0x20 || byte == 0x0A || byte == 0x0D || byte == 9) continue;
      return byte == 0x24 ? TraceContent.vcdText : TraceContent.unknown;
    }
    return TraceContent.unknown;
  } on Object {
    return TraceContent.unknown;
  } finally {
    await raf?.close();
  }
}

/// Reads a VCD header as a stream of whitespace-separated tokens, keeping
/// track of scope depth. Inside a command only `$end` means anything: a
/// variable may be called `$procmux$12`, and a comment may mention `$scope`.
class _VcdHeaderTokens {
  /// Each top scope's name, in header order, to its direct children.
  final Map<String, List<String>> tree = <String, List<String>>{};
  final StringBuffer _partial = StringBuffer();
  String? _command;
  final List<String> _scopeArguments = <String>[];
  int _depth = 0;
  String? _openTop;

  /// Feeds [chunk]; true once `$enddefinitions` has been seen.
  bool feed(String chunk) {
    var start = 0;
    for (var i = 0; i < chunk.length; i++) {
      if (!_isSpace(chunk.codeUnitAt(i))) continue;
      if (i > start) _partial.write(chunk.substring(start, i));
      start = i + 1;
      if (_flush()) return true;
    }
    if (start < chunk.length) _partial.write(chunk.substring(start));
    return false;
  }

  static bool _isSpace(int c) => c == 0x20 || c == 0x0A || c == 0x0D || c == 9;

  bool _flush() {
    if (_partial.isEmpty) return false;
    final token = _partial.toString();
    _partial.clear();
    return _token(token);
  }

  bool _token(String token) {
    final command = _command;
    if (command == null) {
      if (token == r'$enddefinitions') return true;
      if (token.startsWith(r'$')) {
        _command = token;
        _scopeArguments.clear();
      }
      return false;
    }
    if (token != r'$end') {
      if (command == r'$scope') _scopeArguments.add(token);
      return false;
    }
    _command = null;
    if (command == r'$scope') {
      // `$scope <type> <name> $end`
      final name = _scopeArguments.length >= 2 ? _scopeArguments[1] : null;
      if (name != null) {
        if (_depth == 0) {
          tree.putIfAbsent(name, () => <String>[]);
          _openTop = name;
        } else if (_depth == 1) {
          final children = tree[_openTop];
          if (children != null && !children.contains(name)) {
            children.add(name);
          }
        }
      } else if (_depth == 0) {
        // A nameless top scope: nothing below it belongs to the last one.
        _openTop = null;
      }
      _depth++;
    } else if (command == r'$upscope') {
      if (_depth > 0) _depth--;
      if (_depth == 0) _openTop = null;
    }
    return false;
  }
}
