import 'package:flutter/material.dart';

import 'mobile_theme.dart';

/// Screen background for the phone UI: the plain graphite page.
class GwBackground extends StatelessWidget {
  const GwBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) =>
      ColoredBox(color: GwColors.background, child: child);
}
