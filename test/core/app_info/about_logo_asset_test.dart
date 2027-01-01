// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/app_info/about_providers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // crux-shared#102: the About banner showed an empty box where the Ferrite
  // logo belongs, because its errorBuilder hides a failed load. Load the
  // path the banner is given straight from the asset bundle instead.
  test('the About banner logo loads from the asset bundle', () async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final path = container.read(aboutBrandingProvider).squareLogoAssetPath;

    final data = await rootBundle.load(path);

    expect(data.lengthInBytes, greaterThan(0), reason: path);
  });
}
