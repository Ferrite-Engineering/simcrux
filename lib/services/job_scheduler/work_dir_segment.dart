// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_io/crux_io.dart';

/// The longest work folder name [workDirSegmentFor] returns, in characters.
///
/// Well under the 255-byte file-name limit of the file systems SimCrux runs
/// on (APFS, ext4, NTFS), which every character here, being ASCII, fits.
const int kMaxWorkDirSegmentLength = 120;

/// [testId] as the name of one folder: the test's work folder under
/// `runs/<runId>/`, and its entry in the waveform archive.
///
/// Every character outside `[A-Za-z0-9._+-]` becomes `_`, so no separator
/// survives, and a name of nothing but dots (or none) becomes underscores,
/// since `.` or `..` would name the run folder or its parent.
///
/// A test id carries its parameter values (`suite/test[RTL_DIR=/home/...]`),
/// so a long value would make a name the file system refuses, and every
/// test of the run would fail before it started. A name longer than
/// [kMaxWorkDirSegmentLength] keeps its first characters, then `-` and the
/// hash of the whole id ([workDirHashOf]), so two long ids that share a
/// prefix still get two folders.
String workDirSegmentFor(String testId) {
  var segment = testId.replaceAll(RegExp('[^A-Za-z0-9._+-]'), '_');
  if (segment.replaceAll('.', '').isEmpty) {
    segment = segment.isEmpty ? '_' : '_' * segment.length;
  }
  if (segment.length <= kMaxWorkDirSegmentLength) return segment;
  // The id as a field, which is hashed exactly as given (the text part would
  // be white-space normalised).
  final hash = workDirHashOf(testId);
  final keep = kMaxWorkDirSegmentLength - hash.length - 1;
  return '${segment.substring(0, keep)}-$hash';
}

/// The 16-hex-digit `crux-fnv1a64` hash a shortened [workDirSegmentFor] name
/// ends in.
String workDirHashOf(String testId) =>
    CruxSignature.compute(<String>[testId], '');
