// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

part of 'config_loader.dart';

// ── keys the loader reads, and a warning for every other one ──────────
//
// The section readers look keys up by name and never list what they did
// not ask for, so a typo such as `include_dir:` (for `include_dirs:`) used to
// load without a word and the test ran without its include path. This pass
// walks the same tree once more, after the readers, and gives every key
// none of them reads a `warning` ([kConfigUnknownKeyCode]) at the key's own
// line: where the key is, and the known key it is nearest to.
//
// Warnings only, never errors: a file an older SimCrux wrote, or one that
// carries keys for a newer one, keeps loading.
//
// Each table below is what the matching reader reads, key for key. A reader
// that learns a key adds it here in the same change, or every file that uses
// the key warns.
//
// Not walked:
//
// - `formal:` and `flow:`, whose readers already refuse an unknown key
//   (`_kFormalKeys`, `_kFlowKeys` and the tables beside it);
// - the maps whose keys are the user's own names, passed through as they
//   are: `defines`, `parameters`, `simulators.<id>.env`,
//   `simulators.<id>.options` (driver options), and the simulator ids and
//   suite names themselves.

/// The top level of a project file.
const Set<String> _kTopLevelKeys = <String>{
  'version',
  'project_id',
  'includes',
  'defaults',
  'simulators',
  'output',
  'flow',
  'suites',
};

/// `defaults:` (`ConfigLoader.parse`).
const Set<String> _kDefaultsKeys = <String>{
  'simulator',
  'pass_fail',
  'waveform',
  'signals_of_interest',
  'timeout',
  'riscv',
  'formal',
};

/// A suite (`ConfigLoader._parseSuite`).
const Set<String> _kSuiteKeys = <String>{
  'description',
  'simulator',
  'pass_fail',
  'waveform',
  'signals_of_interest',
  'timeout',
  'riscv',
  'formal',
  'sources',
  'include_dirs',
  'defines',
  'resources',
  'tests',
};

/// A test, one entry of a suite's `tests:` (`ConfigLoader._parseSuite`).
const Set<String> _kTestKeys = <String>{
  'name',
  'top',
  'simulator',
  'pass_fail',
  'waveform',
  'signals_of_interest',
  'timeout',
  'riscv',
  'formal',
  'sources',
  'include_dirs',
  'defines',
  'parameters',
  'seeds',
  'seed',
  'resources',
};

/// `simulators.<id>` (`_readSimulatorBinaries`).
const Set<String> _kSimulatorEntryKeys = <String>{
  'source',
  'path',
  'env',
  'options',
};

/// `output:` (`_readOutputConfig`).
const Set<String> _kOutputKeys = <String>{
  'streaming',
  'results_path',
  'summary_path',
};

/// `waveform:` at any level (`_readWaveformPolicy`).
const Set<String> _kWaveformKeys = <String>{'capture', 'format'};

/// The map form of a `sources:` entry (`_readSourceEntries`).
const Set<String> _kSourceEntryKeys = <String>{'path', 'language'};

/// `pass_fail:` by its `type:` (`_readPassFailConfig`). A block whose type
/// is missing or unknown is already an error and is not checked.
const Map<String, Set<String>> _kPassFailKeysByType = <String, Set<String>>{
  'exit_code': <String>{'type'},
  'string_match': <String>{'type', 'pass_string', 'fail_string'},
  'regex': <String>{'type', 'pass_pattern', 'fail_pattern'},
  'cocotb': <String>{'type', 'allow_no_tests'},
  'uvm_report': <String>{
    'type',
    'fatal_threshold',
    'error_threshold',
    'warning_threshold',
  },
  'golden_compare': <String>{'type', 'profile', 'dut', 'reference'},
  'composite': <String>{'type', 'all_of', 'any_of'},
  'use': <String>{'type', 'name'},
};

/// `riscv:` at any level (`_readRiscvConfig`).
const Set<String> _kRiscvKeys = <String>{
  'isa',
  'reference',
  'arch_test',
  'toolchain',
  'target',
  'compile',
  'riscof',
  'signature',
  'formal',
  'extensions',
  'mode',
  'demo_signatures',
  'test',
  'extension',
  'demo_case',
};

/// The maps inside `riscv:`, each by its key (`_readRiscvReference` and the
/// readers beside it).
const Map<String, Set<String>> _kRiscvSubKeys = <String, Set<String>>{
  'reference': <String>{'model', 'path', 'args'},
  'arch_test': <String>{'suite_path', 'revision'},
  'toolchain': <String>{'prefix', 'path'},
  'target': <String>{'command', 'plugin_path'},
  'compile': <String>{'command', 'extra_args', 'link_script', 'include_dirs'},
  'riscof': <String>{'command', 'binary'},
  'signature': <String>{'dut', 'reference', 'word_size'},
  'formal': <String>{
    'checks_dir',
    'sby_binary',
    'command',
    'demo_outputs',
    'check',
    'sby_file',
    'task',
    'group',
  },
};

/// One warning per key of [root] that the loader does not read, in document
/// order.
List<ConfigLoaderError> _unknownKeyWarnings(YamlMap root, String path) {
  final out = <ConfigLoaderError>[];

  void check(YamlNode? node, Set<String> known, String place) {
    if (node is! YamlMap) return;
    for (final keyNode in node.nodes.keys) {
      final key = keyNode is YamlNode ? keyNode.value : keyNode;
      if (key is String && known.contains(key)) continue;
      final name = '$key';
      final near = _nearestKnownKey(name, known);
      out.add(
        _error(
          path: path,
          node: keyNode is YamlNode ? keyNode : node,
          severity: ConfigLoaderErrorSeverity.warning,
          code: kConfigUnknownKeyCode,
          message:
              '$place: unknown key $name'
              '${near == null ? '' : '; did you mean $near?'}',
        ),
      );
    }
  }

  void checkPassFail(YamlNode? node, String place) {
    if (node is! YamlMap) return;
    final known = _kPassFailKeysByType[node['type']];
    if (known == null) return;
    check(node, known, place);
    for (final list in const <String>['all_of', 'any_of']) {
      final children = node.nodes[list];
      if (children is! YamlList) continue;
      for (var i = 0; i < children.nodes.length; i++) {
        checkPassFail(children.nodes[i], '$place.$list entry ${i + 1}');
      }
    }
  }

  void checkRiscv(YamlNode? node, String place) {
    if (node is! YamlMap) return;
    check(node, _kRiscvKeys, place);
    for (final sub in _kRiscvSubKeys.entries) {
      check(node.nodes[sub.key], sub.value, '$place.${sub.key}');
    }
  }

  void checkSources(YamlNode? node, String place) {
    if (node is! YamlList) return;
    for (var i = 0; i < node.nodes.length; i++) {
      check(node.nodes[i], _kSourceEntryKeys, '$place, sources entry ${i + 1}');
    }
  }

  // The blocks every level shares. [placeOf] names one of them: `<level>,
  // <key>` under a suite or a test, `defaults.<key>` under `defaults`.
  void checkShared(YamlMap level, String Function(String key) placeOf) {
    check(level.nodes['waveform'], _kWaveformKeys, placeOf('waveform'));
    checkPassFail(level.nodes['pass_fail'], placeOf('pass_fail'));
    checkRiscv(level.nodes['riscv'], placeOf('riscv'));
  }

  check(root, _kTopLevelKeys, 'top level');

  final defaults = root.nodes['defaults'];
  if (defaults is YamlMap) {
    check(defaults, _kDefaultsKeys, 'defaults');
    checkShared(defaults, (key) => 'defaults.$key');
  }

  final simulators = root.nodes['simulators'];
  if (simulators is YamlMap) {
    for (final entry in simulators.nodes.entries) {
      final id = entry.key is YamlNode
          ? (entry.key as YamlNode).value
          : entry.key;
      check(entry.value, _kSimulatorEntryKeys, 'simulators.$id');
    }
  }

  check(root.nodes['output'], _kOutputKeys, 'output');

  final suites = root.nodes['suites'];
  if (suites is YamlMap) {
    for (final entry in suites.nodes.entries) {
      final suite = entry.value;
      if (suite is! YamlMap) continue;
      final suiteName = entry.key is YamlNode
          ? (entry.key as YamlNode).value
          : entry.key;
      final suitePlace = 'suite $suiteName';
      check(suite, _kSuiteKeys, suitePlace);
      checkShared(suite, (key) => '$suitePlace, $key');
      checkSources(suite.nodes['sources'], suitePlace);
      final tests = suite.nodes['tests'];
      if (tests is! YamlList) continue;
      for (var i = 0; i < tests.nodes.length; i++) {
        final test = tests.nodes[i];
        if (test is! YamlMap) continue;
        final name = test['name'];
        final testPlace =
            '$suitePlace, test ${name is String ? name : '${i + 1}'}';
        check(test, _kTestKeys, testPlace);
        checkShared(test, (key) => '$testPlace, $key');
        checkSources(test.nodes['sources'], testPlace);
      }
    }
  }
  // Document order, the order a person reads the file in. Two keys never
  // share a line and column, so the order is total.
  return out..sort((a, b) {
    final byLine = (a.line ?? 0).compareTo(b.line ?? 0);
    return byLine != 0 ? byLine : (a.column ?? 0).compareTo(b.column ?? 0);
  });
}

/// The key of [known] that [key] is most likely a misspelling of, or null
/// when none is near.
///
/// Near is a singular or plural of it (`include_dir` and `include_dirs`), or
/// within two single-character edits, ignoring case. A key of three
/// characters or fewer gets one edit: two edits turn `foo` into `top`, which
/// is a guess, not a near miss. On a tie, the first in alphabetical order, so
/// the answer is the same on every run.
String? _nearestKnownKey(String key, Set<String> known) {
  final lower = key.toLowerCase();
  bool plural(String a, String b) =>
      a == '${b}s' ||
      b == '${a}s' ||
      a == '${b}es' ||
      b == '${a}es' ||
      (a.endsWith('ies') && b == '${a.substring(0, a.length - 3)}y') ||
      (b.endsWith('ies') && a == '${b.substring(0, b.length - 3)}y');
  final limit = lower.length <= 3 ? 1 : 2;
  String? best;
  var bestScore = limit + 1;
  for (final candidate in known.toList()..sort()) {
    final other = candidate.toLowerCase();
    final score = plural(lower, other) ? 0 : _editDistance(lower, other);
    if (score < bestScore) {
      best = candidate;
      bestScore = score;
    }
  }
  return best;
}

/// The Levenshtein distance between [a] and [b]: the fewest insertions,
/// deletions and substitutions of one character that turn one into the
/// other.
int _editDistance(String a, String b) {
  var previous = List<int>.generate(b.length + 1, (j) => j);
  for (var i = 1; i <= a.length; i++) {
    final current = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a.codeUnitAt(i - 1) == b.codeUnitAt(j - 1) ? 0 : 1;
      current[j] = <int>[
        previous[j] + 1,
        current[j - 1] + 1,
        previous[j - 1] + cost,
      ].reduce((x, y) => x < y ? x : y);
    }
    previous = current;
  }
  return previous[b.length];
}
