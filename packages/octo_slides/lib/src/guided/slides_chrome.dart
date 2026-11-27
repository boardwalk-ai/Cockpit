import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../theme/haptics.dart';
import 'guided_widgets.dart' show CreditPill;

/// What the host app puts around Guided Slides: its sidebar (behind the
/// hamburger), the account's OctoCredits and its account button.
class SlidesChrome {
  const SlidesChrome({this.menu, this.credits, this.account});

  /// The app's sidebar, opened by the hamburger. Null: no menu.
  final WidgetBuilder? menu;

  /// OctoCredits; null while unknown (the pill hides).
  final ValueListenable<int?>? credits;

  /// The account button (avatar, opens settings). Null: none.
  final WidgetBuilder? account;

  static const none = SlidesChrome();
}

/// Gives the pages of one flow the host's [SlidesChrome].
class SlidesChromeScope extends InheritedWidget {
  const SlidesChromeScope({super.key, required this.chrome, required super.child});

  final SlidesChrome chrome;

  static SlidesChrome of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SlidesChromeScope>()?.chrome ?? SlidesChrome.none;

  @override
  bool updateShouldNotify(SlidesChromeScope old) => old.chrome != chrome;
}

/// The credits pill and the account button, as an app bar's actions.
List<Widget> chromeActions(BuildContext context) {
  final chrome = SlidesChromeScope.of(context);
  final credits = chrome.credits;
  return [
    if (credits != null) Center(child: ValueListenableBuilder<int?>(valueListenable: credits, builder: (context, n, _) => CreditPill(credits: n))),
    if (chrome.account != null) chrome.account!(context),
  ];
}

/// The hamburger for an app bar, when the host has a menu.
Widget? chromeMenu(BuildContext context) {
  if (SlidesChromeScope.of(context).menu == null) return null;
  return Builder(
    builder: (context) => IconButton(
      tooltip: 'Menu',
      icon: const Icon(Icons.menu_rounded),
      onPressed: () {
        OsHaptics.select();
        Scaffold.of(context).openDrawer();
      },
    ),
  );
}
