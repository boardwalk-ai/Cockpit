import 'package:flutter/material.dart';

import '../theme/os_theme.dart';

/// Arrives once: fades in and rises a little, on M3's emphasized-decelerate
/// curve. With [animate] off (history, or reduced motion) it is just there.
class Enter extends StatefulWidget {
  const Enter({super.key, required this.child, this.animate = true, this.delay = Duration.zero, this.rise = 12, this.scale = 1});

  final Widget child;
  final bool animate;
  final Duration delay;

  /// How far it rises, in logical pixels.
  final double rise;

  /// Starting scale (1 = none), for things that pop in.
  final double scale;

  @override
  State<Enter> createState() => _EnterState();
}

class _EnterState extends State<Enter> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: OsMotion.medium4);
  late final _t = CurvedAnimation(parent: _c, curve: OsMotion.emphasizedDecelerate);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isDismissed && !_c.isAnimating) {
      final reduced = MediaQuery.maybeDisableAnimationsOf(context) == true;
      if (!widget.animate || reduced) {
        _c.value = 1;
      } else {
        Future<void>.delayed(widget.delay, () {
          if (mounted) _c.forward();
        });
      }
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _t,
        child: widget.child,
        builder: (_, child) {
          final v = _t.value;
          return Opacity(
            opacity: v.clamp(0, 1),
            child: Transform.translate(
              offset: Offset(0, (1 - v) * widget.rise),
              child: widget.scale == 1 ? child : Transform.scale(scale: widget.scale + (1 - widget.scale) * v, child: child),
            ),
          );
        },
      );
}

/// Shrinks a touch while pressed, so a tap feels physical.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.scale = 0.96});

  final Widget child;
  final VoidCallback? onTap;
  final double scale;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  var _down = false;

  void _set(bool v) {
    if (widget.onTap != null && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) => Listener(
        onPointerDown: (_) => _set(true),
        onPointerUp: (_) => _set(false),
        onPointerCancel: (_) => _set(false),
        child: AnimatedScale(
          scale: _down ? widget.scale : 1,
          duration: OsMotion.of(context, _down ? OsMotion.short2 : OsMotion.medium2),
          curve: _down ? OsMotion.standardAccelerate : OsMotion.pop,
          child: widget.child,
        ),
      );
}

/// A soft light sweeping across, for something still being made.
class Shimmer extends StatefulWidget {
  const Shimmer({super.key, required this.child});

  final Widget child;

  @override
  State<Shimmer> createState() => _ShimmerState();
}

class _ShimmerState extends State<Shimmer> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (reduced) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final glow = Theme.of(context).colorScheme.surface.withValues(alpha: 0.45);
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (_, child) => ShaderMask(
        blendMode: BlendMode.srcATop,
        shaderCallback: (r) {
          final x = -1.0 + 3.0 * _c.value;
          return LinearGradient(
            begin: Alignment(x - 1, -0.3),
            end: Alignment(x, 0.3),
            colors: [glow.withValues(alpha: 0), glow, glow.withValues(alpha: 0)],
          ).createShader(r);
        },
        child: child,
      ),
    );
  }
}

/// M3 fade-through for [AnimatedSwitcher]: the old child fades out in the
/// first half, the new one fades (and settles) in the second, so two texts
/// never sit on top of each other.
Widget fadeThrough(Widget child, Animation<double> a) {
  final opacity = CurvedAnimation(parent: a, curve: const Interval(0.5, 1, curve: Curves.easeOut));
  return FadeTransition(
    opacity: opacity,
    child: ScaleTransition(scale: Tween(begin: 0.96, end: 1.0).animate(opacity), alignment: Alignment.centerLeft, child: child),
  );
}
