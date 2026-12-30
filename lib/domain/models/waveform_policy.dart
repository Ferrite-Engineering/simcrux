// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:meta/meta.dart';
import 'package:simcrux/domain/enums/waveform_capture_policy.dart';
import 'package:simcrux/domain/enums/waveform_format.dart';

/// Per-test (or per-suite, inherited) waveform-capture configuration.
///
/// Maps directly to the `waveform:` section in `simcrux.yaml`.
@immutable
class WaveformPolicy {
  /// Creates a [WaveformPolicy].
  const WaveformPolicy({
    this.capture = WaveformCapturePolicy.onFailure,
    this.format = WaveformFormat.fst,
    this.formatIsExplicit = false,
  });

  /// When to capture the waveform.
  final WaveformCapturePolicy capture;

  /// The dump format to request from the simulator.
  final WaveformFormat format;

  /// True when the project chose [format] itself (a `format:` key in the
  /// `waveform:` section), false when it is the default.
  ///
  /// A driver that cannot build the requested format may fall back to
  /// another one only when the format is the default; a format the user
  /// wrote is never changed silently, so it fails with a message instead.
  final bool formatIsExplicit;

  /// Returns a copy with the given fields replaced.
  WaveformPolicy copyWith({
    WaveformCapturePolicy? capture,
    WaveformFormat? format,
    bool? formatIsExplicit,
  }) {
    return WaveformPolicy(
      capture: capture ?? this.capture,
      format: format ?? this.format,
      formatIsExplicit: formatIsExplicit ?? this.formatIsExplicit,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is WaveformPolicy &&
        other.capture == capture &&
        other.format == format &&
        other.formatIsExplicit == formatIsExplicit;
  }

  @override
  int get hashCode => Object.hash(capture, format, formatIsExplicit);
}
