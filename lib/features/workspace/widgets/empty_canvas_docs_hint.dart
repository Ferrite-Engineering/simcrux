// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_material/crux_material.dart';
import 'package:simcrux/core/help_urls.dart';
import 'package:simcrux/core/simcrux_url_launcher.dart';
import 'package:simcrux/l10n/generated/app_localizations.dart';

/// The "Need help getting started? Visit docs.simcrux.app" hint on the empty-canvas
/// (welcome) screen, with the `docs.simcrux.app` portion rendered as a link that
/// opens [HelpUrls.docs] in the system browser. The same hint WaveCrux's
/// welcome screen carries.
///
/// The localized sentence is split around the bare domain literal rather than
/// an ICU placeholder: the domain is identical in every translation of
/// `emptyCanvasDocsHint`, so a substring split keeps the surrounding prose
/// localized while underlining only the URL. A translation that drops the
/// literal still renders and is still followable; it has nothing to underline.
///
/// **The whole line is the target, not just the domain.** A tappable
/// `TextSpan` inside a paragraph cannot take keyboard focus and has no
/// semantics node of its own, so a keyboard or screen-reader user could read
/// the line but never follow it. Wrapping the line in an [InkWell] makes it
/// one focusable node announced as a link, which Tab reaches and Enter or
/// Space activates: the pattern of the suite footer below it.
class EmptyCanvasDocsHint extends StatelessWidget {
  /// Creates the docs hint.
  const EmptyCanvasDocsHint({this.onTap, super.key});

  /// Test seam: when non-null, replaces opening the URL so widget tests do
  /// not hit a platform channel.
  @visibleForTesting
  final VoidCallback? onTap;

  /// The clickable domain, verbatim in every translation of
  /// `emptyCanvasDocsHint`.
  static const String linkText = 'docs.simcrux.app';

  /// Key carried by the focusable row, so a widget test can find and
  /// activate the line without depending on the localized sentence.
  static const Key rowKey = Key('empty_canvas_docs_hint');

  void _open() {
    final override = onTap;
    if (override != null) {
      override();
      return;
    }
    unawaited(simcruxLaunchUrl(Uri.parse(HelpUrls.docs)));
  }

  @override
  Widget build(BuildContext context) {
    final hint = L10N.of(context).emptyCanvasDocsHint;
    final colorScheme = Theme.of(context).colorScheme;
    final baseStyle = TextStyle(
      fontSize: 12,
      color: colorScheme.onSurfaceVariant,
    );
    final linkStyle = TextStyle(
      color: colorScheme.primary,
      decoration: TextDecoration.underline,
      decorationColor: colorScheme.primary,
    );

    final index = hint.indexOf(linkText);
    final spans = index < 0
        ? <InlineSpan>[TextSpan(text: hint, style: linkStyle)]
        : <InlineSpan>[
            if (index > 0) TextSpan(text: hint.substring(0, index)),
            TextSpan(text: linkText, style: linkStyle),
            if (index + linkText.length < hint.length)
              TextSpan(text: hint.substring(index + linkText.length)),
          ];

    // The `Semantics` sits inside the `Align`, wrapping the row rather than
    // the full-width band it is centred in, so a touch-explore tap elsewhere
    // on the welcome screen does not follow the link.
    return Align(
      child: Semantics(
        link: true,
        child: InkWell(
          key: rowKey,
          onTap: _open,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
            child: Text.rich(
              TextSpan(style: baseStyle, children: spans),
              textAlign: TextAlign.center,
            ),
          ),
        ),
      ),
    );
  }
}
