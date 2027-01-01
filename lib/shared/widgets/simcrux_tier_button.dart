// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_license/crux_license.dart';
import 'package:crux_material/crux_material.dart';
import 'package:simcrux/core/license/simcrux_license_badge_strings.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';
import 'package:simcrux/shared/widgets/simcrux_feature_tier_badge.dart';

/// A [CruxButton] for a feature that needs [requiredTier], with the tier
/// badge after it.
///
/// A [CruxButton] label is text only, so the badge that used to sit inside
/// the label of a Material button sits beside the button here. The badge is
/// not part of the button's hit area. Its screen-reader phrase ("Pro tier
/// feature") is part of the button's accessible name, as it was when the badge
/// sat inside the Material button, and the badge itself is excluded from the
/// semantics tree so the phrase is announced once.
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

  /// The badge's screen-reader phrase for [requiredTier], or null where the
  /// badge renders nothing (open core, edu).
  String? _tierPhrase(BuildContext context) {
    final strings = SimCruxLicenseBadgeStrings(L10N.of(context));
    return switch (requiredTier) {
      LicenseTier.pro => strings.tierBadgeProSemantic,
      LicenseTier.enterprise => strings.tierBadgeEnterpriseSemantic,
      LicenseTier.openCore || LicenseTier.edu => null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final phrase = _tierPhrase(context);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CruxButton(
          key: buttonKey,
          label: label,
          semanticLabel: phrase == null ? null : '$label, $phrase',
          icon: icon,
          variant: variant,
          dense: dense,
          onPressed: onPressed,
        ),
        const SizedBox(width: 6),
        ExcludeSemantics(
          child: SimCruxFeatureTierBadge(requiredTier: requiredTier),
        ),
      ],
    );
  }
}
