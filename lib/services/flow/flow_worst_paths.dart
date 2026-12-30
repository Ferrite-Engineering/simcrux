// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:convert';
import 'dart:io';

import 'package:crux_flow/crux_flow.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/domain/models/flow_config.dart';
import 'package:simcrux/services/flow/flow_run_reading.dart';

/// One worst timing path with where its ends and segments land in the RTL.
@immutable
class FlowPathRow {
  /// Creates the row.
  const FlowPathRow({
    required this.path,
    this.startpoint = RtlMapping.unmapped,
    this.endpoint = RtlMapping.unmapped,
    this.segments = const <RtlMapping>[],
  });

  /// The path as the tool reported it.
  final TimingPath path;

  /// Where the path's start lands.
  final RtlMapping startpoint;

  /// Where the path's end lands.
  final RtlMapping endpoint;

  /// One mapping per segment, in path order; empty when nothing was mapped.
  final List<RtlMapping> segments;

  /// The path's fidelity: the less precise of its two ends, so a path is
  /// never labelled better than its weaker end.
  MappingFidelity get fidelity =>
      startpoint.fidelity.index >= endpoint.fidelity.index
      ? startpoint.fidelity
      : endpoint.fidelity;

  /// The mapping of segment [index], unmapped when there is none.
  RtlMapping segmentMapping(int index) =>
      index < segments.length ? segments[index] : RtlMapping.unmapped;
}

/// Why a run lists no worst paths, when it lists none.
enum FlowWorstPathsGap {
  /// The run's report lists no critical paths.
  none,

  /// A LibreLane run whose post-route STA step wrote no setup listing for
  /// the corner read (the step did not run, or the listing was trimmed);
  /// the slack and violation counts are in its metrics.
  librelaneNotRead,

  /// The run's report could not be read.
  unreadable,
}

/// The worst paths of one run.
@immutable
class FlowWorstPaths {
  /// Creates the result.
  FlowWorstPaths({
    List<FlowPathRow> rows = const <FlowPathRow>[],
    this.mapped = false,
    this.gap,
  }) : rows = List<FlowPathRow>.unmodifiable(rows);

  /// The paths, worst first.
  final List<FlowPathRow> rows;

  /// Whether a synthesised netlist was found to map the paths against.
  final bool mapped;

  /// Why [rows] is empty, when it is.
  final FlowWorstPathsGap? gap;
}

/// Reads the worst paths of the run [ref] names and maps each to the RTL.
///
/// nextpnr: the paths are the report's `critical_paths`; the registers come
/// from the run's synthesised netlist and the spans from the placed one
/// (`post.json`, else the synthesised netlist) when the run holds them. The
/// synthesised netlist is, in order: the file [netlist] names (the flow
/// entry's `netlist:`, a path inside the run directory), `synth.json`, then
/// the one `*.json` in the run directory that reads as a Yosys netlist
/// (`report.json` and `post.json` aside; several is no choice). A run with
/// none lists its paths unmapped. Every file read resolves inside the run
/// directory and is size-capped; a [netlist] that is absolute or leaves the
/// run directory is ignored.
///
/// LibreLane: the paths are the post-route STA setup listing of the corner
/// the setup checker checks (crux_flow's `OpenStaReportReader`, worst
/// first); they map through the synthesis step's netlist sidecar, whose
/// `write_verilog` names the listing uses, to the nearest register.
///
/// Reads whole files, so the app calls it off the UI isolate.
Future<FlowWorstPaths> readFlowWorstPaths(
  FlowRunRef ref, {
  String? netlist,
  FlowInputLimits limits = FlowInputLimits.defaults,
}) async {
  if (ref.kind == FlowKind.librelane) {
    final reading = await LibreLaneReaders.standard(
      limits: limits,
    ).read(ref.root, tag: ref.tag);
    return await _mapLibreLanePaths(ref.root, reading, limits);
  }
  final root = ref.root;
  final reading = await NextpnrRunReader(limits: limits).readRunDir(root);
  if (reading.run.timing.isEmpty) {
    return FlowWorstPaths(
      gap: reading.nextpnrReport == null
          ? FlowWorstPathsGap.unreadable
          : FlowWorstPathsGap.none,
    );
  }
  return await mapNextpnrWorstPaths(
    root,
    reading.run.timing,
    netlist: netlist,
    limits: limits,
  );
}

/// The worst paths [reading] already holds, mapped to the RTL as
/// [readFlowWorstPaths] maps a run's: nothing but the netlists is read, so
/// a run ingested from a report under any name maps the paths it lists, and
/// never another run's.
///
/// A LibreLane reading maps its setup paths through the synthesis step's
/// netlist sidecar; a nextpnr reading maps its critical paths through
/// [mapNextpnrWorstPaths] ([netlist] as there). Reads files; off the UI
/// isolate.
Future<FlowWorstPaths> mapFlowReadingWorstPaths(
  FlowReading reading, {
  String? netlist,
  FlowInputLimits limits = FlowInputLimits.defaults,
}) async {
  final root = reading.run.ref.root;
  if (reading.run.ref.kind == FlowKind.librelane) {
    final librelane = reading.librelane;
    if (librelane == null) {
      return await readFlowWorstPaths(reading.run.ref, limits: limits);
    }
    return await _mapLibreLanePaths(root, librelane, limits);
  }
  if (reading.run.timing.isEmpty) {
    return FlowWorstPaths(
      gap: reading.nextpnrReport == null
          ? FlowWorstPathsGap.unreadable
          : FlowWorstPathsGap.none,
    );
  }
  return await mapNextpnrWorstPaths(
    root,
    reading.run.timing,
    netlist: netlist,
    limits: limits,
  );
}

/// Maps [paths], a nextpnr run's critical paths in the report's order,
/// through the resolver of the run in [root] ([flowRunResolver], with
/// [netlist] as there). A run with no netlist that reads lists its paths
/// unmapped; a path whose mapping fails part-way is listed unmapped. The
/// Flow Runs panel, the JSON document's worst paths and the SARIF export
/// all map through here and [flowRunResolver].
Future<FlowWorstPaths> mapNextpnrWorstPaths(
  String root,
  List<TimingPath> paths, {
  String? netlist,
  FlowInputLimits limits = FlowInputLimits.defaults,
}) async {
  if (paths.isEmpty) return FlowWorstPaths(gap: FlowWorstPathsGap.none);
  final resolver = await flowRunResolver(
    root,
    netlist: netlist,
    limits: limits,
  );
  if (resolver == null) {
    return FlowWorstPaths(
      rows: <FlowPathRow>[for (final path in paths) FlowPathRow(path: path)],
    );
  }
  return FlowWorstPaths(
    mapped: true,
    rows: <FlowPathRow>[
      for (final path in paths)
        if (_map(resolver, path) case final mapping)
          FlowPathRow(
            path: path,
            startpoint: mapping.startpoint,
            endpoint: mapping.endpoint,
            segments: mapping.segments,
          ),
    ],
  );
}

Future<FlowWorstPaths> _mapLibreLanePaths(
  String root,
  LibreLaneReading reading,
  FlowInputLimits limits,
) async {
  final paths = reading.run.timing;
  if (paths.isEmpty) {
    return FlowWorstPaths(
      // A listing that is there and fails to read is unreadable; no
      // listing, or an empty one (a trimmed corner), has no paths to show.
      gap:
          reading.timingProblem != null &&
              reading.run.artifacts.containsKey('sta_max')
          ? FlowWorstPathsGap.unreadable
          : FlowWorstPathsGap.librelaneNotRead,
    );
  }
  final sidecar = reading.run.artifacts['synthesis_netlist'];
  LibreLaneNetlist? netlist;
  RtlRegisterSet? registers;
  if (sidecar != null) {
    try {
      final path = FlowContainment(<String>[
        root,
      ]).require(p.join(root, sidecar));
      netlist = await LibreLaneNetlist.read(path, limits: limits);
      registers = await RtlRegisterSet.read(path, limits: limits);
    } on FlowContainmentException {
      netlist = null;
    } on FlowReadException {
      netlist = null;
    } on FileSystemException {
      netlist = null;
    }
  }
  if (netlist == null || registers == null) {
    return FlowWorstPaths(
      rows: <FlowPathRow>[for (final path in paths) FlowPathRow(path: path)],
    );
  }
  return FlowWorstPaths(
    mapped: true,
    rows: <FlowPathRow>[
      for (final path in paths)
        if (netlist.resolvePath(path, registers) case final mapping)
          FlowPathRow(
            path: path,
            startpoint: mapping.startpoint,
            endpoint: mapping.endpoint,
            segments: mapping.segments,
          ),
    ],
  );
}

TimingPathMapping _map(RtlRegisterResolver resolver, TimingPath path) {
  try {
    return resolver.resolvePath(path);
  } on FlowReadException {
    return TimingPathMapping(
      startpoint: RtlMapping.unmapped,
      endpoint: RtlMapping.unmapped,
      segments: <RtlMapping>[
        for (final _ in path.segments) RtlMapping.unmapped,
      ],
    );
  }
}

/// The names a run directory's JSON files have that are never the
/// synthesised netlist: nextpnr's `--report`, and its `--write` (the placed
/// netlist, read for the spans).
const Set<String> _kNotSynthesisedNames = <String>{'report.json', 'post.json'};

/// A netlist read for mapping: where it is and the registers in it.
typedef _Netlist = ({String path, RtlRegisterSet registers});

/// The resolver a nextpnr run in [root] maps its paths through: the
/// registers of its synthesised netlist (the order [readFlowWorstPaths]
/// names) with the spans of its placed one. Null when the run holds no
/// netlist that reads, or when its placed netlist's source index fails to
/// read. The Flow Runs panel, the JSON export's worst paths and the SARIF
/// export all map through this one function.
Future<RtlRegisterResolver?> flowRunResolver(
  String root, {
  String? netlist,
  FlowInputLimits limits = FlowInputLimits.defaults,
}) async {
  final containment = FlowContainment(<String>[root]);
  String? contained(String name) {
    final path = p.join(root, name);
    if (!File(path).existsSync()) return null;
    try {
      return containment.require(path);
    } on FlowContainmentException {
      return null;
    }
  }

  Future<_Netlist?> read(String? path) async {
    if (path == null) return null;
    try {
      return (
        path: path,
        registers: await RtlRegisterSet.read(path, limits: limits),
      );
    } on FlowReadException {
      return null;
    } on FileSystemException {
      return null;
    }
  }

  // The order: the entry's own `netlist`, then `synth.json` (what SimCrux's
  // own runs write), then the one Yosys netlist the directory holds.
  final hinted =
      netlist == null || FlowEntry.netlistPathProblem(netlist) != null
      ? null
      : contained(netlist);
  final found =
      await read(hinted) ??
      await read(contained('synth.json')) ??
      await _soleNetlist(root, contained, read);
  if (found == null) return null;
  try {
    final placed = contained('post.json') ?? found.path;
    final index = await NetlistSrcIndex.read(placed, limits: limits);
    return RtlRegisterResolver(found.registers, index: index);
  } on FlowReadException {
    return null;
  } on FileSystemException {
    return null;
  }
}

/// The only `*.json` directly in [root] that reads as a Yosys netlist, or
/// null when there is none or there are several (which would be a guess).
Future<_Netlist?> _soleNetlist(
  String root,
  String? Function(String name) contained,
  Future<_Netlist?> Function(String? path) read,
) async {
  final names = <String>[];
  try {
    for (final entity in Directory(root).listSync(followLinks: false)) {
      if (entity is! File) continue;
      final name = p.basename(entity.path);
      if (!name.toLowerCase().endsWith('.json')) continue;
      if (_kNotSynthesisedNames.contains(name)) continue;
      names.add(name);
    }
  } on FileSystemException {
    return null;
  }
  names.sort();
  _Netlist? sole;
  for (final name in names) {
    final netlist = await read(contained(name));
    if (netlist == null) continue;
    if (sole != null) return null;
    sole = netlist;
  }
  return sole;
}

/// The tail of one log: at most a few hundred lines from its end.
@immutable
class FlowLogTail {
  /// Creates the tail.
  FlowLogTail({
    required this.path,
    List<String> lines = const <String>[],
    this.truncated = false,
  }) : lines = List<String>.unmodifiable(lines);

  /// The log file.
  final String path;

  /// The last lines, oldest first.
  final List<String> lines;

  /// Whether the log holds more than [lines].
  final bool truncated;
}

/// The log a step of [run] wrote: the largest `*.log` in its directory,
/// else its own `logPath`; for a run with no steps, the run's own
/// `pnr.log`. Null when there is none inside the run directory.
String? flowStepLogPath(FlowRun run, FlowStep? step) {
  final containment = FlowContainment(<String>[run.ref.root]);
  String? inside(String path) {
    try {
      return containment.require(path);
    } on FlowContainmentException {
      return null;
    }
  }

  if (step == null) {
    for (final name in const <String>['pnr.log', 'next.log', 'flow.log']) {
      final path = p.join(run.ref.root, name);
      if (File(path).existsSync()) return inside(path);
    }
    return null;
  }
  // The largest log is the tool's own; a LibreLane step also keeps small
  // helper logs beside it. The step's recorded log stands in when its
  // directory lists none. A step directory is relative to the run root.
  final dir = p.isAbsolute(step.dir)
      ? step.dir
      : p.join(run.ref.root, step.dir);
  File? largest;
  var size = -1;
  try {
    for (final entity in Directory(dir).listSync(followLinks: false)) {
      if (entity is! File || !entity.path.endsWith('.log')) continue;
      final length = entity.lengthSync();
      if (length > size) {
        size = length;
        largest = entity;
      }
    }
  } on FileSystemException {
    largest = null;
  }
  if (largest != null) return inside(largest.path);
  final own = step.logPath;
  if (own != null) {
    final path = p.isAbsolute(own) ? own : p.join(run.ref.root, own);
    if (File(path).existsSync()) return inside(path);
  }
  return null;
}

/// Reads the last [maxBytes] of the log at [path], at most [maxLines] lines.
///
/// Bounded: only the tail is read, never the whole file.
Future<FlowLogTail> readFlowLogTail(
  String path, {
  int maxBytes = 64 * 1024,
  int maxLines = 200,
}) async {
  final file = File(path);
  final RandomAccessFile raf;
  try {
    raf = await file.open();
  } on FileSystemException {
    return FlowLogTail(path: path);
  }
  try {
    final length = await raf.length();
    final start = length > maxBytes ? length - maxBytes : 0;
    await raf.setPosition(start);
    final bytes = await raf.read(length - start);
    final text = utf8.decode(bytes, allowMalformed: true);
    var lines = text.split('\n');
    // A tail that starts mid-file starts mid-line; drop the fragment.
    if (start > 0 && lines.isNotEmpty) lines = lines.sublist(1);
    if (lines.isNotEmpty && lines.last.isEmpty) {
      lines = lines.sublist(0, lines.length - 1);
    }
    final cut = lines.length > maxLines;
    if (cut) lines = lines.sublist(lines.length - maxLines);
    return FlowLogTail(
      path: path,
      lines: <String>[for (final l in lines) l.replaceAll('\r', '')],
      truncated: cut || start > 0,
    );
  } on FileSystemException {
    return FlowLogTail(path: path);
  } finally {
    await raf.close();
  }
}
