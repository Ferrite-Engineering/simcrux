// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:io';

import 'package:simcrux/domain/models/formal_toolchain_report.dart';
import 'package:simcrux/services/formal/formal_toolchain_probe.dart';

// How the live formal tests load the yosys-slang frontend. A Yosys with
// `read_slang` built in errors on `plugin -i slang`, so a script that starts
// with it cannot run there as committed. The live tests stage a copy without
// that line; the committed scripts (and the schemas captured from them) stay
// as they are, and a user's own .sby is never rewritten.

/// How [yosys] provides `read_slang`, asked the way the app asks (one code
/// path), or null when it does not.
Future<SlangSource?> slangSourceOf(String yosys) =>
    FormalToolchainProbe().probeSlang(yosys);

/// [sby] without its `plugin -i slang` command lines: a bare line, or one
/// scoped to a task (`slang_bmc: plugin -i slang`). Every other line,
/// including other `plugin` uses, stays byte for byte.
String withoutSlangPluginLine(String sby) {
  final lines = sby.split('\n');
  return lines.where((l) => !_pluginLine.hasMatch(l)).join('\n');
}

final RegExp _pluginLine = RegExp(r'^\s*(\w+:\s*)?plugin -i slang\s*$');

/// The script text to run under a Yosys that provides slang as [source]:
/// unchanged for a plugin, without the plugin line when built in.
String stagedSby(String sby, SlangSource? source) =>
    source == SlangSource.builtIn ? withoutSlangPluginLine(sby) : sby;

/// Rewrites the `.sby` files directly inside [dir] for [source]. Only ever
/// pass a scratch copy.
void stageSbyFilesIn(Directory dir, SlangSource? source) {
  if (source != SlangSource.builtIn) return;
  for (final f in dir.listSync().whereType<File>()) {
    if (!f.path.endsWith('.sby')) continue;
    f.writeAsStringSync(stagedSby(f.readAsStringSync(), source));
  }
}
