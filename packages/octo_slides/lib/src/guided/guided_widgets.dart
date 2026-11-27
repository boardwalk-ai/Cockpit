import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../data/slide_themes.dart';
import '../presentation/motion.dart';
import '../presentation/slide_preview.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'slides_chrome.dart';

/// [OsMotion.medium4] for an AnimatedSize, which can't take zero (reduced motion).
Duration sizeMotion(BuildContext context) {
  final d = OsMotion.of(context, OsMotion.medium4);
  return d == Duration.zero ? const Duration(milliseconds: 1) : d;
}

/// A round button with one icon.
class CircleButton extends StatelessWidget {
  const CircleButton({super.key, required this.icon, required this.tooltip, this.onTap});

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Tooltip(
      message: tooltip,
      child: Pressable(
        onTap: onTap,
        scale: 0.9,
        child: Material(
          color: c.surfaceContainerHigh,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap == null
                ? null
                : () {
                    OsHaptics.select();
                    onTap!();
                  },
            child: SizedBox(width: 44, height: 44, child: Icon(icon, size: 22, color: onTap == null ? c.onSurface.withValues(alpha: 0.38) : c.onSurface)),
          ),
        ),
      ),
    );
  }
}

/// The top of each step: the app's menu, back, where you are (four dots),
/// the account's OctoCredits and the account button.
class GuidedHeader extends StatelessWidget {
  const GuidedHeader({super.key, required this.step, required this.onBack, this.backIcon = Icons.arrow_back_rounded});

  /// 0 = what it's about … 3 = making the deck.
  final int step;
  final VoidCallback onBack;
  final IconData backIcon;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final chrome = SlidesChromeScope.of(context);
    final credits = chrome.credits;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      child: Row(
        children: [
          if (chrome.menu != null) ...[
            CircleButton(icon: Icons.menu_rounded, tooltip: 'Menu', onTap: () => Scaffold.maybeOf(context)?.openDrawer()),
            const SizedBox(width: 8),
          ],
          CircleButton(icon: backIcon, tooltip: backIcon == Icons.close_rounded ? 'Close' : 'Back', onTap: onBack),
          Expanded(
            child: Semantics(
              label: 'Step ${step + 1} of 4',
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (var i = 0; i < 4; i++)
                    AnimatedContainer(
                      duration: OsMotion.of(context, OsMotion.medium4),
                      curve: OsMotion.emphasized,
                      margin: const EdgeInsets.symmetric(horizontal: 3),
                      width: i == step ? 22 : 7,
                      height: 7,
                      decoration: BoxDecoration(
                        color: i == step ? c.primary : (i < step ? c.onSurfaceVariant : c.outlineVariant),
                        borderRadius: BorderRadius.circular(OsShape.full),
                      ),
                    ),
                ],
              ),
            ),
          ),
          if (credits != null) ValueListenableBuilder<int?>(valueListenable: credits, builder: (context, n, _) => CreditPill(credits: n)),
          if (chrome.account != null) ...[
            const SizedBox(width: 4),
            chrome.account!(context),
          ],
        ],
      ),
    );
  }
}

/// 1240 → "1,240".
String thousands(int n) {
  final s = n.abs().toString();
  final b = StringBuffer(n < 0 ? '-' : '');
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return b.toString();
}

/// The account's OctoCredits; the number rolls when it changes.
class CreditPill extends StatelessWidget {
  const CreditPill({super.key, required this.credits});

  final int? credits;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final n = credits;
    return AnimatedSwitcher(
      duration: OsMotion.of(context, OsMotion.medium2),
      transitionBuilder: (child, a) => FadeTransition(opacity: a, child: ScaleTransition(scale: Tween(begin: 0.8, end: 1.0).animate(a), child: child)),
      child: n == null
          ? const SizedBox.shrink(key: ValueKey('none'))
          : Semantics(
              key: const ValueKey('pill'),
              label: '${thousands(n)} OctoCredits',
              excludeSemantics: true,
              child: Container(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(OsShape.full)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Icons.toll_outlined, size: 16, color: c.onSurfaceVariant),
                  const SizedBox(width: 6),
                  AnimatedSwitcher(
                    duration: OsMotion.of(context, OsMotion.medium2),
                    transitionBuilder: (child, a) => SlideTransition(
                      position: Tween(begin: const Offset(0, 0.6), end: Offset.zero).animate(a),
                      child: FadeTransition(opacity: a, child: child),
                    ),
                    child: Text(thousands(n), key: ValueKey(n), style: t.labelLarge?.copyWith(color: c.onSurfaceVariant)),
                  ),
                ]),
              ),
            ),
    );
  }
}

/// A small rounded action or choice.
class GuidedPill extends StatelessWidget {
  const GuidedPill({super.key, required this.label, this.icon, this.onTap, this.selected = false, this.busy = false});

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final bool selected;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final fg = selected ? c.onPrimary : c.onSurfaceVariant;
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: OsMotion.of(context, OsMotion.short4),
        decoration: BoxDecoration(
          color: selected ? c.primary : c.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(OsShape.full),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(OsShape.full),
            onTap: onTap == null || busy
                ? null
                : () {
                    OsHaptics.select();
                    onTap!();
                  },
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (busy)
                    SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: fg))
                  else if (icon != null)
                    Icon(icon, size: 18, color: fg),
                  if (busy || icon != null) const SizedBox(width: 6),
                  Text(label, style: t.labelLarge?.copyWith(color: fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The step's main action, full width at the bottom.
class GuidedPrimary extends StatelessWidget {
  const GuidedPrimary({super.key, required this.label, required this.onTap, this.icon = Icons.arrow_forward_rounded, this.busy = false, this.busyLabel});

  final String label;
  final VoidCallback? onTap;
  final IconData icon;
  final bool busy;
  final String? busyLabel;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Pressable(
      onTap: busy ? null : onTap,
      child: FilledButton(
        onPressed: busy || onTap == null
            ? null
            : () {
                OsHaptics.send();
                onTap!();
              },
        style: FilledButton.styleFrom(minimumSize: const Size(0, 56), disabledBackgroundColor: busy ? c.primary : null, disabledForegroundColor: busy ? c.onPrimary : null),
        child: AnimatedSwitcher(
          duration: OsMotion.of(context, OsMotion.medium2),
          transitionBuilder: fadeThrough,
          child: busy
              ? Row(key: const ValueKey('busy'), mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: c.onPrimary)),
                  const SizedBox(width: 12),
                  Text(busyLabel ?? label),
                ])
              : Row(key: const ValueKey('idle'), mainAxisSize: MainAxisSize.min, children: [
                  Text(label),
                  const SizedBox(width: 8),
                  Icon(icon, size: 20),
                ]),
        ),
      ),
    );
  }
}

/// A small label above a field.
class FieldLabel extends StatelessWidget {
  const FieldLabel(this.text, {super.key, this.trailing});

  final String text;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 18, bottom: 8),
      child: Row(
        children: [
          Expanded(child: Text(text, style: t.labelLarge?.copyWith(color: c.onSurfaceVariant))),
          if (trailing != null) Text(trailing!, style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)),
        ],
      ),
    );
  }
}

/// Shows an error the way every step does.
void guidedError(BuildContext context, Object e) {
  OsHaptics.error();
  ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(e.toString())));
}

/// Two slides, the second coming in with [transition] (as PowerPoint would).
/// Plays again whenever [play] changes.
class TransitionStage extends StatefulWidget {
  const TransitionStage({super.key, required this.transition, required this.from, required this.to, required this.total, this.theme, this.play = 0});

  final String transition;

  /// 0-based slide numbers (for the sketch).
  final int from, to, total;
  final SlideTheme? theme;
  final int play;

  @override
  State<TransitionStage> createState() => _TransitionStageState();
}

class _TransitionStageState extends State<TransitionStage> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 850));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _go());
  }

  @override
  void didUpdateWidget(TransitionStage old) {
    super.didUpdateWidget(old);
    if (old.transition != widget.transition || old.play != widget.play || old.to != widget.to) _go();
  }

  void _go() {
    if (!mounted) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _c.value = 1;
    } else {
      _c.forward(from: 0);
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final a = SlidePreview(index: widget.from, total: widget.total, theme: widget.theme, radius: 10);
    final b = SlidePreview(index: widget.to, total: widget.total, theme: widget.theme, radius: 10);
    return Semantics(
      label: '${widget.transition} transition preview',
      child: Container(
        decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(OsShape.lg)),
        padding: const EdgeInsets.symmetric(horizontal: 36, vertical: 14),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: AnimatedBuilder(
            animation: _c,
            builder: (context, _) {
              final v = OsMotion.emphasized.transform(_c.value);
              Widget incoming;
              Widget outgoing = a;
              switch (widget.transition) {
                case 'Fade':
                  incoming = Opacity(opacity: v, child: b);
                case 'Push':
                  outgoing = FractionalTranslation(translation: Offset(-v, 0), child: a);
                  incoming = FractionalTranslation(translation: Offset(1 - v, 0), child: b);
                case 'Wipe':
                  incoming = ClipRect(child: Align(alignment: Alignment.centerLeft, widthFactor: math.max(v, 0.001), child: b));
                case 'Cover':
                  incoming = FractionalTranslation(translation: Offset(0, 1 - v), child: b);
                case 'Zoom':
                  incoming = Opacity(opacity: v, child: Transform.scale(scale: 0.4 + 0.6 * v, child: b));
                case 'Dissolve':
                  incoming = Opacity(opacity: (v * 6).floor() / 6, child: b);
                case 'Morph':
                  incoming = Opacity(
                    opacity: v,
                    child: Transform.scale(scale: 0.6 + 0.4 * v, alignment: Alignment.topLeft, child: b),
                  );
                default:
                  incoming = Opacity(opacity: _c.value > 0.5 ? 1 : 0, child: b);
              }
              return Stack(children: [outgoing, Positioned.fill(child: incoming)]);
            },
          ),
        ),
      ),
    );
  }
}

/// A swatch of a theme's three colours.
class ThemeSwatch extends StatelessWidget {
  const ThemeSwatch({super.key, required this.theme, this.size = 22});

  final SlideTheme theme;
  final double size;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: size * 1.9,
        height: size,
        child: Stack(children: [
          for (var i = 2; i >= 0; i--)
            Positioned(
              left: i * size * 0.45,
              child: Container(
                width: size,
                height: size,
                decoration: BoxDecoration(
                  color: theme.colors[i],
                  shape: BoxShape.circle,
                  border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
                ),
              ),
            ),
        ]),
      );
}

/// Picks one of the ten themes.
Future<String?> pickTheme(BuildContext context, String current) => showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) {
        final t = Theme.of(context).textTheme;
        final c = Theme.of(context).colorScheme;
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Padding(padding: const EdgeInsets.fromLTRB(8, 0, 8, 12), child: Text('Theme', style: t.titleLarge)),
              for (final (i, th) in SlideTheme.all.indexed)
                Enter(
                  delay: Duration(milliseconds: 20 * i),
                  child: ListTile(
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.lg)),
                    selected: th.name == current,
                    selectedTileColor: c.secondaryContainer,
                    leading: ThemeSwatch(theme: th),
                    title: Text(th.name),
                    subtitle: Text(th.description),
                    trailing: th.name == current ? Icon(Icons.check_rounded, color: c.primary) : null,
                    onTap: () {
                      OsHaptics.select();
                      Navigator.pop(context, th.name);
                    },
                  ),
                ),
            ],
          ),
        );
      },
    );
