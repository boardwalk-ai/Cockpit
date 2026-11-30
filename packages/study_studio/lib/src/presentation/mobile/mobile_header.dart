import 'dart:ui' show ImageFilter;

import 'package:cockpit_module/cockpit_module.dart' show HostMenu;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../application/providers.dart';
import 'credits_store_mobile.dart';
import 'mobile_motion.dart';
import 'mobile_style.dart';

/// A phone page with GhostWriter's header: a frosted capsule floating over
/// the content, which scrolls up under it and fades into the background.
class SmHeaderPage extends StatelessWidget {
  const SmHeaderPage({super.key, required this.header, required this.child});

  final SmHeader header;

  /// The content; it should leave [SmHeader.clearance] free at its top.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final c = SmColors.of(context);
    final top = MediaQuery.paddingOf(context).top;
    return ColoredBox(
      color: c.background,
      child: Stack(
        children: [
          Positioned.fill(child: child),
          // The fade: content dissolves into the background under the bar.
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: top + SmHeader.clearance,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: const [0, 0.55, 1],
                    colors: [
                      c.background,
                      c.background.withValues(alpha: 0.88),
                      c.background.withValues(alpha: 0),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(top: top, left: 0, right: 0, child: header),
        ],
      ),
    );
  }
}

/// The floating bar: Home (or back), the Study Studio wordmark (or a
/// title), and one settings button that holds the OctoCredits, the studios
/// and the account — on every page.
class SmHeader extends StatelessWidget {
  const SmHeader({
    super.key,
    this.home = false,
    this.title,
    this.credits,
    this.trailing,
    this.onBack,
  });

  /// The leading button goes to the app's home instead of back.
  final bool home;

  /// Replaces what the leading button does.
  final VoidCallback? onBack;

  /// Shown instead of the wordmark.
  final String? title;
  final int? credits;

  /// Before the settings button.
  final Widget? trailing;

  /// Room the content leaves at its top for the bar and its fade.
  static const clearance = 78.0;

  @override
  Widget build(BuildContext context) {
    final c = SmColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    const radius = BorderRadius.all(Radius.circular(27));
    // Study Studio's first page, in the app: the app's sidebar.
    final host = onBack == null ? HostMenu.maybeOf(context) : null;
    final menu = host != null && (home || !(GoRouter.maybeOf(context)?.canPop() ?? false)) ? host : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 4),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.25 : 0.08),
              blurRadius: 22,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
            child: Container(
              height: 54,
              padding: const EdgeInsets.only(left: 5, right: 9),
              decoration: BoxDecoration(
                borderRadius: radius,
                color: dark
                    ? const Color(0x0FFFFFFF)
                    : Colors.white.withValues(alpha: 0.72),
                border: Border.all(
                  color: dark ? const Color(0x1AFFFFFF) : c.line,
                ),
              ),
              child: Row(
                children: [
                  SmPressable(
                    semanticLabel: menu != null ? 'Menu' : home ? 'Home' : 'Back',
                    haptic: SmHaptics.tap,
                    scale: 0.9,
                    onTap:
                        menu?.open ??
                        onBack ??
                        () => home || !context.canPop()
                            ? context.go('/')
                            : context.pop(),
                    child: Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: dark
                            ? const Color(0x14FFFFFF)
                            : c.raised.withValues(alpha: 0.8),
                      ),
                      child: Icon(
                        menu != null
                            ? Icons.menu_rounded
                            : home
                            ? Icons.home_outlined
                            : Icons.arrow_back_ios_new_rounded,
                        size: menu != null || home ? 21 : 17,
                        color: c.text,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: title != null
                        ? Text(
                            title!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: SmText.of(context).title,
                          )
                        : const _Wordmark(),
                  ),
                  ?trailing,
                  // Inner pages keep back on the left; the app's sidebar is here.
                  if (menu == null && host != null)
                    SmPressable(
                      semanticLabel: 'Menu',
                      haptic: SmHaptics.tap,
                      scale: 0.9,
                      onTap: host.open,
                      child: SizedBox(
                        width: 40,
                        height: 42,
                        child: Icon(Icons.menu_rounded, size: 21, color: c.text),
                      ),
                    ),
                  _SettingsButton(credits: credits),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// ✦ Study Studio, the second word in the accent.
class _Wordmark extends StatelessWidget {
  const _Wordmark();

  @override
  Widget build(BuildContext context) {
    final c = SmColors.of(context);
    return Row(
      children: [
        Icon(Icons.auto_awesome_rounded, size: 20, color: c.accent),
        const SizedBox(width: 7),
        Flexible(
          child: Text.rich(
            TextSpan(
              text: 'Study',
              children: [
                TextSpan(
                  text: 'Studio',
                  style: TextStyle(color: c.accentSoft),
                ),
              ],
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontFamily: SmFonts.heading,
              color: c.text,
              fontSize: 15,
              fontWeight: FontWeight.w700,
              letterSpacing: -0.4,
            ),
          ),
        ),
      ],
    );
  }
}

/// Riverpod is there in the app; widget tests may pump a page without it.
bool _hasScope(BuildContext context) {
  try {
    ProviderScope.containerOf(context, listen: false);
    return true;
  } on Object {
    return false;
  }
}

/// The gear at the end of the bar. It turns as a small sheet unfolds from
/// it: the OctoCredits, all studios, and the account.
class _SettingsButton extends StatelessWidget {
  const _SettingsButton({this.credits});

  final int? credits;

  @override
  Widget build(BuildContext context) {
    final c = SmColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: SmPressable(
        semanticLabel: 'Settings',
        haptic: SmHaptics.tap,
        scale: 0.9,
        onTap: () => _open(context),
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: dark
                ? const Color(0x14FFFFFF)
                : c.raised.withValues(alpha: 0.8),
          ),
          child: Icon(Icons.settings_outlined, size: 21, color: c.text),
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    final box = context.findRenderObject() as RenderBox?;
    final top = box == null
        ? 80.0
        : box.localToGlobal(Offset(0, box.size.height)).dy + 10;
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close settings',
      barrierColor: Colors.black.withValues(alpha: 0.18),
      transitionDuration: const Duration(milliseconds: 520),
      pageBuilder: (_, _, _) => _SettingsSheet(top: top, credits: credits),
      transitionBuilder: (_, a, _, child) {
        final t = CurvedAnimation(
          parent: a,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(
            scale: Tween(begin: 0.82, end: 1.0).animate(t),
            alignment: Alignment.topRight,
            child: child,
          ),
        );
      },
    );
  }
}

class _SettingsSheet extends StatelessWidget {
  const _SettingsSheet({required this.top, this.credits});

  final double top;
  final int? credits;

  @override
  Widget build(BuildContext context) {
    final c = SmColors.of(context);
    final t = SmText.of(context);
    final scope = _hasScope(context);
    var i = 0;

    Widget row({
      required Widget leading,
      required String label,
      Widget? end,
      required VoidCallback onTap,
    }) => SmAppear(
      index: i++,
      child: SmPressable(
        semanticLabel: label,
        haptic: SmHaptics.tap,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          child: Row(
            children: [
              SizedBox(width: 32, child: Center(child: leading)),
              const SizedBox(width: 10),
              Expanded(child: Text(label, style: t.body)),
              ?end,
            ],
          ),
        ),
      ),
    );

    void close(VoidCallback then) {
      Navigator.of(context).pop();
      then();
    }

    final rows = <Widget>[
      if (scope)
        Consumer(
          builder: (context, ref, _) {
            final n = credits ?? ref.watch(meProvider).valueOrNull?.credits;
            return row(
              leading: const OctoCreditsIcon(size: 28),
              label: 'OctoCredits',
              end: n == null ? null : SmCreditsPill(credits: n),
              onTap: () {
                Navigator.of(context).pop();
                showCreditsStore(context, ref);
              },
            );
          },
        )
      else if (credits != null)
        row(
          leading: const OctoCreditsIcon(size: 28),
          label: 'OctoCredits',
          end: SmCreditsPill(credits: credits!),
          onTap: () {},
        ),
      row(
        leading: Icon(Icons.grid_view_rounded, size: 21, color: c.text),
        label: 'All studios',
        onTap: () => close(() => context.go('/study/library')),
      ),
      Divider(height: 9, color: c.line, indent: 12, endIndent: 12),
      row(
        leading: const _Avatar(),
        label: 'Profile and settings',
        end: Icon(Icons.chevron_right_rounded, color: c.hint),
        onTap: () => close(() => context.push('/settings')),
      ),
    ];

    return Stack(
      children: [
        Positioned(
          top: top,
          right: 14,
          width: 280,
          child: Material(
            color: c.raised,
            elevation: 0,
            borderRadius: BorderRadius.circular(24),
            clipBehavior: Clip.antiAlias,
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: c.line),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.28),
                    blurRadius: 34,
                    offset: const Offset(0, 14),
                  ),
                ],
              ),
              child: Column(mainAxisSize: MainAxisSize.min, children: rows),
            ),
          ),
        ),
      ],
    );
  }
}

/// The account: the Google photo over the initials.
class _Avatar extends StatelessWidget {
  const _Avatar();

  @override
  Widget build(BuildContext context) {
    final c = SmColors.of(context);
    Widget avatar(String initials, String? photo) => Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: c.accent.withValues(alpha: 0.16),
        border: Border.all(color: c.accent.withValues(alpha: 0.35)),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Center(
            child: Text(
              initials,
              style: TextStyle(
                fontFamily: SmFonts.heading,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: c.accentSoft,
              ),
            ),
          ),
          // The photo over the initials; they show while it loads or if
          // it fails.
          if (photo != null)
            Image.network(
              photo,
              fit: BoxFit.cover,
              excludeFromSemantics: true,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
        ],
      ),
    );
    if (!_hasScope(context)) return avatar('?', null);
    return Consumer(
      builder: (context, ref, _) {
        final me = ref.watch(meProvider).valueOrNull;
        final profile = ref.watch(authServiceProvider).profile;
        return avatar(
          me?.initials ?? profile?.initials ?? '?',
          me?.photoUrl ?? profile?.photoUrl,
        );
      },
    );
  }
}

/// GhostWriter's OctoCredits pill: a gold coin, the balance counting up,
/// a shine crossing now and then.
class SmCreditsPill extends StatefulWidget {
  const SmCreditsPill({super.key, required this.credits});

  final int credits;

  @override
  State<SmCreditsPill> createState() => _SmCreditsPillState();
}

class _SmCreditsPillState extends State<SmCreditsPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _shine = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 4200),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (smReduceMotion(context)) {
      _shine.stop();
    } else if (!_shine.isAnimating) {
      _shine.repeat();
    }
  }

  @override
  void dispose() {
    _shine.dispose();
    super.dispose();
  }

  static String _format(int value) {
    final digits = value.toString();
    final out = StringBuffer();
    for (var i = 0; i < digits.length; i++) {
      if (i > 0 && (digits.length - i) % 3 == 0) out.write(',');
      out.write(digits[i]);
    }
    return out.toString();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    const radius = BorderRadius.all(Radius.circular(999));
    return Semantics(
      label: '${widget.credits} OctoCredits',
      child: Container(
        height: 34,
        padding: const EdgeInsets.all(1),
        decoration: const BoxDecoration(
          borderRadius: radius,
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0x99FF2A47), Color(0x22FF2A47), Color(0x668A0F22)],
          ),
        ),
        child: AnimatedBuilder(
          animation: _shine,
          builder: (context, child) {
            final t = (_shine.value * 3).clamp(0.0, 1.0);
            final x = -2.2 + 4.4 * t;
            return Container(
              foregroundDecoration: BoxDecoration(
                borderRadius: radius,
                gradient: LinearGradient(
                  begin: Alignment(x - 0.6, -1),
                  end: Alignment(x + 0.6, 1),
                  colors: const [
                    Color(0x00FFFFFF),
                    Color(0x26FFFFFF),
                    Color(0x00FFFFFF),
                  ],
                ),
              ),
              decoration: BoxDecoration(
                borderRadius: radius,
                color: dark ? const Color(0xFF140A0D) : const Color(0xFFFFF0F2),
              ),
              padding: const EdgeInsets.only(left: 2, right: 12),
              child: child,
            );
          },
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const _Coin(),
              const SizedBox(width: 7),
              ExcludeSemantics(
                child: TweenAnimationBuilder<double>(
                  tween: Tween(end: widget.credits.toDouble()),
                  duration: const Duration(milliseconds: 1100),
                  curve: Curves.easeOutCubic,
                  builder: (context, value, _) => Text(
                    _format(value.round()),
                    style: TextStyle(
                      fontFamily: SmFonts.heading,
                      color: dark
                          ? const Color(0xFFFFC7D0)
                          : const Color(0xFF8A0F22),
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Coin extends StatelessWidget {
  const _Coin();

  @override
  Widget build(BuildContext context) => const OctoCreditsIcon(size: 32);
}

/// The OctoCredits mark: the neon octopus coin stack.
class OctoCreditsIcon extends StatelessWidget {
  const OctoCreditsIcon({super.key, this.size = 28, this.large = false});

  final double size;

  /// The 512 px picture, for big uses (the store sheet).
  final bool large;

  @override
  Widget build(BuildContext context) => Image.asset(
    large
        ? 'assets/images/octocredits_large.png'
        : 'assets/images/octocredits.png',
    package: 'study_studio',
    width: size,
    height: size,
    filterQuality: FilterQuality.medium,
    excludeFromSemantics: true,
  );
}
