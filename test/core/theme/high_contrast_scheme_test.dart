// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:crux_material/crux_material.dart';
import 'package:crux_theme/crux_theme.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simcrux/core/theme/simcrux_colors.dart';
import 'package:simcrux/core/theme/simcrux_theme.dart';

// The oracle is WCAG 2.1, not the code under test: relative luminance
// L = 0.2126 R + 0.7152 G + 0.0722 B with each sRGB channel C (0..1)
// linearised as C / 12.92 when C <= 0.03928, else ((C + 0.055) / 1.055)^2.4;
// contrast ratio (L1 + 0.05) / (L2 + 0.05), L1 the lighter. Text needs 7:1
// (success criterion 1.4.6), a component boundary 3:1 (1.4.11).
double _channel(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// SimCrux's high-contrast scheme before the shared builder: Material's
/// maximum-contrast scheme for the brand seed.
ColorScheme _maxContrastBuild(Brightness b) => ColorScheme.fromSeed(
  seedColor: SimcruxColors.brandSeed,
  brightness: b,
  contrastLevel: 1,
);

/// The other build the products used: the standard seed scheme with opaque
/// borders.
ColorScheme _explicitBorderBuild(Brightness b) {
  final dark = b == Brightness.dark;
  return ColorScheme.fromSeed(
    seedColor: SimcruxColors.brandSeed,
    brightness: b,
  ).copyWith(
    outline: dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000),
    outlineVariant: dark ? const Color(0xFFCCCCCC) : const Color(0xFF333333),
  );
}

ThemeData _highContrast(Brightness b) => b == Brightness.dark
    ? SimcruxTheme.highContrastDark()
    : SimcruxTheme.highContrastLight();

void main() {
  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    for (final brightness in Brightness.values) {
      group('SimCrux high contrast, ${brightness.name}, ${platform.name}', () {
        setUp(() => debugDefaultTargetPlatformOverride = platform);
        tearDown(() => debugDefaultTargetPlatformOverride = null);

        final before = [
          _maxContrastBuild(brightness),
          _explicitBorderBuild(brightness),
        ];

        void atLeast(
          String what,
          double level,
          (Color, Color) Function(ColorScheme) pair,
        ) {
          final (fg, bg) = pair(_highContrast(brightness).colorScheme);
          final ratio = _contrast(fg, bg);
          expect(ratio, greaterThanOrEqualTo(level), reason: what);
          for (final old in before) {
            final (ofg, obg) = pair(old);
            expect(
              ratio,
              greaterThanOrEqualTo(_contrast(ofg, obg)),
              reason: '$what against an earlier build',
            );
          }
        }

        test('is the shared high-contrast scheme for the brand seed', () {
          final scheme = _highContrast(brightness).colorScheme;
          final shared = cruxHighContrastColorScheme(
            seedColor: SimcruxColors.brandSeed,
            brightness: brightness,
          );
          expect(scheme.primary, shared.primary);
          expect(scheme.onSurface, shared.onSurface);
          expect(scheme.surface, shared.surface);
          expect(scheme.outline, shared.outline);
          expect(scheme.outlineVariant, shared.outlineVariant);
        });

        test('onSurface on surface: at least 7:1 and both earlier builds', () {
          atLeast('onSurface/surface', 7, (s) => (s.onSurface, s.surface));
        });

        test('primary and onPrimary: at least 7:1 and both earlier '
            'builds', () {
          atLeast('primary/onPrimary', 7, (s) => (s.primary, s.onPrimary));
        });

        test('outline on surface: at least 3:1 and both earlier builds', () {
          atLeast('outline/surface', 3, (s) => (s.outline, s.surface));
        });

        test('outlineVariant on surface: at least 3:1 and both earlier '
            'builds', () {
          atLeast(
            'outlineVariant/surface',
            3,
            (s) => (s.outlineVariant, s.surface),
          );
        });

        test('keeps the SimCrux canvas', () {
          expect(
            _highContrast(brightness).scaffoldBackgroundColor,
            brightness == Brightness.dark
                ? SimcruxColors.darkCanvasBackground
                : SimcruxColors.lightCanvasBackground,
          );
        });
      });
    }
  }
}
