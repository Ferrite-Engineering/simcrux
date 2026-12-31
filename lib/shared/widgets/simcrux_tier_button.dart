// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_license/crux_license.dart';
import 'package:crux_material/crux_material.dart';
import 'package:simcrux/shared/widgets/simcrux_feature_tier_badge.dart';

/// A [CruxButton] for a feature that needs [requiredTier], with the tier
/// badge after it.
///
/// A [CruxButton] label is text only, so the badge that used to sit inside
/// the label of a Material button sits beside the button here. The badge is
/// not part of the button's hit area or its accessible name.
class SimCruxTierButton extends StatelessWidget {
  /// Creates a button labelled [label] for a feature of [requiredTier].
  const SimCruxTierButton({
    required this.label,
    required this.onPressed,
    required this.requiredTier,
    this.icon,
    this.variant = CruxButtonVariant.tertiary,
    this.dense = false,
    this.buttonKey,
    super.key,
  });

  /// The localized label.
  final String label;

  /// Called on a click; null disables the button.
  final VoidCallback? onPressed;

  /// The minimum tier the feature needs.
  final LicenseTier requiredTier;

  /// An optional glyph before the label.
  final IconData? icon;

  /// How the button reads.
  final CruxButtonVariant variant;

  /// Whether the button takes the dense height.
  final bool dense;

  /// The key of the button itself, as a test or a caller finds it.
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      CruxButton(
        key: buttonKey,
        label: label,
        icon: icon,
        variant: variant,
        dense: dense,
        onPressed: onPressed,
      ),
      const SizedBox(width: 6),
      SimCruxFeatureTierBadge(requiredTier: requiredTier),
    ],
  );
}
