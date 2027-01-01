// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/domain/models/formal_toolchain_report.dart';

import '../../support/yosys_slang_staging.dart';

void main() {
  const script =
      '[tasks]\nbmc\nslang_bmc\n\n[script]\n'
      'read_verilog -formal a.v\n'
      'slang_bmc: plugin -i slang\n'
      'slang_bmc: read_slang a.sv --top m\n'
      'prep -top m\n';

  test('drops the task-scoped plugin line and nothing else', () {
    expect(
      withoutSlangPluginLine(script),
      '[tasks]\nbmc\nslang_bmc\n\n[script]\n'
      'read_verilog -formal a.v\n'
      'slang_bmc: read_slang a.sv --top m\n'
      'prep -top m\n',
    );
  });

  test('drops a bare plugin line, indented or with trailing space', () {
    expect(
      withoutSlangPluginLine('a\n  plugin -i slang  \nb\nplugin -i slang\n'),
      'a\nb\n',
    );
  });

  test('keeps other plugins and a plugin line that is not the whole '
      'command', () {
    const other = 'plugin -i other\nplugin -i slang; read_slang x.sv\n';
    expect(withoutSlangPluginLine(other), other);
  });

  test('stages only for a built-in frontend', () {
    expect(stagedSby(script, SlangSource.plugin), script);
    expect(stagedSby(script, null), script);
    expect(
      stagedSby(script, SlangSource.builtIn),
      withoutSlangPluginLine(script),
    );
  });
}
