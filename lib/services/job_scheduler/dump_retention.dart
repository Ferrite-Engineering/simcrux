// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';
import 'dart:isolate';

import 'package:path/path.dart' as p;

/// Retention policy for per-test working directories and the waveform
/// dumps (`*.vcd` / `*.fst` / `*.ghw`) they contain.
///
/// The scheduler retains the working directory of every *failing* test so
/// the user can inspect logs and reproduce the run; across months of
/// nightly regressions that retained set — and especially the waveform
/// dumps inside it — grows without bound and fills the disk. This policy
/// caps it the same way the SQLite trend store's
/// `retention_policy_provider.dart` caps the database: keep the most
/// recent N failures and enforce a total-byte ceiling, pruning oldest
/// first.
///
/// **The cap is across runs**, which is the only reading under which the
/// paragraph above is true. [pruneRetainedDumpsAcrossRuns] ranks every
/// retained directory under `<runRoot>/runs/` together; a per-run cap
/// cannot bound growth, because N failures per run times unboundedly many
/// runs is unbounded. The scheduler applies it **per project**
/// ([kRunProjectMarker]): every project on the machine shares the scratch
/// folder, and one project's run must not remove another's failures.
///
/// **The run that just finished is never pruned.** Its failure folders
/// hold the counterexamples and logs its results point at, so the
/// scheduler passes it as a protected run: its folders count toward the
/// cap but are never deleted, and only earlier runs' folders make room.
class DumpRetentionPolicy {
  /// Creates a [DumpRetentionPolicy].
  const DumpRetentionPolicy({
    this.keepLastNFailures,
    this.maxTotalBytes,
    this.onPruned,
  });

  /// [defaultPolicy] with its failure count replaced by [keepLastNFailures]
  /// when that is non-null, reporting removals to [onPruned].
  ///
  /// What `--ci --keep-failures <n>` runs under.
  factory DumpRetentionPolicy.withKeepCount(
    int? keepLastNFailures, {
    void Function(List<String> removedPaths)? onPruned,
  }) => DumpRetentionPolicy(
    keepLastNFailures: keepLastNFailures ?? defaultPolicy.keepLastNFailures,
    maxTotalBytes: defaultPolicy.maxTotalBytes,
    onPruned: onPruned,
  );

  /// The default: keep the 50 most recent failure directories and cap the
  /// retained set at 2 GiB. Generous enough for interactive debugging,
  /// bounded enough to never fill a CI disk.
  static const DumpRetentionPolicy defaultPolicy = DumpRetentionPolicy(
    keepLastNFailures: 50,
    maxTotalBytes: 2 * 1024 * 1024 * 1024,
  );

  /// An unbounded policy — retains everything (the historical behaviour).
  static const DumpRetentionPolicy unbounded = DumpRetentionPolicy();

  /// Maximum number of retained failure directories. Null = no count cap.
  ///
  /// Kept passing folders (`capture: always`, [kRetainedPassingMarker]) are
  /// bounded by the same count and byte ceiling but rank behind every
  /// failure, so they only ever use slots no failure needs.
  final int? keepLastNFailures;

  /// Maximum total bytes across all retained directories. Null = no byte
  /// cap. When exceeded, oldest directories are pruned until under it.
  final int? maxTotalBytes;

  /// Called with the absolute path of every directory a prune removed,
  /// once per prune that removed at least one. Null = say nothing.
  ///
  /// The `--ci` runner sets this to list the removals on stderr, so a
  /// folder never disappears without a line in the job log.
  final void Function(List<String> removedPaths)? onPruned;

  /// Whether this policy prunes anything at all.
  bool get isUnbounded => keepLastNFailures == null && maxTotalBytes == null;
}

/// Marker filename that pins a retained directory against pruning.
///
/// Drop an empty `.simcrux-keep` file into a per-test working directory
/// (or into a `<runRoot>/runs/<runId>` directory, which pins every test
/// dir under it) and retention will never delete it — the escape hatch
/// for "I am still bisecting this failure, do not let tonight's
/// regression garbage-collect it". Pinned directories still count
/// toward the byte total, so a user who pins more than the ceiling
/// simply gets no pruning rather than a silently-violated policy.
const String kRetentionKeepMarker = '.simcrux-keep';

/// Marker file in a per-test working directory kept for a test that
/// **passed**: under `waveform.capture: always` a passing test keeps its
/// folder (its logs, and its dump when it wrote one) exactly as a failing
/// test does.
///
/// Retention ranks a marked folder behind every failing one: failing folders
/// claim the count and the byte ceiling first, then kept passing folders take
/// what is left, newest first. So a passing folder never takes a failing
/// folder's slot, and `--keep-failures <n>` still keeps the newest `n`
/// failures however many passing tests a project runs. A folder without the
/// marker (every failing test's, and passing folders an older SimCrux kept)
/// ranks as a failure. A passing folder of the run that just finished is
/// never removed, like the rest of that run.
const String kRetainedPassingMarker = '.simcrux-passed';

/// Writes [kRetainedPassingMarker] into [testDir]. Best-effort: a folder
/// whose marker could not be written ranks as a failure, which only ever
/// keeps more.
void markRetainedPassing(Directory testDir) {
  try {
    File(p.join(testDir.path, kRetainedPassingMarker)).writeAsStringSync('');
  } on FileSystemException {
    // See above.
  }
}

/// File in a `<runRoot>/runs/<runId>` directory naming the project the run
/// belongs to: the absolute path of its project file ([projectKeyFor]).
///
/// The scratch `runs/` folder is shared by every project on the machine. A
/// prune given a project key ranks and removes only that project's runs, so
/// one project's run never removes another project's kept failures, nor a
/// second checkout's. A run directory without the file (written by an older
/// SimCrux) belongs to no project and a project's prune leaves it alone.
const String kRunProjectMarker = '.simcrux-owner';

/// The key [kRunProjectMarker] holds for the project whose file is
/// [projectFilePath]: its absolute, normalised path.
String projectKeyFor(String projectFilePath) =>
    p.normalize(p.absolute(projectFilePath));

/// Writes [kRunProjectMarker] into [runDir] once. Best-effort: a run whose
/// marker could not be written is simply never pruned by a project's prune.
void markRunProject(Directory runDir, String projectKey) {
  final marker = File(p.join(runDir.path, kRunProjectMarker));
  try {
    if (marker.existsSync()) return;
    marker.writeAsStringSync(projectKey);
  } on FileSystemException {
    // See above.
  }
}

/// The project key [runDir]'s marker names, or null without one.
String? _runProjectOf(Directory runDir) {
  try {
    return File(p.join(runDir.path, kRunProjectMarker)).readAsStringSync();
  } on FileSystemException {
    return null;
  }
}

/// Runs [pruneRetainedDumpsAcrossRuns] on a short-lived background isolate
/// via [Isolate.run] and returns the number of directories deleted. This is
/// the production entry point: the scheduler calls it at run completion,
/// and so does the waveform archive.
///
/// The walk stats every retained file under *every* run directory and
/// deletes recursively, which on a large run tree with waveform dumps is
/// seconds of blocking filesystem work — far too much for the UI isolate.
/// Only plain sendables (the path string, the policy's two ints and the
/// excluded and protected run ids) cross the isolate boundary; the
/// policy's [DumpRetentionPolicy.onPruned] callback stays here and is
/// called with the removed paths once the walk returns.
Future<int> pruneRetainedDumpsAcrossRunsAsync(
  Directory runsRoot,
  DumpRetentionPolicy policy, {
  Set<String> excludeRunIds = const <String>{},
  Set<String> protectRunIds = const <String>{},
  String? projectKey,
}) async {
  if (policy.isUnbounded) return 0;
  final path = runsRoot.path;
  final keepLastNFailures = policy.keepLastNFailures;
  final maxTotalBytes = policy.maxTotalBytes;
  // Copy to plain sets so only sendables cross the isolate boundary.
  final excluded = Set<String>.of(excludeRunIds);
  final protected = Set<String>.of(protectRunIds);
  final removed = await Isolate.run(
    () => _pruneAcrossRuns(
      Directory(path),
      DumpRetentionPolicy(
        keepLastNFailures: keepLastNFailures,
        maxTotalBytes: maxTotalBytes,
      ),
      excludeRunIds: excluded,
      protectRunIds: protected,
      projectKey: projectKey,
    ),
    debugName: 'simcrux-dump-retention-all-runs',
  );
  if (removed.isNotEmpty) policy.onPruned?.call(removed);
  return removed.length;
}

/// Prunes retained per-test working directories across **every** run
/// under [runsRoot] (the `<runRoot>/runs/` directory), applying
/// [policy] to their union. Returns the number of directories deleted.
///
/// Pruning must span every run for [DumpRetentionPolicy]'s cap to
/// hold: applied per-run, "keep the 50 most recent failures under
/// 2 GiB" means 50 failures *per run* times every run ever executed,
/// which grows without bound across months of nightly regressions.
///
/// Ranking is global and newest-first by directory mtime, so the
/// surviving set is genuinely "the N most recent failures overall".
/// Directories pinned with [kRetentionKeepMarker] always survive.
/// A run directory left empty by pruning is removed too, so
/// `<runRoot>/runs/` does not accumulate thousands of empty shells.
///
/// [excludeRunIds] names run directories (by their `<runId>` basename)
/// that are still in-flight — another tab's live run. They are skipped
/// entirely: neither ranked (so the byte ceiling can never delete a
/// live run's work dir out from under the running simulator) nor swept
/// as empty. The caller passes every in-flight run except the one whose
/// completion triggered this prune.
///
/// [protectRunIds] names run directories that are ranked but never
/// deleted: the run whose completion triggered this prune. Its folders
/// are charged against the cap exactly like pinned ones, so they claim
/// their slots first and the cap is enforced on earlier runs only. A
/// run with more failures than the cap therefore keeps every one of
/// them, and every earlier run's folders are removed.
///
/// The directory walks are per-directory exception-tolerant: when two
/// tabs prune the same tree near-simultaneously a directory can vanish
/// mid-walk, and a thrown [FileSystemException] must not abort the whole
/// prune (which, awaited unguarded at run completion, would wedge the
/// run in "running" forever). A vanished directory is treated as empty
/// and skipped.
///
/// [projectKey], when set, narrows everything above to the runs whose
/// [kRunProjectMarker] names that project: the cap is per project, and no
/// other project's run directory is ranked, pruned or swept.
int pruneRetainedDumpsAcrossRuns(
  Directory runsRoot,
  DumpRetentionPolicy policy, {
  Set<String> excludeRunIds = const <String>{},
  Set<String> protectRunIds = const <String>{},
  String? projectKey,
}) {
  final removed = _pruneAcrossRuns(
    runsRoot,
    policy,
    excludeRunIds: excludeRunIds,
    protectRunIds: protectRunIds,
    projectKey: projectKey,
  );
  if (removed.isNotEmpty) policy.onPruned?.call(removed);
  return removed.length;
}

/// [pruneRetainedDumpsAcrossRuns] without the callback: returns the
/// absolute paths of the directories it deleted. Runs on the prune
/// isolate, so it must not touch [DumpRetentionPolicy.onPruned].
List<String> _pruneAcrossRuns(
  Directory runsRoot,
  DumpRetentionPolicy policy, {
  required Set<String> excludeRunIds,
  required Set<String> protectRunIds,
  String? projectKey,
}) {
  if (policy.isUnbounded || !runsRoot.existsSync()) return const <String>[];
  final runDirs = _listDirsTolerant(runsRoot)
      .where((d) => !excludeRunIds.contains(p.basename(d.path)))
      .where((d) => projectKey == null || _runProjectOf(d) == projectKey)
      .toList();
  final candidates = <_DumpDir>[];
  for (final runDir in runDirs) {
    // A marker at the run level pins the whole run, and so does being the
    // run that just finished: its results point into these folders.
    final runPinned =
        protectRunIds.contains(p.basename(runDir.path)) ||
        File(p.join(runDir.path, kRetentionKeepMarker)).existsSync();
    for (final testDir in _listDirsTolerant(runDir)) {
      candidates.add(_describe(testDir, forcePinned: runPinned));
    }
  }
  final deleted = _applyPolicy(candidates, policy);
  // Sweep run directories that pruning emptied of test dirs; the project
  // marker alone does not keep one.
  for (final runDir in runDirs) {
    try {
      final remaining = runDir.listSync();
      if (remaining.isEmpty) {
        runDir.deleteSync();
      } else if (remaining.length == 1 &&
          remaining.single is File &&
          p.basename(remaining.single.path) == kRunProjectMarker) {
        runDir.deleteSync(recursive: true);
      }
    } on Object {
      // Best-effort: a locked or already-removed dir is skipped.
    }
  }
  return deleted;
}

/// Lists the immediate subdirectories of [dir], tolerating a
/// [FileSystemException] from a directory that vanished mid-walk
/// (concurrent prune over the same tree) by returning what was read so
/// far — or nothing when the listing itself threw.
List<Directory> _listDirsTolerant(Directory dir) {
  try {
    return dir.listSync().whereType<Directory>().toList();
  } on FileSystemException {
    return const <Directory>[];
  }
}

/// One retained directory with the two facts the policy ranks on, plus
/// whether the user pinned it with [kRetentionKeepMarker] and whether it is a
/// kept passing test's ([kRetainedPassingMarker]).
typedef _DumpDir = ({
  Directory dir,
  DateTime mtime,
  int bytes,
  bool pinned,
  bool passing,
});

_DumpDir _describe(Directory dir, {bool forcePinned = false}) {
  var newest = DateTime.fromMillisecondsSinceEpoch(0);
  var sawFile = false;
  var bytes = 0;
  var pinned = forcePinned;
  // Only the test folder's own marker counts: a file of that name deeper
  // down (something the simulator wrote) says nothing about the test.
  final passing = File(
    p.join(dir.path, kRetainedPassingMarker),
  ).existsSync();
  // One walk for mtime, size and the pin marker — the previous code
  // walked the tree twice per directory (_dirMtime then _dirBytes).
  //
  // Tolerate the directory vanishing mid-walk: a concurrent prune over
  // the same tree (two tabs finishing near-simultaneously) can delete it
  // between the enclosing listing and this recursive walk. A thrown
  // FileSystemException here would otherwise propagate out of the prune
  // and — awaited unguarded at run completion — wedge the run forever.
  List<FileSystemEntity> entities;
  try {
    entities = dir.listSync(recursive: true);
  } on FileSystemException {
    entities = const <FileSystemEntity>[];
  }
  for (final entity in entities) {
    if (entity is! File) continue;
    if (p.basename(entity.path) == kRetentionKeepMarker) pinned = true;
    try {
      bytes += entity.lengthSync();
    } on Object {
      // Ignore unreadable files in the size accounting.
    }
    try {
      final m = entity.statSync().modified;
      if (!sawFile || m.isAfter(newest)) newest = m;
      sawFile = true;
    } on Object {
      // Ignore unstatable files in the age accounting.
    }
  }
  return (
    dir: dir,
    // Fall back to the directory's own mtime only when it holds no files.
    // statSync on a vanished dir returns a notFound stat (epoch), never
    // throws, so a raced-away empty dir sorts oldest and is pruned first.
    mtime: sawFile ? newest : dir.statSync().modified,
    bytes: bytes,
    pinned: pinned,
    passing: passing,
  );
}

/// Ranks [candidates] newest-first and deletes those the policy does
/// not admit. Returns the absolute paths of the directories deleted.
///
/// The byte ceiling is enforced against a **running** total rather
/// than by re-folding the survivor list per candidate, which would be
/// O(n²) in the number of retained directories — on the cross-run set
/// (thousands of dirs across months of runs) that is the difference
/// between a linear walk and a quadratic one.
List<String> _applyPolicy(
  List<_DumpDir> candidates,
  DumpRetentionPolicy policy,
) {
  // Newest first.
  candidates.sort((a, b) => b.mtime.compareTo(a.mtime));

  final doomed = <Directory>[];
  var survivorCount = 0;
  var survivorBytes = 0;

  // Two tiers, failing folders first, so a kept passing folder
  // ([kRetainedPassingMarker]) never takes a failing folder's slot: every
  // failing folder is admitted (or pruned) before any passing one is
  // charged, and passing folders take only what the failures left.
  //
  // Within a tier, pinned directories are charged against the budget up
  // front, before any unpinned directory of that tier is admitted.
  // Charging them in mtime order instead would let unpinned dirs newer
  // than a pin claim slots the pin then exceeds — the cap would be
  // silently over-subscribed by exactly the number of pins. Accounting
  // first means a pinned set at or over the ceiling degrades to "prune
  // everything unpinned", and the ceiling still holds.
  for (final passingTier in const <bool>[false, true]) {
    for (final entry in candidates) {
      if (entry.passing != passingTier || !entry.pinned) continue;
      survivorCount++;
      survivorBytes += entry.bytes;
    }
    for (final entry in candidates) {
      if (entry.passing != passingTier) continue;
      if (entry.pinned) continue; // Already accounted for; always survives.
      final overCount =
          policy.keepLastNFailures != null &&
          survivorCount >= policy.keepLastNFailures!;
      final overBytes =
          policy.maxTotalBytes != null &&
          survivorBytes + entry.bytes > policy.maxTotalBytes!;
      if (overCount || overBytes) {
        doomed.add(entry.dir);
      } else {
        survivorCount++;
        survivorBytes += entry.bytes;
      }
    }
  }

  final deleted = <String>[];
  for (final dir in doomed) {
    try {
      dir.deleteSync(recursive: true);
      deleted.add(p.absolute(dir.path));
    } on Object {
      // Best-effort; a locked dir is skipped rather than failing the run.
    }
  }
  return deleted;
}

/// Convenience: the conventional `<runRoot>/runs` directory holding one
/// subdirectory per run. The unit [pruneRetainedDumpsAcrossRuns] caps.
Directory runsRootFor(String runRoot) => Directory(p.join(runRoot, 'runs'));
