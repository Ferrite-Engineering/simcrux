// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:math' as math;

import 'package:crux_material/crux_material.dart';

// The oracle for the high-contrast tests is WCAG 2.1, not the code under
// test: relative luminance L = 0.2126 R + 0.7152 G + 0.0722 B with each sRGB
// channel C (0..1) linearised as C / 12.92 when C <= 0.03928, else
// ((C + 0.055) / 1.055)^2.4; contrast ratio (L1 + 0.05) / (L2 + 0.05), L1 the
// lighter. Text needs 7:1 (success criterion 1.4.6), a component boundary
// 3:1 (1.4.11).

double _channel(double c) =>
    c <= 0.03928 ? c / 12.92 : math.pow((c + 0.055) / 1.055, 2.4).toDouble();

double _luminance(Color c) =>
    0.2126 * _channel(c.r) + 0.7152 * _channel(c.g) + 0.0722 * _channel(c.b);

/// The WCAG 2.1 contrast ratio of [a] and [b], both taken opaque.
double wcagContrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  return (math.max(la, lb) + 0.05) / (math.min(la, lb) + 0.05);
}

/// What the eye sees where [fill] (null for none, possibly translucent) is
/// painted over the opaque [base].
Color composite(Color? fill, Color base) =>
    fill == null ? base : Color.alphaBlend(fill, base);
