import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

import '../motion.dart';
import '../shell_scope.dart';
import 'voice_orb.dart';

/// The AI orb away from Home. Home has the orb itself; on every other page
/// it drops to the foot of the screen and melts into a thin blue pill that
/// keeps flowing, slowly, like light under a keyboard. A tap on the pill
/// forms the orb again out of it and opens voice mode; back on the page the
/// orb sinks into the pill once more.
///
/// It sits over every screen ([OctopilotShellApp] puts it there) and only
/// the pill takes taps. It steps aside for the keyboard and for a phone
/// held sideways (Magic Pencil).
class ShellAiDock extends StatefulWidget {
  const ShellAiDock({super.key, required this.router});

  final GoRouter router;

  @override
  State<ShellAiDock> createState() => _ShellAiDockState();
}

enum _Dock {
  /// On Home or in voice mode: nothing here.
  hidden,

  /// The orb falls from where Home had it and melts into the pill.
  dropping,
  line,

  /// The orb forms out of the pill (then voice mode opens).
  rising,

  /// Back from voice mode: the orb sinks into the pill.
  sinking,

  /// Going Home: the pill fades as Home's own orb comes back.
  leaving,
}

class _ShellAiDockState extends State<ShellAiDock>
    with TickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _time = ValueNotifier<double>(0);
  late final AnimationController _move = AnimationController(vsync: this)
    ..addStatusListener(_moved);
  var _dock = _Dock.hidden;
  String _path = '';

  static const _drop = Duration(milliseconds: 1700);
  static const _rise = Duration(milliseconds: 1300);

  @override
  void initState() {
    super.initState();
    widget.router.routerDelegate.addListener(_routed);
    WidgetsBinding.instance.addPostFrameCallback((_) => _routed(first: true));
  }

  @override
  void dispose() {
    widget.router.routerDelegate.removeListener(_routed);
    _ticker.dispose();
    _move.dispose();
    _time.dispose();
    super.dispose();
  }

  void _tick(Duration elapsed) => _time.value = elapsed.inMicroseconds / 1e6;

  String get _location {
    try {
      // The top page, pushed ones included.
      return widget.router.state.uri.path;
    } on Object {
      return '/';
    }
  }

  static bool _ownOrb(String path) =>
      path == '/' || path.isEmpty || path == '/voice';

  void _routed({bool first = false}) {
    if (!mounted) return;
    final from = _path, to = _location;
    if (from == to && !first) return;
    _path = to;
    if (_ownOrb(to)) {
      if (_dock == _Dock.hidden || to == '/voice') {
        _set(_Dock.hidden);
      } else {
        _play(_Dock.leaving, const Duration(milliseconds: 600));
      }
      return;
    }
    if (from == '/voice') {
      _play(_Dock.sinking, _drop);
    } else if (from == '/' && !first) {
      _play(_Dock.dropping, _drop);
    } else if (_dock == _Dock.hidden || _dock == _Dock.leaving) {
      // Opened straight onto a page (a link): the pill just fades in.
      _set(_Dock.line);
    }
  }

  void _set(_Dock d) {
    _move.stop();
    setState(() => _dock = d);
    _syncTicker();
  }

  void _play(_Dock d, Duration length) {
    setState(() => _dock = d);
    _syncTicker();
    _move
      ..duration = reduceMotion(context)
          ? const Duration(milliseconds: 1)
          : length
      ..forward(from: 0);
  }

  void _moved(AnimationStatus s) {
    if (s != AnimationStatus.completed || !mounted) return;
    switch (_dock) {
      case _Dock.dropping:
      case _Dock.sinking:
        HapticFeedback.selectionClick();
        _set(_Dock.line);
      case _Dock.rising:
        widget.router.push('/voice');
      case _Dock.leaving:
        _set(_Dock.hidden);
      case _Dock.hidden:
      case _Dock.line:
        break;
    }
  }

  void _syncTicker() {
    final want = _dock != _Dock.hidden && !reduceMotion(context);
    if (want && !_ticker.isActive) {
      _ticker.start();
    } else if (!want && _ticker.isActive) {
      _ticker.stop();
    }
  }

  void _summon() {
    if (_dock != _Dock.line) return;
    HapticFeedback.mediumImpact();
    _play(_Dock.rising, _rise);
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final away =
        _dock == _Dock.hidden ||
        media.viewInsets.bottom > 0 ||
        media.orientation == Orientation.landscape;
    final width = math.min(media.size.width * 0.62, 280.0);
    // What the system keeps at the foot of the screen: a thin gesture strip,
    // or a bar of buttons that takes every tap in it. The pill sits above
    // either.
    final inset = media.viewPadding.bottom;
    final scope = ShellScope.maybeOf(context);
    final colors = scope?.currentVoice?.colors ?? VoicePhase.idle.colors;
    return ExcludeSemantics(
      excluding: away,
      child: IgnorePointer(
        ignoring: away,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 420),
          opacity: away ? 0 : 1,
          child: Stack(
            alignment: Alignment.topLeft,
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: RepaintBoundary(
                    child: CustomPaint(
                      painter: _DockPainter(
                        time: _time,
                        move: _move,
                        dock: () => _dock,
                        colors: colors,
                        lineWidth: width,
                        bottom: inset,
                        still: reduceMotion(context),
                      ),
                    ),
                  ),
                ),
              ),
              // Only the pill takes taps, and only while it is there.
              if (!away)
                Positioned(
                  left: (media.size.width - width) / 2 - 16,
                  width: width + 32,
                  bottom: inset,
                  height: _DockPainter.lift * 2 + 6,
                  child: Semantics(
                    container: true,
                    button: true,
                    label: 'Ask Octo',
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _summon,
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

class _DockPainter extends CustomPainter {
  _DockPainter({
    required this.time,
    required this.move,
    required this.dock,
    required this.colors,
    required this.lineWidth,
    required this.bottom,
    required this.still,
  }) : super(repaint: Listenable.merge([time, move]));

  final ValueNotifier<double> time;
  final Animation<double> move;
  final _Dock Function() dock;
  final List<Color> colors;
  final double lineWidth;

  /// The system's inset at the foot of the screen.
  final double bottom;
  final bool still;

  /// How far the pill sits above the system's inset.
  static const lift = 10.0;

  static const _blues = [
    Color(0xFF1D4ED8),
    Color(0xFF2563EB),
    Color(0xFF38BDF8),
    Color(0xFF93C5FD),
  ];
  static const _deep = Color(0xFF2563EB);
  static const _light = Color(0xFF38BDF8);

  double get _t => still ? 0 : time.value;

  static double _out(double v) => 1 - math.pow(1 - v, 3).toDouble();
  static double _in(double v) => v * v * v;
  static double _back(double v) {
    const c = 1.3;
    return 1 + (c + 1) * math.pow(v - 1, 3) + c * math.pow(v - 1, 2);
  }

  double _lerp(double a, double b, double v) => a + (b - a) * v;

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    // Just above the system's buttons or gesture strip, where taps are ours.
    final lineY = size.height - bottom - lift;
    final half = lineWidth / 2;
    // Where Home holds the orb, and where it waits while it works.
    final home = Offset(cx, size.height - bottom - 140);
    const homeR = 34.0;
    final act = Offset(cx, lineY - 92);
    const actR = 28.0;
    final p = move.value;

    switch (dock()) {
      case _Dock.hidden:
        return;
      case _Dock.line:
        _line(canvas, cx, lineY, half, 1);
      case _Dock.dropping:
      case _Dock.sinking:
        final from = dock() == _Dock.dropping ? home : act;
        final fromR = dock() == _Dock.dropping ? homeR : actR;
        final blue0 = dock() == _Dock.dropping ? 0.0 : 1.0;
        if (p < 0.55) {
          final q = _in(p / 0.55);
          final r = _lerp(fromR, 14, q);
          _blob(
            canvas,
            Offset(cx, _lerp(from.dy, lineY - 10, q)),
            r,
            r * (1 + 0.25 * q),
            _lerp(blue0, 1, q),
          );
        } else {
          final q = _out((p - 0.55) / 0.45);
          _ripple(canvas, cx, lineY, half, q);
          _blob(
            canvas,
            Offset(cx, _lerp(lineY - 10, lineY, q)),
            _lerp(14, half, q),
            _lerp(17, 1.5, q),
            1,
          );
          _line(canvas, cx, lineY, half * q, q);
        }
      case _Dock.rising:
        final q = _back(p);
        final gone = math.min(1.0, p / 0.4);
        _line(canvas, cx, lineY, half * (1 - gone), 1 - gone);
        _blob(
          canvas,
          Offset(cx, _lerp(lineY, act.dy, q)),
          _lerp(half, actR, _out(p)),
          _lerp(1.5, actR, _out(p)),
          1,
        );
      case _Dock.leaving:
        _line(canvas, cx, lineY, half * (1 - _out(p)), 1 - p);
    }
  }

  /// The orb: a waving blob, its colours turning blue as it nears the pill.
  void _blob(Canvas canvas, Offset c, double rx, double ry, double blue) {
    final t = _t;
    final path = Path();
    const n = 80;
    for (var i = 0; i <= n; i++) {
      final a = i / n * 2 * math.pi;
      final w =
          math.sin(a * 3 + t * 1.6) * 0.5 +
          math.sin(a * 5 - t * 2.2 + 1.3) * 0.3 +
          math.sin(a * 2 + t) * 0.2;
      final k = 1 + 0.05 * w * math.min(1, ry / 12);
      final pt = c + Offset(math.cos(a) * rx * k, math.sin(a) * ry * k);
      i == 0 ? path.moveTo(pt.dx, pt.dy) : path.lineTo(pt.dx, pt.dy);
    }
    path.close();
    final c1 = Color.lerp(colors[0], _deep, blue)!;
    final c2 = Color.lerp(
      colors.length > 1 ? colors[1] : colors[0],
      _light,
      blue,
    )!;
    final rect = Rect.fromCircle(center: c, radius: math.max(rx, ry) * 1.2);
    canvas.drawPath(
      path,
      Paint()
        ..color = c1.withValues(alpha: 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14),
    );
    canvas.drawPath(
      path,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.35, -0.4),
          colors: [Colors.white.withValues(alpha: 0.55), c2, c1],
          stops: const [0, 0.3, 1],
        ).createShader(rect),
    );
  }

  /// The pill: blue light flowing slowly along it, a soft glint drifting
  /// side to side, the glow breathing.
  void _line(Canvas canvas, double cx, double y, double half, double alpha) {
    if (half < 1 || alpha <= 0) return;
    final t = _t;
    final breathe = 0.5 + 0.5 * math.sin(t * 0.7);
    final rect = Rect.fromLTRB(cx - half, y - 1.5, cx + half, y + 1.5);
    final pill = RRect.fromRectAndRadius(rect, const Radius.circular(1.5));
    canvas.drawRRect(
      pill.inflate(2),
      Paint()
        ..color = _deep.withValues(alpha: alpha * (0.35 + 0.25 * breathe))
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 6 + 4 * breathe),
    );
    final shift = (t * 0.06) % 1;
    canvas.drawRRect(
      pill,
      Paint()
        ..shader = LinearGradient(
          colors: [..._blues, _blues[2], _blues[1], _blues[0]],
          tileMode: TileMode.repeated,
          transform: _Slide(shift),
        ).createShader(rect)
        ..color = Colors.white.withValues(alpha: alpha * (0.8 + 0.2 * breathe)),
    );
    final gx = cx - half + (math.sin(t * 0.45) + 1) / 2 * half * 2;
    canvas.drawCircle(
      Offset(gx, y),
      14,
      Paint()
        ..color = const Color(0xFFBFDBFE).withValues(alpha: alpha * 0.55)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
  }

  void _ripple(Canvas canvas, double cx, double y, double half, double q) {
    if (q >= 1) return;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(cx, y),
        width: half * 2 * (0.5 + q * 0.7),
        height: 6 + q * 14,
      ),
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = const Color(0xFF60A5FA).withValues(alpha: 0.5 * (1 - q)),
    );
  }

  @override
  bool shouldRepaint(_DockPainter old) =>
      old.colors != colors ||
      old.lineWidth != lineWidth ||
      old.bottom != bottom ||
      old.still != still;
}

/// Moves a gradient along its own length (a fraction of it).
class _Slide extends GradientTransform {
  const _Slide(this.fraction);
  final double fraction;

  @override
  Matrix4 transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(bounds.width * fraction, 0, 0);
}
