// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simcrux/services/import/import_yaml.dart';

// The `# Source:` header of a generated simcrux.yaml (simcrux#107): relative
// inside the output directory, the bare file name outside, never absolute.

void main() {
  final posix = p.Context(style: p.Style.posix);
  final windows = p.Context(style: p.Style.windows);

  test('inside the output directory: relative, posix separators', () {
    expect(
      importSourceLabel(
        '/home/a/proj/formal/check.sby',
        '/home/a/proj',
        context: posix,
      ),
      'formal/check.sby',
    );
  });

  test('outside the output directory: the file name only', () {
    expect(
      importSourceLabel(
        '/home/a/jobs/check.sby',
        '/home/a/proj',
        context: posix,
      ),
      'check.sby',
    );
  });

  test('the output directory itself is a dot', () {
    expect(
      importSourceLabel('/home/a/proj', '/home/a/proj', context: posix),
      '.',
    );
  });

  test('a Windows path inside: relative with forward slashes', () {
    expect(
      importSourceLabel(
        r'C:\Users\a\proj\formal\check.sby',
        r'C:\Users\a\proj',
        context: windows,
      ),
      'formal/check.sby',
    );
  });

  test('a Windows path outside: the file name, no drive or user', () {
    expect(
      importSourceLabel(
        r'D:\work\check.sby',
        r'C:\Users\a\proj',
        context: windows,
      ),
      'check.sby',
    );
  });

  group('importJobFileSpelling', () {
    test('inside: relative', () {
      expect(
        importJobFileSpelling(
          '/home/a/proj/formal/check.sby',
          '/home/a/proj',
          context: posix,
        ),
        'formal/check.sby',
      );
    });

    test('outside: ../ steps, no machine path', () {
      expect(
        importJobFileSpelling(
          '/home/a/jobs/check.sby',
          '/home/a/proj',
          context: posix,
        ),
        '../jobs/check.sby',
      );
    });

    test('a Windows path outside on the same drive: ../ with slashes', () {
      expect(
        importJobFileSpelling(
          r'C:\Users\a\jobs\check.sby',
          r'C:\Users\a\proj',
          context: windows,
        ),
        '../jobs/check.sby',
      );
    });

    test('another Windows drive has no relative spelling: absolute', () {
      expect(
        importJobFileSpelling(
          r'D:\work\check.sby',
          r'C:\Users\a\proj',
          context: windows,
        ),
        r'D:\work\check.sby',
      );
    });
  });
}
