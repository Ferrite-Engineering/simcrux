// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'package:crux_ide_layout/crux_ide_layout.dart';
import 'package:crux_material/crux_material.dart';

/// An inspector action button: a [CruxButton] whose label is one line,
/// ellipsized when the inspector is too narrow for it, with the whole label
/// as a tooltip then.
///
/// A button label that wraps onto a second line makes the button taller than
/// its neighbours and reads as broken; a tooltip only appears when the text
/// is cut, so a roomy panel shows no hover noise.
class InspectorActionButton extends StatelessWidget {
  /// Creates a button showing [label] with [icon] before it.
  const InspectorActionButton({
    required this.label,
    required this.icon,
    required this.onPressed,
    super.key,
  });

  /// The localized label.
  final String label;

  /// The glyph before the label.
  final IconData icon;

  /// Called on a click; null disables the button.
  final VoidCallback? onPressed;

  /// The side padding of a [CruxButton] label and the room its icon takes
  /// (the 16 px glyph and a 6 px gap), as `CruxButton` lays them out.
  static const double _padding = 12;
  static const double _iconRoom = 22;

  @override
  Widget build(BuildContext context) {
    final button = CruxButton(label: label, icon: icon, onPressed: onPressed);
    return LayoutBuilder(
      builder: (context, constraints) {
        final painter = TextPainter(
          text: TextSpan(
            text: label,
            style: CruxControlStyle.of(context).button,
          ),
          maxLines: 1,
          textDirection: Directionality.of(context),
          textScaler: MediaQuery.textScalerOf(context),
        )..layout();
        final cut =
            painter.width + 2 * _padding + _iconRoom > constraints.maxWidth;
        painter.dispose();
        return cut ? Tooltip(message: label, child: button) : button;
      },
    );
  }
}
