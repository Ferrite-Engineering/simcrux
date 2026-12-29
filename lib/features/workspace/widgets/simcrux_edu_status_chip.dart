// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_license/crux_license.dart';
import 'package:crux_material/crux_material.dart';
import 'package:crux_status_bar/crux_status_bar.dart';
import 'package:simcrux/core/license/simcrux_license_badge_strings.dart';
import 'package:simcrux/features/settings/open_license_settings.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

/// SimCrux's mount of the cross-suite [CruxEduStatusChip]: the EDU chip,
/// `Non-commercial use` and the holder's address, in the status bar's
/// trailing slot after progress and the extension slot.
///
/// Supplies the edition chip's strings and the bar's own text style, and
/// opens Settings > License on a click through [openLicenseSettings], the
/// same door the license-expiry strip uses. The notice's label and tooltip
/// are the package's own, in the app's locale.
///
/// Mounted bare and unconditionally: the package chip pads itself when it
/// shows and takes no space at all when the license in force is not
/// educational (open core, Pro, Enterprise).
class SimCruxEduStatusChip extends StatelessWidget {
  /// Creates the status-bar EDU notice.
  const SimCruxEduStatusChip({super.key});

  @override
  Widget build(BuildContext context) => CruxEduStatusChip(
    badgeStrings: SimCruxLicenseBadgeStrings(L10N.of(context)),
    textStyle: CruxStatusBar.resolveTextStyle(context),
    onTap: () => openLicenseSettings(context),
  );
}
