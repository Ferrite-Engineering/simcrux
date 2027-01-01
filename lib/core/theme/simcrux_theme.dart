// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_material/crux_material.dart';
import 'package:crux_theme/crux_theme.dart';
import 'package:simcrux/core/theme/simcrux_colors.dart';

/// Builders for the SimCrux themes: the brand seed and canvas colours over
/// `cruxThemeForDevice` (Crux Desktop on macOS, Windows, Linux and web; plain
/// Material 3 on iOS and Android).
///
/// Both light and dark themes are derived from a single brand seed
/// ([SimcruxColors.brandSeed], a muted indigo). Dark is the default —
/// engineers stare at regression dashboards for hours, and dark chrome
/// is the engineering-tool convention. Mirrors the NetCrux and WaveCrux
/// theme builders.
abstract final class SimcruxTheme {
  /// Light Material 3 theme.
  static ThemeData light() => _build(Brightness.light);

  /// Dark Material 3 theme — the SimCrux default.
  static ThemeData dark() => _build(Brightness.dark);

  /// High-contrast light theme, used when the platform reports the
  /// high-contrast accessibility setting is on. Wired into
  /// [MaterialApp.highContrastTheme]; mirrors WaveCrux's accessibility
  /// parity.
  static ThemeData highContrastLight() =>
      _build(Brightness.light, highContrast: true);

  /// High-contrast dark theme, used when the platform reports the
  /// high-contrast accessibility setting is on. Wired into
  /// [MaterialApp.highContrastDarkTheme].
  static ThemeData highContrastDark() =>
      _build(Brightness.dark, highContrast: true);

  static ThemeData _build(Brightness brightness, {bool highContrast = false}) {
    // High contrast is the suite's one high-contrast scheme for the brand
    // seed: Material 3's maximum-contrast scheme with fully opaque borders.
    final colorScheme = highContrast
        ? cruxHighContrastColorScheme(
            seedColor: SimcruxColors.brandSeed,
            brightness: brightness,
          )
        : ColorScheme.fromSeed(
            seedColor: SimcruxColors.brandSeed,
            brightness: brightness,
          );
    final canvas = brightness == Brightness.dark
        ? SimcruxColors.darkCanvasBackground
        : SimcruxColors.lightCanvasBackground;
    // Desktop hosts get the Crux Desktop component themes over the brand
    // scheme; iOS and Android keep the plain Material 3 theme below.
    final base = cruxThemeForDevice(
      colorScheme: colorScheme,
      highContrast: highContrast,
      mobile: () => ThemeData(
        useMaterial3: true,
        brightness: brightness,
        colorScheme: colorScheme,
        visualDensity: VisualDensity.adaptivePlatformDensity,
      ),
    );
    return base.copyWith(scaffoldBackgroundColor: canvas);
  }
}
