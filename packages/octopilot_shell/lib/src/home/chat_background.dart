import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../aurora.dart';
import '../motion.dart';
import '../shell_scope.dart';
import '../shell_theme.dart';

/// A chat background: the aurora, plain, or a doodle wallpaper (Viber and
/// WhatsApp style) whose doodles move aside under the finger and spin when
/// tapped.
@immutable
class ChatBackgroundStyle {
  const ChatBackgroundStyle(this.id, this.name, {this.dark, this.light, this.ink, this.icons = const []});

  final String id;
  final String name;

  /// The wallpaper's colour, dark and light theme; null = the theme's own.
  final Color? dark;
  final Color? light;

  /// The doodles' colour.
  final Color? ink;
  final List<IconData> icons;

  bool get doodles => icons.isNotEmpty;
}

const chatBackgrounds = <ChatBackgroundStyle>[
  ChatBackgroundStyle('aurora', 'Aurora'),
  ChatBackgroundStyle('plain', 'Plain'),
  ChatBackgroundStyle(
    'study',
    'Study doodles',
    dark: Color(0xFF141317),
    light: Color(0xFFF6F1E8),
    ink: Color(0xFFC9C3B8),
    icons: [
      Icons.menu_book_rounded,
      Icons.edit_outlined,
      Icons.science_outlined,
      Icons.calculate_outlined,
      Icons.lightbulb_outline_rounded,
      Icons.school_outlined,
      Icons.straighten_rounded,
      Icons.functions_rounded,
      Icons.auto_stories_outlined,
    ],
  ),
  ChatBackgroundStyle(
    'night',
    'Night sky',
    dark: Color(0xFF0D1022),
    light: Color(0xFFE9EDFB),
    ink: Color(0xFFAFC3FF),
    icons: [
      Icons.star_outline_rounded,
      Icons.nightlight_outlined,
      Icons.public_rounded,
      Icons.auto_awesome_outlined,
      Icons.rocket_launch_outlined,
      Icons.star_rounded,
    ],
  ),
  ChatBackgroundStyle(
    'lab',
    'Lab',
    dark: Color(0xFF0F1A16),
    light: Color(0xFFE7F4EE),
    ink: Color(0xFF8FE0BD),
    icons: [
      Icons.biotech_outlined,
      Icons.science_rounded,
      Icons.coronavirus_outlined,
      Icons.hub_outlined,
      Icons.water_drop_outlined,
      Icons.bubble_chart_outlined,
    ],
  ),
  ChatBackgroundStyle(
    'red',
    'Red room',
    dark: Color(0xFF1A0E10),
    light: Color(0xFFFBECEA),
    ink: Color(0xFFFF9C94),
    icons: [
      Icons.favorite_border_rounded,
      Icons.music_note_outlined,
      Icons.headphones_outlined,
      Icons.coffee_outlined,
      Icons.edit_outlined,
      Icons.star_outline_rounded,
    ],
  ),
  ChatBackgroundStyle(
    'waves',
    'Waves',
    dark: Color(0xFF0E1519),
    light: Color(0xFFE6F3F7),
    ink: Color(0xFF8FD3E8),
    icons: [
      Icons.waves_rounded,
      Icons.water_drop_outlined,
      Icons.sailing_outlined,
      Icons.anchor_rounded,
      Icons.set_meal_outlined,
      Icons.bubble_chart_outlined,
    ],
  ),
];

ChatBackgroundStyle chatBackgroundById(String id) =>
    chatBackgrounds.firstWhere((b) => b.id == id, orElse: () => chatBackgrounds.first);

/// Where the finger is, and taps, over the chat (the chat's own widgets sit
/// on top, so the backdrop is told rather than hit).
class BackdropTouch extends ChangeNotifier {
  Offset? pointer;
  Offset? tap;
  int taps = 0;

  void move(Offset? at) {
    pointer = at;
    notifyListeners();
  }

  void tapped(Offset at) {
    tap = at;
    taps++;
    notifyListeners();
  }
}

/// Wraps the chat: tells [touch] where the finger goes, without taking any
/// gesture from the chat.
class BackdropListener extends StatefulWidget {
  const BackdropListener({super.key, required this.touch, required this.child});
  final BackdropTouch touch;
  final Widget child;

  @override
  State<BackdropListener> createState() => _BackdropListenerState();
}

class _BackdropListenerState extends State<BackdropListener> {
  Offset? _down;

  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.translucent,
        onPointerHover: (e) => widget.touch.move(e.localPosition),
        onPointerDown: (e) {
          _down = e.localPosition;
          widget.touch.move(e.localPosition);
        },
        onPointerMove: (e) => widget.touch.move(e.localPosition),
        onPointerUp: (e) {
          final d = _down;
          if (d != null && (e.localPosition - d).distance < 10) widget.touch.tapped(e.localPosition);
          widget.touch.move(null);
        },
        onPointerCancel: (_) => widget.touch.move(null),
        child: widget.child,
      );
}

/// The chosen background, behind [child].
class ChatBackdrop extends StatelessWidget {
  const ChatBackdrop({super.key, required this.touch, required this.child});
  final BackdropTouch touch;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    return ValueListenableBuilder(
      valueListenable: services.chatBackground,
      builder: (context, id, _) {
        final style = chatBackgroundById(id);
        if (style.id == 'aurora') {
          final dark = Theme.of(context).brightness == Brightness.dark;
          return AuroraBackground(strength: dark ? .1 : .08, child: child);
        }
        final c = ShellColors.of(context);
        final dark = Theme.of(context).brightness == Brightness.dark;
        return ColoredBox(
          color: (dark ? style.dark : style.light) ?? c.background,
          child: Stack(
            children: [
              if (style.doodles) Positioned.fill(child: _Doodles(style: style, touch: touch, dark: dark)),
              child,
            ],
          ),
        );
      },
    );
  }
}

class _Doodles extends StatelessWidget {
  const _Doodles({required this.style, required this.touch, required this.dark});
  final ChatBackgroundStyle style;
  final BackdropTouch touch;
  final bool dark;

  static const double _cellW = 58, _cellH = 88;

  @override
  Widget build(BuildContext context) {
    final still = reduceMotion(context);
    final ink = dark ? style.ink! : Color.lerp(style.ink!, Colors.black, .45)!;
    return LayoutBuilder(
      builder: (context, box) {
        final cols = (box.maxWidth / _cellW).ceil() + 1;
        final rows = (box.maxHeight / _cellH).ceil() + 1;
        final spots = <(Offset, IconData, double)>[];
        var k = 0;
        for (var r = 0; r < rows; r++) {
          for (var col = 0; col < cols; col++, k++) {
            final x = col * _cellW + (r.isOdd ? _cellW / 2 : 0) - 14;
            final y = r * _cellH + 18;
            spots.add((Offset(x, y), style.icons[k % style.icons.length], ((k * 37) % 40 - 20) * math.pi / 180));
          }
        }
        return IgnorePointer(
          child: ListenableBuilder(
            listenable: touch,
            builder: (context, _) => Stack(
              children: [
                for (final (i, (at, icon, tilt)) in spots.indexed)
                  _Doodle(
                    key: ValueKey(i),
                    at: at,
                    icon: icon,
                    tilt: tilt,
                    ink: ink,
                    touch: touch,
                    still: still,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _Doodle extends StatefulWidget {
  const _Doodle({
    super.key,
    required this.at,
    required this.icon,
    required this.tilt,
    required this.ink,
    required this.touch,
    required this.still,
  });
  final Offset at;
  final IconData icon;
  final double tilt;
  final Color ink;
  final BackdropTouch touch;
  final bool still;

  @override
  State<_Doodle> createState() => _DoodleState();
}

class _DoodleState extends State<_Doodle> {
  static const double _size = 24, _reach = 80, _push = 16;
  late int _seenTaps = widget.touch.taps;
  double _spins = 0;
  bool _lit = false;

  @override
  void didUpdateWidget(covariant _Doodle old) {
    super.didUpdateWidget(old);
    final t = widget.touch;
    if (t.taps != _seenTaps) {
      _seenTaps = t.taps;
      final tap = t.tap;
      if (tap != null && (tap - _center).distance < 30 && !widget.still) {
        _spins += 1;
        _lit = true;
        Future<void>.delayed(const Duration(milliseconds: 700), () {
          if (mounted) setState(() => _lit = false);
        });
      }
    }
  }

  Offset get _center => widget.at + const Offset(_size / 2, _size / 2);

  @override
  Widget build(BuildContext context) {
    var shift = Offset.zero;
    final p = widget.touch.pointer;
    if (p != null && !widget.still) {
      final d = _center - p;
      final dist = d.distance;
      if (dist < _reach && dist > 0.1) shift = d / dist * ((_reach - dist) / _reach * _push);
    }
    return Positioned(
      left: widget.at.dx,
      top: widget.at.dy,
      child: TweenAnimationBuilder<Offset>(
        tween: Tween(end: shift),
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeOutBack,
        builder: (_, o, child) => Transform.translate(offset: o, child: child),
        child: AnimatedRotation(
          turns: _spins + widget.tilt / (2 * math.pi),
          duration: const Duration(milliseconds: 900),
          curve: Curves.easeOutCubic,
          child: AnimatedScale(
            scale: _lit ? 1.6 : 1,
            duration: const Duration(milliseconds: 500),
            curve: Curves.easeOutBack,
            child: AnimatedOpacity(
              opacity: _lit ? .55 : .14,
              duration: const Duration(milliseconds: 400),
              child: Icon(widget.icon, size: _size, color: widget.ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// Settings → Chat background: the swatches.
Future<void> showChatBackgroundPicker(BuildContext context) {
  final c = ShellColors.of(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: c.surface,
    showDragHandle: true,
    builder: (context) => const SafeArea(child: _Picker()),
  );
}

class _Picker extends StatelessWidget {
  const _Picker();

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    final c = ShellColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Chat background', style: TextStyle(color: c.text, fontSize: 17, fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('Doodles move aside under your finger; tap one.', style: TextStyle(color: c.muted, fontSize: 12)),
          const SizedBox(height: 14),
          ValueListenableBuilder(
            valueListenable: services.chatBackground,
            builder: (context, current, _) => GridView.count(
              crossAxisCount: 3,
              shrinkWrap: true,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: .82,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final b in chatBackgrounds)
                  Semantics(
                    button: true,
                    selected: b.id == current,
                    label: b.name,
                    excludeSemantics: true,
                    child: Pressable(
                      scale: .94,
                      onTap: () => services.setChatPref('background', b.id),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 300),
                        decoration: BoxDecoration(
                          color: b.id == 'aurora'
                              ? null
                              : (dark ? b.dark : b.light) ?? c.background,
                          gradient: b.id == 'aurora'
                              ? LinearGradient(
                                  begin: Alignment.topLeft,
                                  end: Alignment.bottomRight,
                                  colors: [c.accent.withValues(alpha: .35), c.background, const Color(0xFF4B3BD6).withValues(alpha: .3)],
                                )
                              : null,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: b.id == current ? c.accent : c.border, width: b.id == current ? 2 : 1),
                        ),
                        child: Stack(
                          children: [
                            for (final (k, icon) in b.icons.take(6).indexed)
                              Positioned(
                                left: 10 + (k % 3) * 26.0,
                                top: 10 + (k ~/ 3) * 28.0,
                                child: Icon(icon, size: 16, color: (b.ink ?? c.muted).withValues(alpha: .6)),
                              ),
                            Positioned(
                              left: 8,
                              bottom: 6,
                              right: 8,
                              child: Text(
                                b.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(color: c.text, fontSize: 11, fontWeight: FontWeight.w600),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
