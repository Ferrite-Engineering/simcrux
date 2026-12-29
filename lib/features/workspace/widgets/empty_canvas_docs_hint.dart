// Copyright 2026 Ferrite Engineering LLC
// SPDX-License-Identifier: Apache-2.0

import 'dart:async';

import 'package:crux_material/crux_material.dart';
import 'package:flutter/gestures.dart';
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
/// localized while linking only the URL. A translation that drops the literal
/// falls back to plain (non-linked) text.
class EmptyCanvasDocsHint extends StatefulWidget {
  /// Creates the docs hint.
  const EmptyCanvasDocsHint({this.onTap, super.key});

  /// Test seam: when non-null, replaces opening the URL so widget tests do
  /// not hit a platform channel.
  @visibleForTesting
  final VoidCallback? onTap;

  /// The clickable domain, verbatim in every translation of
  /// `emptyCanvasDocsHint`.
  static const String linkText = 'docs.simcrux.app';

  @override
  State<EmptyCanvasDocsHint> createState() => _EmptyCanvasDocsHintState();
}

class _EmptyCanvasDocsHintState extends State<EmptyCanvasDocsHint> {
  late final TapGestureRecognizer _recognizer;

  @override
  void initState() {
    super.initState();
    _recognizer = TapGestureRecognizer()
      ..onTap =
          widget.onTap ??
          () => unawaited(simcruxLaunchUrl(Uri.parse(HelpUrls.docs)));
  }

  @override
  void dispose() {
    _recognizer.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final hint = L10N.of(context).emptyCanvasDocsHint;
    final colorScheme = Theme.of(context).colorScheme;
    final baseStyle = TextStyle(
      fontSize: 12,
      color: colorScheme.onSurfaceVariant,
    );

    const linkText = EmptyCanvasDocsHint.linkText;
    final index = hint.indexOf(linkText);
    if (index < 0) {
      return Text(hint, textAlign: TextAlign.center, style: baseStyle);
    }

    final before = hint.substring(0, index);
    final after = hint.substring(index + linkText.length);

    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: [
          if (before.isNotEmpty) TextSpan(text: before),
          TextSpan(
            text: linkText,
            style: TextStyle(
              color: colorScheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: colorScheme.primary,
            ),
            recognizer: _recognizer,
          ),
          if (after.isNotEmpty) TextSpan(text: after),
        ],
      ),
      textAlign: TextAlign.center,
    );
  }
}
