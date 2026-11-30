import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The host app's menu (Octopilot's sidebar), handed down to every module
/// page. A module shows [HostMenuButton] where its root page would have a
/// back or home button; without a host menu (a module run on its own) the
/// button isn't there.
class HostMenu extends InheritedWidget {
  const HostMenu({super.key, required this.open, required super.child});

  /// Opens the sidebar.
  final VoidCallback open;

  static HostMenu? maybeOf(BuildContext context) => context.dependOnInheritedWidgetOfExactType<HostMenu>();

  @override
  bool updateShouldNotify(HostMenu oldWidget) => open != oldWidget.open;
}

/// The hamburger that opens the host's sidebar. Builds nothing without one,
/// unless [fallback] is given (shown instead, e.g. the module's own back).
class HostMenuButton extends StatelessWidget {
  const HostMenuButton({super.key, this.fallback, this.color, this.tonal = false});

  final Widget? fallback;
  final Color? color;

  /// A filled-tonal circle (M3), as the module's own back buttons are.
  final bool tonal;

  @override
  Widget build(BuildContext context) {
    final menu = HostMenu.maybeOf(context);
    if (menu == null) return fallback ?? const SizedBox.shrink();
    void open() {
      HapticFeedback.selectionClick();
      menu.open();
    }

    final icon = Icon(Icons.menu_rounded, color: color);
    return tonal
        ? IconButton.filledTonal(tooltip: 'Menu', onPressed: open, icon: icon)
        : IconButton(tooltip: 'Menu', onPressed: open, icon: icon);
  }
}
