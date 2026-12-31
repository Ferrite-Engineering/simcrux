// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';
import 'package:flutter_test/flutter_test.dart';

/// The [CruxButton] labelled [label]. A button draws its label as one text
/// run with the glyph inline before it, so `find.text(label)` does not match
/// an icon button.
Finder findCruxButton(String label) => find.byWidgetPredicate(
  (widget) => widget is CruxButton && widget.label == label,
  description: 'CruxButton "$label"',
);

/// The [CruxChip] labelled [label], of any kind.
Finder findCruxChip(String label) => find.byWidgetPredicate(
  (widget) => widget is CruxChip && widget.label == label,
  description: 'CruxChip "$label"',
);

/// The [CruxIconButton] whose tooltip is [tooltip].
Finder findCruxIconButton(String tooltip) => find.byWidgetPredicate(
  (widget) => widget is CruxIconButton && widget.tooltip == tooltip,
  description: 'CruxIconButton "$tooltip"',
);

/// The [CruxIconButton] showing [icon].
Finder findCruxIconButtonWithIcon(IconData icon) => find.byWidgetPredicate(
  (widget) =>
      widget is CruxIconButton &&
      widget.icon is Icon &&
      (widget.icon as Icon).icon == icon,
  description: 'CruxIconButton with $icon',
);
