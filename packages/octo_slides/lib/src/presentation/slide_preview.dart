import 'package:flutter/material.dart';

import '../data/slide_themes.dart';
import 'motion.dart';

/// A slide as a small picture: the rendered image when there is one,
/// otherwise a sketch of a typical layout in the deck's colours. While the
/// slide is still being made it is a shimmering placeholder, and it fades in
/// when it arrives.
class SlidePreview extends StatelessWidget {
  const SlidePreview({super.key, required this.index, required this.total, this.theme, this.ready = true, this.image, this.radius = 6});

  final int index;
  final int total;
  final SlideTheme? theme;
  final bool ready;
  final ImageProvider? image;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final placeholder = Shimmer(child: ColoredBox(color: scheme.surfaceContainerHighest, child: const SizedBox.expand()));
    final art = image != null
        ? Image(image: image!, fit: BoxFit.cover)
        : CustomPaint(painter: _SlidePainter(index, total, theme?.colors ?? [scheme.primary, scheme.tertiary, scheme.surfaceContainerLowest]));
    return AspectRatio(
      aspectRatio: 16 / 9,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          switchInCurve: Curves.easeOutCubic,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: ScaleTransition(scale: Tween(begin: 1.06, end: 1.0).animate(a), child: child),
          ),
          child: SizedBox.expand(key: ValueKey(ready), child: ready ? art : placeholder),
        ),
      ),
    );
  }
}

class _SlidePainter extends CustomPainter {
  _SlidePainter(this.index, this.total, this.colors);

  final int index;
  final int total;
  final List<Color> colors;

  @override
  void paint(Canvas canvas, Size s) {
    final main = colors[0], accent = colors[1], light = colors[2];
    final darkMain = main.computeLuminance() < 0.4;
    final ink = darkMain ? light : main;
    final p = Paint();
    void rect(double x, double y, double w, double h, Color c, [double r = 0.012]) {
      p.color = c;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(x * s.width, y * s.height, w * s.width, h * s.height), Radius.circular(r * s.width)), p);
    }

    final first = index == 0, last = index == total - 1;
    if (first || last) {
      rect(0, 0, 1, 1, last ? accent : main, 0);
      final on = last ? main : ink;
      rect(0.08, last ? 0.4 : 0.52, 0.55, 0.1, on);
      rect(0.08, last ? 0.56 : 0.68, 0.35, 0.045, on.withValues(alpha: 0.7));
      if (first) rect(0.08, 0.38, 0.12, 0.035, accent);
      if (first) rect(0.7, 0, 0.3, 1, accent.withValues(alpha: 0.85), 0);
      return;
    }
    rect(0, 0, 1, 1, darkMain ? main : light, 0);
    final text = darkMain ? light : main;
    rect(0.07, 0.1, 0.45, 0.075, text);
    switch (index % 4) {
      case 1:
        for (var i = 0; i < 3; i++) {
          rect(0.07, 0.3 + i * 0.17, 0.035, 0.06, accent, 0.02);
          rect(0.13, 0.31 + i * 0.17, 0.33, 0.04, text.withValues(alpha: 0.75));
        }
        rect(0.55, 0.26, 0.38, 0.62, accent.withValues(alpha: 0.9));
      case 2:
        for (var i = 0; i < 3; i++) {
          rect(0.07 + i * 0.3, 0.3, 0.26, 0.55, accent.withValues(alpha: 0.22 + i * 0.12));
          rect(0.1 + i * 0.3, 0.38, 0.12, 0.05, text);
        }
      case 3:
        const h = [0.25, 0.4, 0.33, 0.55, 0.48];
        for (var i = 0; i < h.length; i++) {
          rect(0.1 + i * 0.16, 0.86 - h[i], 0.1, h[i], i == 3 ? accent : text.withValues(alpha: 0.35));
        }
      default:
        rect(0.07, 0.3, 0.3, 0.22, accent);
        rect(0.07, 0.6, 0.55, 0.04, text.withValues(alpha: 0.75));
        rect(0.07, 0.68, 0.45, 0.04, text.withValues(alpha: 0.5));
    }
  }

  @override
  bool shouldRepaint(_SlidePainter old) => old.index != index || old.total != total || old.colors != colors;
}
