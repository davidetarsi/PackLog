import 'package:flutter/material.dart';

import 'tap_guard.dart';

/// Area toccabile di righe, card e campi che non sono bottoni: è l'unico modo
/// di scrivere un `InkWell` nell'app. Come i bottoni del design system ignora
/// il doppio tocco (vedi [TapGuard]).
///
/// Non serve per interruttori, caselle e pillole di scelta, dove toccare due
/// volte è voluto: lì resta il controllo di Flutter.
class DsTapArea extends StatelessWidget {
  const DsTapArea({
    super.key,
    required this.onTap,
    required this.child,
    this.onLongPress,
    this.borderRadius,
    this.customBorder,
  });

  /// null = area spenta.
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final BorderRadius? borderRadius;
  final ShapeBorder? customBorder;
  final Widget child;

  @override
  Widget build(BuildContext context) => TapGuard(
    onTap: onTap,
    builder: (context, onTap) => InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      borderRadius: borderRadius,
      customBorder: customBorder,
      child: child,
    ),
  );
}
