import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter, PointMode;

import 'package:cockpit_ui/cockpit_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:image_picker/image_picker.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../application/ink_sync.dart';
import '../../data/api/notes_api_client.dart';
import '../../domain/ink_controller.dart';
import '../../domain/ink_models.dart';
import '../../domain/notes_controller.dart';

/// Panel 6 — Magic Pencil Canvas. A real vector-ink surface: draw, highlight,
/// erase, lasso-select, add shapes/text across multiple pages; a separate
/// recognition + AI layer never touches the original ink (spec §3).
class MagicPencilWorkspace extends StatelessWidget {
  const MagicPencilWorkspace({
    super.key,
    required this.ink,
    required this.notes,
    required this.workspaceToggle,
    required this.onSwitchToTypewriter,
  });

  final InkController ink;
  final NotesController notes;
  final Widget workspaceToggle;
  final VoidCallback onSwitchToTypewriter;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final width = MediaQuery.sizeOf(context).width;
    final desktop = width >= 1000;
    // A phone: the toolbar scrolls sideways and the page rail is left out.
    final phone = width < 600;
    return AnimatedBuilder(
      animation: ink,
      builder: (context, _) {
        return Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(CockpitSpacing.md),
              child: Center(child: workspaceToggle),
            ),
            _PencilToolbar(ink: ink, compact: phone),
            Divider(height: 1, color: scheme.outlineVariant),
            Expanded(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!phone) ...[
                    _PageRail(ink: ink),
                    VerticalDivider(width: 1, color: scheme.outlineVariant),
                  ],
                  Expanded(
                    child: _InkCanvas(
                      ink: ink,
                      notes: notes,
                      onSwitchToTypewriter: onSwitchToTypewriter,
                    ),
                  ),
                  if (desktop) ...[
                    VerticalDivider(width: 1, color: scheme.outlineVariant),
                    SizedBox(
                      width: 300,
                      child: _RecognitionPanel(
                        ink: ink,
                        notes: notes,
                        onSwitchToTypewriter: onSwitchToTypewriter,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

// ===========================================================================
// Toolbar
// ===========================================================================
class _PencilToolbar extends StatelessWidget {
  const _PencilToolbar({required this.ink, this.compact = false});
  final InkController ink;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    Widget tool(InkTool t) {
      final selected = ink.tool == t;
      return IconButton(
        visualDensity: VisualDensity.compact,
        isSelected: selected,
        onPressed: () => ink.setTool(t),
        style: IconButton.styleFrom(
          backgroundColor:
              selected ? scheme.primary.withValues(alpha: 0.14) : null,
          foregroundColor: selected ? scheme.primary : scheme.onSurfaceVariant,
        ),
        icon: Icon(t.icon, size: 20),
      );
    }

    Widget sep() => Container(
          width: 1,
          height: 20,
          margin: const EdgeInsets.symmetric(horizontal: CockpitSpacing.xs),
          color: scheme.outlineVariant,
        );

    final row = Row(
        mainAxisSize: compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          tool(InkTool.pen),
          tool(InkTool.pencil),
          tool(InkTool.highlighter),
          tool(InkTool.eraser),
          tool(InkTool.lasso),
          sep(),
          tool(InkTool.rect),
          tool(InkTool.circle),
          tool(InkTool.text),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () {},
            icon: Icon(Icons.image_outlined,
                size: 20, color: scheme.onSurfaceVariant),
          ),
          tool(InkTool.line),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: () {},
            icon: Icon(Icons.functions_rounded,
                size: 20, color: scheme.onSurfaceVariant),
          ),
          sep(),
          _ColorButton(ink: ink),
          _WidthButton(ink: ink),
          sep(),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: ink.canUndo ? ink.undo : null,
            icon: Icon(Icons.undo_rounded,
                size: 20,
                color: ink.canUndo ? scheme.onSurfaceVariant : scheme.outlineVariant),
          ),
          IconButton(
            visualDensity: VisualDensity.compact,
            onPressed: ink.canRedo ? ink.redo : null,
            icon: Icon(Icons.redo_rounded,
                size: 20,
                color: ink.canRedo ? scheme.onSurfaceVariant : scheme.outlineVariant),
          ),
          if (compact) const SizedBox(width: CockpitSpacing.md) else const Spacer(),
          OutlinedButton.icon(
            onPressed: ink.addPage,
            style: OutlinedButton.styleFrom(
              visualDensity: VisualDensity.compact,
              side: BorderSide(color: scheme.outlineVariant),
            ),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text('Add Page'),
          ),
          const SizedBox(width: CockpitSpacing.sm),
          _PageMenu(ink: ink),
        ],
      );
    return Container(
      padding: const EdgeInsets.symmetric(
          horizontal: CockpitSpacing.md, vertical: CockpitSpacing.xs),
      child: compact ? SingleChildScrollView(scrollDirection: Axis.horizontal, child: row) : row,
    );
  }
}

class _ColorButton extends StatelessWidget {
  const _ColorButton({required this.ink});
  final InkController ink;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopupMenuButton<Color>(
      tooltip: 'Color',
      onSelected: ink.setColor,
      itemBuilder: (context) => [
        for (final c in InkController.palette)
          PopupMenuItem(
            value: c,
            height: 40,
            child: Row(
              children: [
                Container(
                  width: 18,
                  height: 18,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                ),
                const SizedBox(width: CockpitSpacing.md),
                Text(_name(c)),
              ],
            ),
          ),
      ],
      child: Padding(
        padding: const EdgeInsets.all(CockpitSpacing.sm),
        child: Container(
          width: 20,
          height: 20,
          decoration: BoxDecoration(
            color: ink.color,
            shape: BoxShape.circle,
            border: Border.all(color: scheme.outlineVariant),
          ),
        ),
      ),
    );
  }

  static String _name(Color c) {
    if (c == InkController.palette[0]) return 'Ink';
    if (c == InkController.palette[1]) return 'Blue';
    if (c == InkController.palette[2]) return 'Red';
    if (c == InkController.palette[3]) return 'Green';
    return 'Gold';
  }
}

class _WidthButton extends StatelessWidget {
  const _WidthButton({required this.ink});
  final InkController ink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopupMenuButton<double>(
      tooltip: 'Stroke width',
      onSelected: ink.setWidth,
      itemBuilder: (context) => [
        for (final w in InkController.widths)
          PopupMenuItem(value: w, height: 40, child: Text('${w.toInt()} px')),
      ],
      child: Padding(
        padding: const EdgeInsets.symmetric(
            horizontal: CockpitSpacing.sm, vertical: CockpitSpacing.xs),
        child: Row(
          children: [
            Text('${ink.width.toInt()}', style: theme.textTheme.labelLarge),
            const Icon(Icons.arrow_drop_down_rounded),
          ],
        ),
      ),
    );
  }
}

class _PageMenu extends StatelessWidget {
  const _PageMenu({required this.ink});
  final InkController ink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PopupMenuButton<String>(
      tooltip: 'Pages & background',
      onSelected: (v) {
        if (v.startsWith('bg:')) {
          ink.setBackground(PaperBackground.values.byName(v.substring(3)));
        } else if (v.startsWith('pg:')) {
          ink.setPage(int.parse(v.substring(3)));
        }
      },
      itemBuilder: (context) => [
        for (var i = 0; i < ink.pageCount; i++)
          PopupMenuItem(value: 'pg:$i', height: 38, child: Text('Page ${i + 1}')),
        const PopupMenuDivider(),
        for (final bg in PaperBackground.values)
          PopupMenuItem(
            value: 'bg:${bg.name}',
            height: 38,
            child: Row(
              children: [
                Icon(
                    ink.page.background == bg
                        ? Icons.radio_button_checked_rounded
                        : Icons.radio_button_unchecked_rounded,
                    size: 16),
                const SizedBox(width: CockpitSpacing.sm),
                Text(bg.label),
              ],
            ),
          ),
      ],
      child: Container(
        padding: const EdgeInsets.symmetric(
            horizontal: CockpitSpacing.md, vertical: CockpitSpacing.xs),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(CockpitRadii.sm),
          border: Border.all(color: scheme.outlineVariant),
        ),
        child: Row(
          children: [
            Text('Page ${ink.pageIndex + 1} of ${ink.pageCount}',
                style: theme.textTheme.labelLarge),
            const Icon(Icons.arrow_drop_down_rounded),
          ],
        ),
      ),
    );
  }
}

// ===========================================================================
// Page rail (thumbnails)
// ===========================================================================
class _PageRail extends StatelessWidget {
  const _PageRail({required this.ink});
  final InkController ink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      width: 116,
      color: scheme.surface,
      child: ListView.builder(
        padding: const EdgeInsets.all(CockpitSpacing.sm),
        itemCount: ink.pageCount,
        itemBuilder: (context, i) {
          final selected = i == ink.pageIndex;
          final p = ink.pages[i];
          return Padding(
            padding: const EdgeInsets.only(bottom: CockpitSpacing.md),
            child: Column(
              children: [
                InkWell(
                  onTap: () => ink.setPage(i),
                  child: Container(
                    height: 92,
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerLowest,
                      borderRadius: BorderRadius.circular(CockpitRadii.sm),
                      border: Border.all(
                        color: selected ? scheme.primary : scheme.outlineVariant,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: CustomPaint(
                      painter: _ThumbPainter(p),
                      child: const SizedBox.expand(),
                    ),
                  ),
                ),
                const SizedBox(height: CockpitSpacing.xs),
                Text('${i + 1}',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: selected ? scheme.primary : scheme.onSurfaceVariant,
                      fontWeight: selected ? FontWeight.w700 : null,
                    )),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ThumbPainter extends CustomPainter {
  _ThumbPainter(this.page, {this.pageWidth = 1000, this.dark = false});
  final InkPage page;

  /// The page's width on screen, so the thumbnail shows it whole.
  final double pageWidth;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / pageWidth);
    for (final s in page.strokes) {
      _paintStroke(canvas, s, thumbnail: true, dark: dark);
    }
  }

  @override
  bool shouldRepaint(covariant _ThumbPainter old) => true;
}

// ===========================================================================
// Canvas
// ===========================================================================
class _InkCanvas extends StatefulWidget {
  const _InkCanvas({
    required this.ink,
    required this.notes,
    required this.onSwitchToTypewriter,
    this.onFormula,
    this.onAskAi,
    this.snapHighlight,
    this.pageImage,
  });
  final InkController ink;

  /// The picture under a photo or PDF page's ink.
  final Widget Function(InkPage page)? pageImage;

  /// Reads the selection as a formula (a saved page only).
  final ValueChanged<List<Stroke>>? onFormula;

  /// Asks AI about the selection (a saved page only).
  final VoidCallback? onAskAi;

  /// Lays a finished highlighter stroke along the line it covers.
  final Stroke Function(Stroke)? snapHighlight;
  final NotesController notes;
  final VoidCallback onSwitchToTypewriter;

  @override
  State<_InkCanvas> createState() => _InkCanvasState();
}

class _InkCanvasState extends State<_InkCanvas> with SingleTickerProviderStateMixin {
  // A highlighter stroke settling onto its line: the drawn points ease into
  // the neat band, then the band is kept.
  late final AnimationController _settle = AnimationController(vsync: this, duration: const Duration(milliseconds: 520))
    ..addListener(() => setState(() {}))
    ..addStatusListener((s) {
      if (s == AnimationStatus.completed) _settled();
    });
  List<Offset> _settleFrom = const [], _settleTo = const [];
  double _settleFromWidth = 0;
  Stroke? _settling;

  @override
  void dispose() {
    if (_settling != null) ink.addStroke(_settling!);
    _settle.dispose();
    super.dispose();
  }

  void _settled() {
    final s = _settling;
    _settling = null;
    if (s != null) ink.addStroke(s);
  }

  /// [n] points evenly spaced along [pts].
  static List<Offset> _resample(List<Offset> pts, int n) {
    if (pts.length < 2) return List.filled(n, pts.isEmpty ? Offset.zero : pts.first);
    final seg = <double>[0];
    for (var i = 1; i < pts.length; i++) {
      seg.add(seg.last + (pts[i] - pts[i - 1]).distance);
    }
    final total = seg.last;
    var j = 1;
    return [
      for (var k = 0; k < n; k++)
        () {
          final d = total * k / (n - 1);
          while (j < pts.length - 1 && seg[j] < d) {
            j++;
          }
          final span = seg[j] - seg[j - 1];
          final t = span == 0 ? 0.0 : ((d - seg[j - 1]) / span).clamp(0.0, 1.0);
          return Offset.lerp(pts[j - 1], pts[j], t)!;
        }(),
    ];
  }

  /// The settling stroke at this moment, for the painter.
  List<Offset> get _settleNow {
    final t = Curves.easeOutCubic.transform(_settle.value);
    return [for (var i = 0; i < _settleFrom.length; i++) Offset.lerp(_settleFrom[i], _settleTo[i], t)!];
  }

  void _addHighlight(Stroke drawn) {
    final snapped = widget.snapHighlight?.call(drawn) ?? drawn;
    if (identical(snapped, drawn)) {
      ink.addStroke(drawn);
      return;
    }
    if (_settling != null) _settled();
    HapticFeedback.selectionClick();
    const n = 32;
    _settleFrom = _resample(drawn.points, n);
    _settleTo = _resample(snapped.points, n);
    // Keep the direction it was drawn in.
    if ((_settleFrom.first - _settleTo.last).distance < (_settleFrom.first - _settleTo.first).distance) {
      _settleTo = _settleTo.reversed.toList();
    }
    _settleFromWidth = drawn.width;
    _settling = snapped;
    _settle.forward(from: 0);
  }
  // The finger that draws; a second finger means a pinch, not a stroke.
  final Set<int> _fingers = {};
  int? _drawer;
  List<Offset> _current = [];
  List<double> _pressures = [];
  List<Offset> _lasso = [];
  Offset? _shapeStart;
  Offset? _moveAnchor;

  InkController get ink => widget.ink;

  double _pressure(double raw) => raw <= 0 ? 1.0 : raw.clamp(0.1, 1.0);

  void _pointerDown(PointerDownEvent e) {
    _fingers.add(e.pointer);
    if (_fingers.length > 1) {
      // Pinch: drop the stroke the first finger began.
      _drawer = null;
      setState(() {
        _current = [];
        _pressures = [];
        _lasso = [];
        _shapeStart = null;
      });
      return;
    }
    _drawer = e.pointer;
    _down(e);
  }

  void _pointerMove(PointerMoveEvent e) {
    if (e.pointer == _drawer) _move(e);
  }

  void _pointerUp(PointerUpEvent e) {
    _fingers.remove(e.pointer);
    if (e.pointer != _drawer) return;
    _drawer = null;
    _up(e);
  }

  void _pointerCancel(PointerCancelEvent e) {
    _fingers.remove(e.pointer);
    if (e.pointer != _drawer) return;
    _drawer = null;
    setState(() {
      _current = [];
      _pressures = [];
      _lasso = [];
      _shapeStart = null;
    });
  }

  void _down(PointerDownEvent e) {
    final p = e.localPosition;
    final pr = _pressure(e.pressure);
    switch (ink.tool) {
      case InkTool.pen:
      case InkTool.pencil:
      case InkTool.highlighter:
        ink.beginEdit();
        setState(() {
          _current = [p];
          _pressures = [pr];
        });
      case InkTool.eraser:
        ink.beginEdit();
        ink.eraseAt(p);
      case InkTool.lasso:
        setState(() => _lasso = [p]);
      case InkTool.rect:
      case InkTool.circle:
      case InkTool.line:
        ink.beginEdit();
        setState(() {
          _shapeStart = p;
          _current = [p, p];
        });
      case InkTool.text:
        _addText(p);
      case InkTool.pointer:
        final b = ink.selectionBounds;
        if (b != null && b.contains(p)) {
          _moveAnchor = p;
        } else {
          ink.clearSelection();
        }
    }
  }

  void _move(PointerMoveEvent e) {
    final p = e.localPosition;
    final pr = _pressure(e.pressure);
    switch (ink.tool) {
      case InkTool.pen:
      case InkTool.pencil:
      case InkTool.highlighter:
        setState(() {
          _current.add(p);
          _pressures.add(pr);
        });
      case InkTool.eraser:
        ink.eraseAt(p);
      case InkTool.lasso:
        setState(() => _lasso.add(p));
      case InkTool.rect:
      case InkTool.circle:
      case InkTool.line:
        setState(() => _current = [_shapeStart!, p]);
      case InkTool.pointer:
        if (_moveAnchor != null) {
          ink.moveSelection(p - _moveAnchor!);
          _moveAnchor = p;
        }
      case InkTool.text:
        break;
    }
  }

  void _up(PointerUpEvent e) {
    switch (ink.tool) {
      case InkTool.highlighter:
        if (_current.length > 1) _addHighlight(_stroke(_current, _pressures, ink.tool));
        setState(() {
          _current = [];
          _pressures = [];
        });
      case InkTool.pen:
      case InkTool.pencil:
        if (_current.length > 1) {
          ink.addStroke(_stroke(_current, _pressures, ink.tool));
        }
        setState(() {
          _current = [];
          _pressures = [];
        });
      case InkTool.rect:
      case InkTool.circle:
      case InkTool.line:
        if (_shapeStart != null && _current.length == 2) {
          ink.addStroke(_stroke(_current, const [1, 1], ink.tool));
        }
        setState(() {
          _shapeStart = null;
          _current = [];
        });
      case InkTool.lasso:
        ink.applyLasso(_lasso);
        if (ink.hasSelection) HapticFeedback.mediumImpact();
        setState(() => _lasso = []);
      case InkTool.pointer:
        _moveAnchor = null;
      case InkTool.eraser:
      case InkTool.text:
        break;
    }
  }

  Stroke _stroke(List<Offset> pts, List<double> pr, InkTool t) => Stroke(
        id: ink.newStrokeId(),
        tool: t,
        points: List.of(pts),
        pressures: List.of(pr),
        color: ink.color,
        width: ink.width,
        pageId: ink.page.id,
        audioTimestamp: ink.nextAudioTime(),
      );

  Future<void> _addText(Offset at) async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Text box'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Type text…'),
          onSubmitted: (v) => Navigator.of(context).pop(v),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel')),
          FilledButton(
              onPressed: () => Navigator.of(context).pop(controller.text),
              child: const Text('Add')),
        ],
      ),
    );
    if (text != null && text.trim().isNotEmpty) ink.addText(at, text);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sel = ink.selectionBounds;
    final picture = ink.page.hasImage ? widget.pageImage?.call(ink.page) : null;
    return ClipRect(
      child: Stack(
        children: [
          if (picture != null)
            Positioned.fill(
              child: ColoredBox(
                color: scheme.surfaceContainerLowest,
                child: IgnorePointer(child: picture),
              ),
            ),
          Positioned.fill(
            child: Listener(
              behavior: HitTestBehavior.opaque,
              onPointerDown: _pointerDown,
              onPointerMove: _pointerMove,
              onPointerUp: _pointerUp,
              onPointerCancel: _pointerCancel,
              child: MouseRegion(
                cursor: ink.tool == InkTool.pointer
                    ? SystemMouseCursors.grab
                    : SystemMouseCursors.precise,
                child: CustomPaint(
                  painter: _InkPainter(
                    page: ink.page,
                    current: _settling != null ? _settleNow : _current,
                    currentTool: _settling != null ? InkTool.highlighter : ink.tool,
                    currentColor: _settling?.color ?? ink.color,
                    currentWidth: _settling != null
                        ? _settleFromWidth + (_settling!.width - _settleFromWidth) * Curves.easeOutCubic.transform(_settle.value)
                        : ink.width,
                    lasso: _lasso,
                    selectionBounds: sel,
                    selectedIds: ink.selected,
                    surface: scheme.surfaceContainerLowest,
                    grid: scheme.outlineVariant,
                    accent: scheme.primary,
                    paper: picture == null,
                    // A picture is light whatever the theme; paper follows it.
                    dark: picture == null && Theme.of(context).brightness == Brightness.dark,
                  ),
                  child: const SizedBox.expand(),
                ),
              ),
            ),
          ),
          // Lasso context menu + source chips (spec §8).
          if (sel != null && ink.live)
            Positioned(
              left: sel.left.clamp(0, 10000),
              top: (sel.top - 52).clamp(0, 10000),
              child: _LiveLassoMenu(ink: ink, onFormula: widget.onFormula, onAskAi: widget.onAskAi),
            ),
          if (sel != null && !ink.live) ...[
            Positioned(
              left: sel.left.clamp(0, 10000),
              top: (sel.top - 52).clamp(0, 10000),
              child: _LassoMenu(
                ink: ink,
                notes: widget.notes,
                onSwitchToTypewriter: widget.onSwitchToTypewriter,
              ),
            ),
            Positioned(
              left: (sel.right + 8).clamp(0, 10000),
              top: sel.top.clamp(0, 10000),
              child: const _SelectionChips(),
            ),
          ],
          // "Original Ink Preserved" (spec §3).
          if (!ink.live)
          Positioned(
            left: CockpitSpacing.md,
            bottom: CockpitSpacing.md,
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: CockpitSpacing.md, vertical: CockpitSpacing.sm),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(CockpitRadii.pill),
                border: Border.all(
                    color: Theme.of(context).colorScheme.outlineVariant),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.verified_user_rounded,
                      size: 16, color: CockpitColors.brand.success),
                  const SizedBox(width: CockpitSpacing.sm),
                  Text('Original Ink Preserved',
                      style: Theme.of(context).textTheme.labelMedium),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// The lasso on a saved page: what's real for a selection.
class _LiveLassoMenu extends StatelessWidget {
  const _LiveLassoMenu({required this.ink, this.onFormula, this.onAskAi});
  final InkController ink;
  final ValueChanged<List<Stroke>>? onFormula;
  final VoidCallback? onAskAi;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget action(IconData icon, String tip, VoidCallback onTap) => IconButton(
          tooltip: tip,
          visualDensity: VisualDensity.compact,
          icon: Icon(icon, size: 19),
          onPressed: () {
            HapticFeedback.selectionClick();
            onTap();
          },
        );
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(CockpitRadii.pill),
      color: scheme.surface,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (onFormula != null)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: TextButton.icon(
                onPressed: () {
                  HapticFeedback.selectionClick();
                  onFormula!(ink.selectedStrokes);
                },
                icon: const Icon(Icons.functions_rounded, size: 18),
                label: const Text('Read as formula'),
              ),
            ),
          if (onAskAi != null)
            TextButton.icon(
              onPressed: () {
                HapticFeedback.selectionClick();
                onAskAi!();
              },
              style: TextButton.styleFrom(foregroundColor: const Color(0xFFE8B84B)),
              icon: const Icon(Icons.auto_awesome_rounded, size: 17),
              label: const Text('Ask Octo'),
            ),
          action(Icons.copy_rounded, 'Duplicate', ink.duplicateSelection),
          action(Icons.delete_outline_rounded, 'Delete', ink.deleteSelection),
          action(Icons.close_rounded, 'Done', ink.clearSelection),
        ],
      ),
    );
  }
}

class _LassoMenu extends StatelessWidget {
  const _LassoMenu({
    required this.ink,
    required this.notes,
    required this.onSwitchToTypewriter,
  });
  final InkController ink;
  final NotesController notes;
  final VoidCallback onSwitchToTypewriter;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget action(IconData icon, String label, VoidCallback onTap) => InkWell(
          borderRadius: BorderRadius.circular(CockpitRadii.sm),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: CockpitSpacing.sm, vertical: CockpitSpacing.xs),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 15, color: scheme.onSurfaceVariant),
                const SizedBox(width: CockpitSpacing.xs),
                Text(label, style: theme.textTheme.labelMedium),
              ],
            ),
          ),
        );
    return Material(
      elevation: 3,
      borderRadius: BorderRadius.circular(CockpitRadii.md),
      color: scheme.surface,
      child: Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(CockpitRadii.md),
          border: Border.all(color: scheme.outlineVariant),
        ),
        padding: const EdgeInsets.all(CockpitSpacing.xxs),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            action(Icons.lightbulb_outline_rounded, 'Explain',
                ink.requestAiExplain),
            action(Icons.open_in_full_rounded, 'Expand', ink.requestAiExplain),
            action(Icons.text_fields_rounded, 'Convert to Text', () {
              final text = ink.convertSelectionToText();
              notes.addConvertedFromInk(text,
                  backlink: 'Page ${ink.pageIndex + 1} · 18:32');
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  behavior: SnackBarBehavior.floating,
                  content: Text('Converted "$text" → Typewriter'),
                ),
              );
            }),
            PopupMenuButton<String>(
              tooltip: 'More',
              icon: Icon(Icons.more_vert_rounded,
                  size: 18, color: scheme.onSurfaceVariant),
              onSelected: (v) {
                switch (v) {
                  case 'duplicate':
                    ink.duplicateSelection();
                  case 'delete':
                    ink.deleteSelection();
                  case 'study':
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text('Added to Study Studio selection'),
                      ),
                    );
                  case 'timestamp':
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        behavior: SnackBarBehavior.floating,
                        content: Text('Linked to transcript 18:32'),
                      ),
                    );
                }
              },
              itemBuilder: (context) => const [
                PopupMenuItem(value: 'duplicate', child: Text('Duplicate')),
                PopupMenuItem(value: 'timestamp', child: Text('Link Timestamp')),
                PopupMenuItem(
                    value: 'study', child: Text('Add to Study Studio')),
                PopupMenuItem(value: 'delete', child: Text('Delete')),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectionChips extends StatelessWidget {
  const _SelectionChips();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget chip(Widget child, Color border) => Container(
          margin: const EdgeInsets.only(bottom: CockpitSpacing.xs),
          padding: const EdgeInsets.symmetric(
              horizontal: CockpitSpacing.sm, vertical: 2),
          decoration: BoxDecoration(
            color: scheme.surface,
            borderRadius: BorderRadius.circular(CockpitRadii.sm),
            border: Border.all(color: border),
          ),
          child: child,
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        chip(
          Text('18:32',
              style: theme.textTheme.labelSmall
                  ?.copyWith(color: scheme.primary, fontWeight: FontWeight.w700)),
          scheme.primary.withValues(alpha: 0.4),
        ),
        chip(
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.link_rounded, size: 12, color: scheme.onSurfaceVariant),
              const SizedBox(width: 3),
              Text('Week 4 Slides · Slide 7',
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
          scheme.outlineVariant,
        ),
      ],
    );
  }
}

// ===========================================================================
// Painter
// ===========================================================================
class _InkPainter extends CustomPainter {
  _InkPainter({
    required this.page,
    required this.current,
    required this.currentTool,
    required this.currentColor,
    required this.currentWidth,
    required this.lasso,
    required this.selectionBounds,
    required this.selectedIds,
    required this.surface,
    required this.grid,
    required this.accent,
    this.paper = true,
    this.dark = false,
  });

  /// Paint the paper; false when a picture lies under the ink.
  final bool paper;

  /// The page is dark: near-black ink shows light.
  final bool dark;
  final InkPage page;
  final List<Offset> current;
  final InkTool currentTool;
  final Color currentColor;
  final double currentWidth;
  final List<Offset> lasso;
  final Rect? selectionBounds;
  final Set<String> selectedIds;
  final Color surface;
  final Color grid;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (paper) {
      canvas.drawRect(Offset.zero & size, Paint()..color = surface);
      _paintBackground(canvas, size);
    }

    for (final s in page.strokes) {
      _paintStroke(canvas, s, dark: dark);
      if (selectedIds.contains(s.id)) {
        canvas.drawRect(
          s.bounds,
          Paint()
            ..color = accent.withValues(alpha: 0.06)
            ..style = PaintingStyle.fill,
        );
      }
    }

    if (current.isNotEmpty) {
      _paintStroke(
        canvas,
        Stroke(
          id: '_cur',
          tool: currentTool,
          points: current,
          pressures: const [],
          color: currentColor,
          width: currentWidth,
          pageId: page.id,
        ),
        dark: dark,
      );
    }

    if (lasso.length > 1) {
      _paintDashedPath(canvas, lasso, accent);
    }

    if (selectionBounds != null) {
      _paintDashedRect(canvas, selectionBounds!, accent);
    }
  }

  void _paintBackground(Canvas canvas, Size size) {
    final dot = Paint()..color = grid;
    switch (page.background) {
      case PaperBackground.blank:
        break;
      case PaperBackground.dotted:
        for (double y = 24; y < size.height; y += 24) {
          for (double x = 24; x < size.width; x += 24) {
            canvas.drawCircle(Offset(x, y), 1, dot);
          }
        }
      case PaperBackground.grid:
        final p = Paint()
          ..color = grid
          ..strokeWidth = 0.5;
        for (double x = 24; x < size.width; x += 24) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), p);
        }
        for (double y = 24; y < size.height; y += 24) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
        }
      case PaperBackground.lined:
        final p = Paint()
          ..color = grid
          ..strokeWidth = 0.5;
        for (double y = 40; y < size.height; y += 32) {
          canvas.drawLine(Offset(0, y), Offset(size.width, y), p);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _InkPainter old) => true;
}

/// Ink as it shows on the page: on a dark page the near-black ink is drawn
/// light (as its colour dot shows it); the stored colour never changes.
Color _inkOn(Color c, bool dark) => dark && c.computeLuminance() < 0.05 ? const Color(0xFFECEDED) : c;

/// Shared stroke rendering (used by canvas + thumbnails). [dark]: the page
/// is dark.
void _paintStroke(Canvas canvas, Stroke stroke, {bool thumbnail = false, bool dark = false}) {
  final s = dark && stroke.color.computeLuminance() < 0.05 && !stroke.isQuote
      ? Stroke(
          id: stroke.id,
          tool: stroke.tool,
          points: stroke.points,
          pressures: stroke.pressures,
          color: _inkOn(stroke.color, true),
          width: stroke.width,
          pageId: stroke.pageId,
          text: stroke.text,
        )
      : stroke;
  if (s.isQuote) {
    final at = s.points.isNotEmpty ? s.points.first : Offset.zero;
    final tp = quotePainter(s);
    canvas.drawLine(
      at.translate(-quoteRuleGap, 3),
      at.translate(-quoteRuleGap, tp.height - 3),
      Paint()
        ..color = const Color(0xFFE8B84B)
        ..strokeWidth = 2,
    );
    tp.paint(canvas, at);
    tp.dispose();
    return;
  }
  if (s.tool == InkTool.text) {
    final tp = TextPainter(
      text: TextSpan(
        text: s.text ?? '',
        style: TextStyle(
          color: s.color,
          fontSize: thumbnail ? 22 : 22,
          fontWeight: FontWeight.w500,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: 900);
    tp.paint(canvas, s.points.isNotEmpty ? s.points.first : Offset.zero);
    return;
  }

  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;

  switch (s.tool) {
    case InkTool.highlighter:
      // Multiply darkens; on a dark page that hides the marker, so it lies
      // over the ink there instead.
      paint
        ..color = s.color.withValues(alpha: dark ? 0.38 : 0.30)
        ..strokeWidth = s.width * 5
        ..blendMode = dark ? BlendMode.srcOver : BlendMode.multiply;
    case InkTool.pencil:
      paint
        ..color = s.color.withValues(alpha: 0.8)
        ..strokeWidth = s.width * 0.9;
    default:
      paint
        ..color = s.color
        ..strokeWidth = s.width * 1.2;
  }

  if (s.tool == InkTool.rect && s.points.length == 2) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
          Rect.fromPoints(s.points[0], s.points[1]), const Radius.circular(6)),
      paint,
    );
    return;
  }
  if (s.tool == InkTool.circle && s.points.length == 2) {
    canvas.drawOval(Rect.fromPoints(s.points[0], s.points[1]), paint);
    return;
  }
  if (s.tool == InkTool.line && s.points.length == 2) {
    canvas.drawLine(s.points[0], s.points[1], paint);
    return;
  }

  if (s.points.length < 2) {
    if (s.points.isNotEmpty) {
      canvas.drawPoints(PointMode.points, s.points,
          paint..strokeCap = StrokeCap.round);
    }
    return;
  }
  final path = Path()..moveTo(s.points.first.dx, s.points.first.dy);
  for (var i = 1; i < s.points.length; i++) {
    final prev = s.points[i - 1];
    final cur = s.points[i];
    final mid = Offset((prev.dx + cur.dx) / 2, (prev.dy + cur.dy) / 2);
    path.quadraticBezierTo(prev.dx, prev.dy, mid.dx, mid.dy);
  }
  canvas.drawPath(path, paint);
}

void _paintDashedPath(Canvas canvas, List<Offset> pts, Color color) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  for (var i = 1; i < pts.length; i++) {
    if (i.isEven) canvas.drawLine(pts[i - 1], pts[i], paint);
  }
}

void _paintDashedRect(Canvas canvas, Rect r, Color color) {
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.5;
  const dash = 6.0, gap = 4.0;
  void edge(Offset a, Offset b) {
    final total = (b - a).distance;
    final dir = (b - a) / total;
    double d = 0;
    while (d < total) {
      final s = a + dir * d;
      final e = a + dir * math.min(d + dash, total);
      canvas.drawLine(s, e, paint);
      d += dash + gap;
    }
  }

  edge(r.topLeft, r.topRight);
  edge(r.topRight, r.bottomRight);
  edge(r.bottomRight, r.bottomLeft);
  edge(r.bottomLeft, r.topLeft);
}

// ===========================================================================
// Recognition / AI panel (separate layer)
// ===========================================================================
class _RecognitionPanel extends StatefulWidget {
  const _RecognitionPanel({
    required this.ink,
    required this.notes,
    required this.onSwitchToTypewriter,
  });
  final InkController ink;
  final NotesController notes;
  final VoidCallback onSwitchToTypewriter;

  @override
  State<_RecognitionPanel> createState() => _RecognitionPanelState();
}

class _RecognitionPanelState extends State<_RecognitionPanel> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (var i = 0; i < 2; i++)
              Expanded(
                child: InkWell(
                  onTap: () => setState(() => _tab = i),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        vertical: CockpitSpacing.md),
                    child: Column(
                      children: [
                        Text(i == 0 ? 'Recognition' : 'AI',
                            style: theme.textTheme.labelLarge?.copyWith(
                              color: _tab == i
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                              fontWeight: _tab == i
                                  ? FontWeight.w700
                                  : FontWeight.w500,
                            )),
                        const SizedBox(height: CockpitSpacing.xs),
                        Container(
                          height: 2,
                          color:
                              _tab == i ? scheme.primary : Colors.transparent,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
        Divider(height: 1, color: scheme.outlineVariant),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.all(CockpitSpacing.lg),
            children: [
              if (_tab == 0) _recognitionBody(context) else _aiBody(context),
            ],
          ),
        ),
      ],
    );
  }

  Widget _recognitionBody(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = widget.ink;
    final r = ink.recognition;

    if (r == null) {
      return const EmptyState(
        icon: Icons.draw_rounded,
        title: 'Ink Recognition',
        message: 'Lasso-select handwriting to recognize it. Your ink is never '
            'changed.',
      );
    }
    final confColor = r.isHigh
        ? CockpitColors.brand.success
        : r.isMedium
            ? CockpitColors.brand.warning
            : scheme.primary;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(Icons.draw_rounded, size: 18, color: scheme.onSurfaceVariant),
            const SizedBox(width: CockpitSpacing.sm),
            Text('Ink Recognition', style: theme.textTheme.titleSmall),
          ],
        ),
        const SizedBox(height: CockpitSpacing.md),
        if (!ink.recognitionComplete)
          Row(
            children: [
              const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: CockpitSpacing.sm),
              Text('Recognizing…',
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          )
        else ...[
          Text.rich(TextSpan(children: [
            TextSpan(
                text: 'Recognized: ',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant)),
            TextSpan(
                text: r.text,
                style: theme.textTheme.bodyLarge
                    ?.copyWith(fontWeight: FontWeight.w700)),
          ])),
          const SizedBox(height: CockpitSpacing.xs),
          Text('${(r.confidence * 100).round()}% confidence',
              style: theme.textTheme.labelMedium?.copyWith(color: confColor)),
          const SizedBox(height: CockpitSpacing.lg),
          Row(
            children: [
              FilledButton(
                onPressed: ink.confirmRecognition,
                child: const Text('Confirm'),
              ),
              const SizedBox(width: CockpitSpacing.sm),
              OutlinedButton(
                onPressed: () {},
                style: OutlinedButton.styleFrom(
                    side: BorderSide(color: scheme.outline)),
                child: const Text('Correct'),
              ),
            ],
          ),
        ],
        if (ink.aiExplanation != null) ...[
          const SizedBox(height: CockpitSpacing.xl),
          _aiExplanationCard(context),
        ],
      ],
    );
  }

  Widget _aiBody(BuildContext context) {
    final ink = widget.ink;
    if (ink.aiExplanation == null) {
      return EmptyState(
        icon: Icons.auto_awesome_rounded,
        title: 'AI Explanation',
        message: 'Lasso-select ink, then Explain or Expand.',
        action: ink.hasSelection
            ? FilledButton(
                onPressed: ink.requestAiExplain,
                child: const Text('Explain selection'),
              )
            : null,
      );
    }
    return _aiExplanationCard(context);
  }

  Widget _aiExplanationCard(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = widget.ink;
    return Container(
      padding: const EdgeInsets.all(CockpitSpacing.lg),
      decoration: BoxDecoration(
        color: scheme.primary.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(CockpitRadii.md),
        border: Border.all(color: scheme.primary.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 16, color: scheme.primary),
              const SizedBox(width: CockpitSpacing.sm),
              Text('AI Explanation',
                  style: theme.textTheme.titleSmall
                      ?.copyWith(color: scheme.primary)),
            ],
          ),
          const SizedBox(height: CockpitSpacing.xs),
          Text('Based on nearby ink, transcript, and Slide 7',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant)),
          const SizedBox(height: CockpitSpacing.md),
          Text(ink.aiExplanation!, style: theme.textTheme.bodyMedium),
          const SizedBox(height: CockpitSpacing.lg),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () {
                widget.notes.addConvertedFromInk(ink.aiExplanation!,
                    backlink: 'Page ${ink.pageIndex + 1} · 18:32');
                ink.dismissAi();
                _snack(context, 'Added as typed note');
              },
              child: const Text('Add as Typed Note'),
            ),
          ),
          const SizedBox(height: CockpitSpacing.sm),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () {
                widget.notes.addConvertedFromInk(ink.aiExplanation!,
                    backlink: 'Page ${ink.pageIndex + 1} · 18:32');
                ink.dismissAi();
                widget.onSwitchToTypewriter();
              },
              child: const Text('Send to Typewriter'),
            ),
          ),
          const SizedBox(height: CockpitSpacing.sm),
          TextButton.icon(
            onPressed: ink.dismissAi,
            style: TextButton.styleFrom(
                foregroundColor: scheme.onSurfaceVariant),
            icon: const Icon(Icons.cancel_outlined, size: 16),
            label: const Text('Dismiss'),
          ),
        ],
      ),
    );
  }
}

void _snack(BuildContext context, String msg) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
  );
}

// ===========================================================================
// Phone, landscape: tools down the left, colours down the right, the page
// in between (edge to edge, system bars hidden).
// ===========================================================================

/// Magic Pencil for a phone held sideways. [top] floats over the page (who
/// records, the live transcript line).
class PhoneMagicPencil extends StatefulWidget {
  const PhoneMagicPencil({
    super.key,
    required this.ink,
    required this.notes,
    required this.onClose,
    this.top,
    this.sync,
  });

  final InkController ink;

  /// Saves the pages and reads each line; null without a server.
  final InkSync? sync;
  final NotesController notes;
  final VoidCallback onClose;
  final Widget? top;

  @override
  State<PhoneMagicPencil> createState() => _PhoneMagicPencilState();
}

class _PhoneMagicPencilState extends State<PhoneMagicPencil> {
  InkController get ink => widget.ink;
  final _zoom = TransformationController();
  final _ai = GlobalKey<_PencilAiState>();
  int _fingers = 0;
  bool _notesOpen = false;
  int _lineCount = 0;

  void _synced() {
    final n = widget.sync == null ? 0 : widget.sync!.linesOf(ink.page).length;
    // A new line read: a light tap, and the tab's count bumps.
    if (n > _lineCount) HapticFeedback.lightImpact();
    if (mounted) setState(() => _lineCount = n);
  }

  Future<void> _formula(List<Stroke> strokes) async {
    if (strokes.isEmpty) return;
    ink.clearSelection();
    setState(() => _notesOpen = true);
    try {
      await widget.sync!.readFormula(strokes);
      unawaited(HapticFeedback.mediumImpact());
    } on Object catch (e) {
      if (!mounted) return;
      unawaited(HapticFeedback.heavyImpact());
      final msg = e is NotesApiException ? e.message : "Couldn't read that formula.";
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(msg)));
    }
  }

  void _fitPage() {
    HapticFeedback.selectionClick();
    _zoom.value = Matrix4.identity();
  }

  /// What's happening with a picture on its way in, over the page.
  String? _busy;

  void _say(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(behavior: SnackBarBehavior.floating, content: Text(msg)));
  }

  /// "Add page": paper, or a photo or PDF to write on.
  Future<void> _newPage() async {
    HapticFeedback.mediumImpact();
    final sync = widget.sync;
    final kind = await showModalBottomSheet<_NewPage>(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _NewPageSheet(online: sync?.api != null),
    );
    if (kind == null || !mounted) return;
    _fitPage();
    switch (kind) {
      case _NewPage.blank:
        ink.addPage();
      case _NewPage.camera:
      case _NewPage.photos:
        final shot = await ImagePicker().pickImage(
          source: kind == _NewPage.camera ? ImageSource.camera : ImageSource.gallery,
          maxWidth: 2400,
          imageQuality: 85,
        );
        if (shot == null) return;
        final bytes = await shot.readAsBytes();
        if (sync == null) {
          ink.addPage(localImage: bytes);
          return;
        }
        try {
          await sync.addPhotoPage(bytes, filename: shot.name.toLowerCase().endsWith('.png') ? 'page.png' : 'page.jpg');
          unawaited(HapticFeedback.mediumImpact());
        } on Object catch (e) {
          _say(e is NotesApiException ? e.message : "Couldn't keep that photo with the session. It's on this page for now.");
        }
      case _NewPage.pdf:
        if (sync == null) return;
        final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf'], withData: true);
        final file = picked?.files.singleOrNull;
        final bytes = file?.bytes;
        if (file == null || bytes == null) return;
        setState(() => _busy = 'Uploading the PDF…');
        try {
          final n = await sync.addPdfPages(bytes, filename: file.name, onProgress: (s) {
            if (mounted) setState(() => _busy = s);
          });
          unawaited(HapticFeedback.mediumImpact());
          _say(n == 1 ? 'The page is ready to write on.' : '$n pages are ready to write on.');
        } on Object catch (e) {
          unawaited(HapticFeedback.heavyImpact());
          _say(e is NotesApiException ? e.message : '$e'.replaceFirst('Bad state: ', ''));
        } finally {
          if (mounted) setState(() => _busy = null);
        }
    }
  }

  /// The page strip on the left is open; remembered on the phone.
  bool _stripOpen = true;
  static const _stripKey = 'octonotes.pencil.strip';

  /// The page's width on screen, for the thumbnails.
  double _pageWidth = 600;

  Future<void> _loadStrip() async {
    try {
      final open = (await SharedPreferences.getInstance()).getBool(_stripKey);
      if (open != null && mounted) setState(() => _stripOpen = open);
    } on Object {
      // No preferences: open.
    }
  }

  void _toggleStrip() {
    HapticFeedback.selectionClick();
    setState(() => _stripOpen = !_stripOpen);
    unawaited(SharedPreferences.getInstance().then((p) => p.setBool(_stripKey, _stripOpen)).catchError((Object _) => false));
  }

  @override
  void initState() {
    super.initState();
    unawaited(_loadStrip());
    widget.sync?.addListener(_synced);
    ink.addListener(_synced);
    // Turned sideways: a firm tap says "ready to draw".
    HapticFeedback.mediumImpact();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  @override
  void dispose() {
    widget.sync?.removeListener(_synced);
    ink.removeListener(_synced);
    _zoom.dispose();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    super.dispose();
  }

  void _tool(InkTool t) {
    if (ink.tool == t) return;
    HapticFeedback.selectionClick();
    ink.setTool(t);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sync = widget.sync;
    return Scaffold(
      backgroundColor: scheme.surfaceContainerLowest,
      // The keyboard lifts the AI pill; the page stays where it is.
      resizeToAvoidBottomInset: false,
      body: AnimatedBuilder(
        animation: ink,
        builder: (context, _) => SafeArea(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _PageStrip(
                ink: ink,
                sync: sync,
                open: _stripOpen,
                pageWidth: _pageWidth,
                onToggle: _toggleStrip,
                onAdd: _newPage,
                onBack: () {
                  HapticFeedback.lightImpact();
                  widget.onClose();
                },
              ),
              Expanded(
                child: LayoutBuilder(builder: (context, box) {
                  _pageWidth = box.maxWidth;
                  return ClipRRect(
                  borderRadius: BorderRadius.circular(CockpitRadii.lg),
                  child: Stack(
                    children: [
                      Positioned.fill(
                        // One finger draws; two pinch to zoom and move the page.
                        child: Listener(
                          onPointerDown: (_) {
                            _ai.currentState?.collapse();
                            setState(() => _fingers++);
                          },
                          onPointerUp: (_) => setState(() => _fingers = math.max(0, _fingers - 1)),
                          onPointerCancel: (_) => setState(() => _fingers = math.max(0, _fingers - 1)),
                          child: InteractiveViewer(
                            transformationController: _zoom,
                            minScale: 1,
                            maxScale: 4,
                            panEnabled: _fingers >= 2,
                            child: Material(
                              color: scheme.surfaceContainerLow,
                              child: _InkCanvas(
                                ink: ink,
                                notes: widget.notes,
                                onSwitchToTypewriter: widget.onClose,
                                onFormula: sync == null ? null : _formula,
                                onAskAi: sync == null ? null : () => _ai.currentState?.open(selection: true),
                                snapHighlight: sync == null ? null : (s) => sync.snapHighlight(ink.page, s),
                                pageImage: (p) => _PageImage(key: ValueKey(p.id), page: p, sync: sync),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.top != null)
                        Positioned(left: CockpitSpacing.sm, right: CockpitSpacing.sm, top: CockpitSpacing.sm, child: widget.top!),
                      Positioned(left: CockpitSpacing.sm, bottom: CockpitSpacing.sm, child: _ZoomPill(zoom: _zoom, onFit: _fitPage)),
                      // A PDF being turned into pages.
                      Positioned(
                        top: 52,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 420),
                            transitionBuilder: (c, a) => FadeTransition(
                              opacity: a,
                              child: SlideTransition(
                                position: Tween(begin: const Offset(0, -0.4), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
                                child: c,
                              ),
                            ),
                            child: _busy == null
                                ? const SizedBox.shrink()
                                : _BusyPill(key: ValueKey(_busy), text: _busy!),
                          ),
                        ),
                      ),
                      if (sync != null)
                        _PencilAi(key: _ai, sync: sync, drawing: _fingers > 0),
                      if (widget.sync != null)
                        _NotesDrawer(
                          sync: widget.sync!,
                          page: ink.page,
                          open: _notesOpen,
                          onToggle: () {
                            HapticFeedback.selectionClick();
                            setState(() => _notesOpen = !_notesOpen);
                          },
                        ),
                    ],
                  ),
                );
                }),
              ),
              _Rail(
                children: [
                  for (final t in const [InkTool.pen, InkTool.pencil, InkTool.highlighter, InkTool.eraser, InkTool.lasso])
                    _RailButton(icon: t.icon, tooltip: t.name, selected: ink.tool == t, onTap: () => _tool(t)),
                  _ShapeButton(ink: ink, onPick: _tool),
                  Container(
                    width: 18,
                    height: 1,
                    margin: const EdgeInsets.symmetric(vertical: CockpitSpacing.xs),
                    color: scheme.outlineVariant,
                  ),
                  _InkButton(ink: ink),
                  const Spacer(),
                  _RailButton(
                    icon: Icons.undo_rounded,
                    tooltip: 'Undo',
                    onTap: ink.canUndo
                        ? () {
                            HapticFeedback.lightImpact();
                            ink.undo();
                          }
                        : null,
                  ),
                  _RailButton(
                    icon: Icons.redo_rounded,
                    tooltip: 'Redo',
                    onTap: ink.canRedo
                        ? () {
                            HapticFeedback.lightImpact();
                            ink.redo();
                          }
                        : null,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The left of Magic Pencil: Back, the fold button, then every page as a
/// small picture (like a PDF's page list), the open one ringed, and + at
/// the end for a new page. Folded, it keeps Back and the page number.
class _PageStrip extends StatefulWidget {
  const _PageStrip({
    required this.ink,
    required this.sync,
    required this.open,
    required this.pageWidth,
    required this.onToggle,
    required this.onAdd,
    required this.onBack,
  });

  final InkController ink;
  final InkSync? sync;
  final bool open;
  final double pageWidth;
  final VoidCallback onToggle;
  final VoidCallback onAdd;
  final VoidCallback onBack;

  @override
  State<_PageStrip> createState() => _PageStripState();
}

class _PageStripState extends State<_PageStrip> {
  static const _thumb = 66.0;
  final _scroll = ScrollController();
  int _shownPage = -1;
  int _shownCount = -1;

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  /// Keeps the open page in view (a new page is at the end).
  void _follow(double rowHeight) {
    final ink = widget.ink;
    if (ink.pageIndex == _shownPage && ink.pageCount == _shownCount) return;
    _shownPage = ink.pageIndex;
    _shownCount = ink.pageCount;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      final at =
          (ink.pageIndex * rowHeight - p.viewportDimension / 2 + rowHeight / 2)
              .clamp(0.0, p.maxScrollExtent);
      _scroll.animateTo(
        at,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = widget.ink;
    final dark = theme.brightness == Brightness.dark;
    final media = MediaQuery.sizeOf(context);
    // The thumbnails keep the page's own shape.
    final aspect = (media.height / math.max(widget.pageWidth, 1)).clamp(
      0.3,
      1.4,
    );
    final thumbH = _thumb * aspect;
    final rowHeight = thumbH + 26;
    _follow(rowHeight);

    return AnimatedContainer(
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutCubic,
      width: widget.open ? 92 : 56,
      child: Column(
        children: [
          const SizedBox(height: CockpitSpacing.sm),
          _RailButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            onTap: widget.onBack,
          ),
          _RailButton(
            icon: widget.open
                ? Icons.menu_open_rounded
                : Icons.view_sidebar_outlined,
            tooltip: widget.open ? 'Fold the pages' : 'Show the pages',
            onTap: widget.onToggle,
          ),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (c, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(
                    begin: const Offset(-0.25, 0),
                    end: Offset.zero,
                  ).animate(a),
                  child: c,
                ),
              ),
              child: !widget.open
                  ? Align(
                      key: const ValueKey('folded'),
                      alignment: Alignment.topCenter,
                      child: Semantics(
                        button: true,
                        label:
                            'Page ${ink.pageIndex + 1} of ${ink.pageCount}. Show the pages',
                        child: GestureDetector(
                          onTap: widget.onToggle,
                          child: Padding(
                            padding: const EdgeInsets.only(
                              top: CockpitSpacing.md,
                            ),
                            child: Column(
                              children: [
                                Text(
                                  '${ink.pageIndex + 1}',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    color: scheme.primary,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  'of ${ink.pageCount}',
                                  style: theme.textTheme.labelSmall?.copyWith(
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    )
                  : ListView(
                      key: const ValueKey('strip'),
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(
                        0,
                        CockpitSpacing.sm,
                        0,
                        CockpitSpacing.md,
                      ),
                      children: [
                        for (var i = 0; i < ink.pageCount; i++)
                          _StripThumb(
                            key: ValueKey(ink.pages[i].id),
                            page: ink.pages[i],
                            number: i + 1,
                            selected: i == ink.pageIndex,
                            width: _thumb,
                            height: thumbH,
                            pageWidth: widget.pageWidth,
                            dark: dark,
                            onTap: () {
                              if (i == ink.pageIndex) return;
                              HapticFeedback.selectionClick();
                              ink.setPage(i);
                            },
                          ),
                        Center(
                          child: Semantics(
                            container: true,
                            button: true,
                            label: 'New page',
                            child: InkWell(
                              borderRadius: BorderRadius.circular(8),
                              onTap: widget.onAdd,
                              child: CustomPaint(
                                painter: _DashedBox(scheme.outline),
                                child: SizedBox(
                                  width: _thumb,
                                  height: thumbH,
                                  child: Icon(
                                    Icons.add_rounded,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

/// One page in the strip: a small picture of it and its number. A new
/// page grows in.
class _StripThumb extends StatelessWidget {
  const _StripThumb({
    super.key,
    required this.page,
    required this.number,
    required this.selected,
    required this.width,
    required this.height,
    required this.pageWidth,
    required this.dark,
    required this.onTap,
  });

  final InkPage page;
  final int number;
  final bool selected;
  final double width;
  final double height;
  final double pageWidth;
  final bool dark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final local = page.localImage;
    final picture = page.hasImage;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 520),
      curve: Curves.easeOutBack,
      builder: (_, t, child) => Transform.scale(
        scale: 0.6 + 0.4 * t,
        child: Opacity(opacity: t.clamp(0.0, 1.0), child: child),
      ),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Semantics(
          container: true,
          button: true,
          selected: selected,
          label: 'Page $number',
          child: GestureDetector(
            onTap: onTap,
            child: Column(
              children: [
                AnimatedScale(
                  scale: selected ? 1.05 : 1,
                  duration: const Duration(milliseconds: 320),
                  curve: Curves.easeOutBack,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 320),
                    width: width,
                    height: height,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: picture
                          ? Colors.white
                          : scheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: selected
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: selected ? 2 : 1,
                      ),
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (local != null)
                          Image.memory(
                            local,
                            fit: BoxFit.cover,
                            cacheWidth: 160,
                          )
                        else if (picture)
                          Icon(
                            Icons.image_outlined,
                            size: 18,
                            color: Colors.black.withValues(alpha: 0.35),
                          ),
                        CustomPaint(
                          painter: _ThumbPainter(
                            page,
                            pageWidth: pageWidth,
                            dark: dark && !picture,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '$number',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: selected ? scheme.primary : scheme.onSurfaceVariant,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _DashedBox extends CustomPainter {
  _DashedBox(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final r = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(6),
    );
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3;
    for (final m in (Path()..addRRect(r)).computeMetrics()) {
      for (double d = 0; d < m.length; d += 7) {
        canvas.drawPath(m.extractPath(d, math.min(d + 4, m.length)), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedBox old) => old.color != color;
}

/// The ink's colour as one button; it opens the colours and widths.
class _InkButton extends StatelessWidget {
  const _InkButton({required this.ink});
  final InkController ink;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final shown = _inkOn(ink.color, dark);
    return Tooltip(
      message: 'Colour and width',
      child: Semantics(
        button: true,
        label: 'Colour and width',
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () => _open(context),
          child: SizedBox(
            width: 42,
            height: 40,
            child: Center(
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: shown,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: scheme.surfaceContainerLowest,
                    width: 2,
                  ),
                  boxShadow: [
                    BoxShadow(color: scheme.onSurface, spreadRadius: 1.5),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _open(BuildContext context) {
    HapticFeedback.selectionClick();
    final box = context.findRenderObject() as RenderBox?;
    final at = box?.localToGlobal(Offset.zero) ?? Offset.zero;
    final screen = MediaQuery.sizeOf(context);
    showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Close',
      barrierColor: Colors.transparent,
      transitionDuration: const Duration(milliseconds: 380),
      pageBuilder: (_, _, _) => Stack(
        children: [
          Positioned(
            right: screen.width - at.dx + 8,
            top: (at.dy - 90).clamp(8.0, screen.height - 290),
            child: _InkPanel(ink: ink),
          ),
        ],
      ),
      transitionBuilder: (_, a, _, child) {
        final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic);
        return FadeTransition(
          opacity: t,
          child: ScaleTransition(
            scale: Tween(begin: 0.7, end: 1.0).animate(t),
            alignment: Alignment.centerRight,
            child: child,
          ),
        );
      },
    );
  }
}

/// The colours and widths, beside the colour button.
class _InkPanel extends StatelessWidget {
  const _InkPanel({required this.ink});
  final InkController ink;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerHigh,
      borderRadius: BorderRadius.circular(22),
      elevation: 8,
      child: AnimatedBuilder(
        animation: ink,
        builder: (context, _) => Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final c in InkController.palette)
                _ColorDot(
                  color: c,
                  selected: ink.color == c && ink.tool != InkTool.eraser,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    ink.setColor(c);
                    if (!ink.tool.isDrawing) ink.setTool(InkTool.pen);
                  },
                ),
              Container(
                width: 18,
                height: 1,
                margin: const EdgeInsets.symmetric(vertical: 8),
                color: scheme.outlineVariant,
              ),
              for (final w in InkController.widths)
                Semantics(
                  container: true,
                  button: true,
                  selected: ink.width == w,
                  label: 'Width $w',
                  child: GestureDetector(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      ink.setWidth(w);
                    },
                    child: SizedBox(
                      width: 30,
                      height: 26,
                      child: Center(
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 220),
                          width: 4 + w * 1.6,
                          height: 4 + w * 1.6,
                          decoration: BoxDecoration(
                            color: ink.width == w
                                ? scheme.primary
                                : scheme.onSurface,
                            shape: BoxShape.circle,
                          ),
                        ),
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

class _Rail extends StatelessWidget {
  const _Rail({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: 56,
        // A phone on its side is short: the rail scrolls when it doesn't fit.
        child: LayoutBuilder(
          builder: (_, c) => SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: CockpitSpacing.sm),
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: c.maxHeight - 2 * CockpitSpacing.sm),
              child: IntrinsicHeight(child: Column(children: children)),
            ),
          ),
        ),
      );
}

class _RailButton extends StatelessWidget {
  const _RailButton({required this.icon, required this.tooltip, required this.onTap, this.selected = false});
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          selected: selected,
          label: tooltip,
          child: InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutBack,
              width: 42,
              height: 40,
              decoration: BoxDecoration(
                color: selected ? scheme.primary.withValues(alpha: 0.18) : Colors.transparent,
                borderRadius: BorderRadius.circular(14),
              ),
              child: AnimatedScale(
                scale: selected ? 1.12 : 1,
                duration: const Duration(milliseconds: 260),
                curve: Curves.easeOutBack,
                child: Icon(
                  icon,
                  size: 21,
                  color: onTap == null
                      ? scheme.outlineVariant
                      : selected
                          ? scheme.primary
                          : scheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Rectangle / circle / line behind one button.
class _ShapeButton extends StatelessWidget {
  const _ShapeButton({required this.ink, required this.onPick});
  final InkController ink;
  final ValueChanged<InkTool> onPick;

  static const _shapes = [InkTool.rect, InkTool.circle, InkTool.line];

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final current = _shapes.contains(ink.tool) ? ink.tool : null;
    return PopupMenuButton<InkTool>(
      tooltip: 'Shapes',
      position: PopupMenuPosition.under,
      onOpened: HapticFeedback.selectionClick,
      onSelected: onPick,
      itemBuilder: (_) => [
        for (final s in _shapes)
          PopupMenuItem(value: s, height: 40, child: Row(children: [Icon(s.icon, size: 18), const SizedBox(width: 10), Text(s.name)])),
      ],
      child: Container(
        width: 42,
        height: 40,
        margin: const EdgeInsets.symmetric(vertical: 2),
        decoration: BoxDecoration(
          color: current != null ? scheme.primary.withValues(alpha: 0.18) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Icon(current?.icon ?? Icons.category_outlined, size: 21, color: current != null ? scheme.primary : scheme.onSurfaceVariant),
      ),
    );
  }
}

class _ColorDot extends StatelessWidget {
  const _ColorDot({required this.color, required this.selected, required this.onTap});
  final Color color;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ring = Theme.of(context).colorScheme.onSurface;
    // The near-black ink reads as white on the dark rail.
    final shown = color.computeLuminance() < 0.05 ? const Color(0xFFECEDED) : color;
    return Semantics(
      button: true,
      selected: selected,
      label: 'Colour',
      child: GestureDetector(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            width: selected ? 26 : 20,
            height: selected ? 26 : 20,
            decoration: BoxDecoration(
              color: shown,
              shape: BoxShape.circle,
              border: Border.all(color: selected ? ring : Colors.transparent, width: 2.5),
              boxShadow: selected ? [BoxShadow(color: shown.withValues(alpha: 0.5), blurRadius: 10)] : null,
            ),
          ),
        ),
      ),
    );
  }
}


/// "150%" while zoomed in; a tap fits the page again.
class _ZoomPill extends StatelessWidget {
  const _ZoomPill({required this.zoom, required this.onFit});
  final TransformationController zoom;
  final VoidCallback onFit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<Matrix4>(
      valueListenable: zoom,
      builder: (_, m, _) {
        final z = m.getMaxScaleOnAxis();
        return AnimatedScale(
          scale: z > 1.02 ? 1 : 0,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutCubic,
          child: Semantics(
            button: true,
            label: 'Fit the page',
            child: GestureDetector(
              onTap: onFit,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(color: const Color(0xEE1D1E20), borderRadius: BorderRadius.circular(99)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.zoom_out_map_rounded, size: 14, color: Colors.white),
                    const SizedBox(width: 6),
                    Text('${(z * 100).round()}%', style: theme.textTheme.labelSmall?.copyWith(color: Colors.white)),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The page's handwriting as text: a gold tab on the right edge with the
/// count; it slides open into a list, newest last.
class _NotesDrawer extends StatelessWidget {
  const _NotesDrawer({required this.sync, required this.page, required this.open, required this.onToggle});
  final InkSync sync;
  final InkPage page;
  final bool open;
  final VoidCallback onToggle;

  static const _w = 230.0;
  static const _gold = Color(0xFFE8B84B);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lines = sync.linesOf(page);
    final lit = sync.highlightedOn(page);
    final fixes = sync.fixCount(page);
    const curve = Curves.easeOutCubic;
    const d = Duration(milliseconds: 420);
    String time(DateTime t) => '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';
    return Positioned.fill(
      child: Stack(
        children: [
          AnimatedPositioned(
            duration: d,
            curve: curve,
            top: 0,
            bottom: 0,
            right: open ? 0 : -_w,
            width: _w,
            child: Material(
              color: scheme.surface,
              elevation: 6,
              child: SafeArea(
                left: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('This page, as text', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant))),
                          if (sync.reading) const SizedBox(width: 12, height: 12, child: CircularProgressIndicator(strokeWidth: 1.6)),
                        ],
                      ),
                      AnimatedSize(
                        duration: d,
                        curve: curve,
                        child: fixes == 0
                            ? const SizedBox(width: double.infinity)
                            : Align(
                                alignment: Alignment.centerLeft,
                                child: TextButton.icon(
                                  style: TextButton.styleFrom(
                                    foregroundColor: _gold,
                                    padding: EdgeInsets.zero,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  onPressed: () {
                                    HapticFeedback.mediumImpact();
                                    unawaited(sync.acceptAll(page));
                                  },
                                  icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                                  label: Text('Fix all ($fixes)'),
                                ),
                              ),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: lines.isEmpty
                            ? Text('Write a line. It lands here a moment after you lift the pen.',
                                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant))
                            : ListView(
                                padding: EdgeInsets.zero,
                                reverse: true,
                                children: [
                                  for (final l in lines.reversed)
                                    TweenAnimationBuilder<double>(
                                      key: ValueKey(l),
                                      tween: Tween(begin: 0, end: 1),
                                      duration: const Duration(milliseconds: 420),
                                      curve: curve,
                                      builder: (_, t, child) => Opacity(
                                        opacity: t,
                                        child: Transform.translate(offset: Offset((1 - t) * 16, 0), child: child),
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(vertical: 7),
                                        child: _DrawerLine(
                                          line: l,
                                          highlighted: lit.contains(l),
                                          time: time(l.at),
                                          onAccept: (f) {
                                            HapticFeedback.selectionClick();
                                            unawaited(sync.acceptFix(l, f));
                                          },
                                        ),
                                      ),
                                    ),
                                ],
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          AnimatedPositioned(
            duration: d,
            curve: curve,
            right: open ? _w : 0,
            top: 0,
            bottom: 0,
            child: Center(
              child: Semantics(
                button: true,
                label: open ? 'Close the notes' : 'Open the notes, ${lines.length} lines',
                child: GestureDetector(
                  onTap: onToggle,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 12),
                    decoration: const BoxDecoration(
                      color: _gold,
                      borderRadius: BorderRadius.horizontal(left: Radius.circular(12)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const RotatedBox(
                          quarterTurns: 1,
                          child: Text('Notes', style: TextStyle(color: Color(0xFF412402), fontWeight: FontWeight.w700, fontSize: 12)),
                        ),
                        const SizedBox(height: 6),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 380),
                          transitionBuilder: (c, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: Curves.easeOutBack), child: c),
                          child: Container(
                            key: ValueKey(lines.length),
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                            decoration: BoxDecoration(color: const Color(0xFFE11D2E), borderRadius: BorderRadius.circular(99)),
                            child: Text('${lines.length}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}


// ===========================================================================
// Pictures to write on: a photo or a PDF page under the ink.
// ===========================================================================

enum _NewPage { blank, camera, photos, pdf }

/// "New page": paper, a photo taken now, one from the gallery, or a PDF.
class _NewPageSheet extends StatelessWidget {
  const _NewPageSheet({required this.online});

  /// PDFs are turned into pages on the server.
  final bool online;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const gold = Color(0xFFE8B84B);
    final options = [
      (_NewPage.blank, Icons.description_outlined, 'Blank', false),
      (_NewPage.camera, Icons.photo_camera_outlined, 'Take a photo', true),
      (_NewPage.photos, Icons.photo_library_outlined, 'From photos', true),
      if (online) (_NewPage.pdf, Icons.picture_as_pdf_outlined, 'PDF pages', true),
    ];
    return SafeArea(
      child: Container(
        margin: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(26),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.25), blurRadius: 30, offset: const Offset(0, 10))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('New page', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w800)),
            const SizedBox(height: 2),
            Text('Write on paper, or on a photo or PDF.', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            const SizedBox(height: 12),
            Row(
              children: [
                for (final (i, (kind, icon, label, picture)) in options.indexed) ...[
                  if (i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0, end: 1),
                      duration: Duration(milliseconds: 480 + i * 90),
                      curve: Curves.easeOutCubic,
                      builder: (_, t, child) => Opacity(
                        opacity: t,
                        child: Transform.translate(offset: Offset(0, (1 - t) * 14), child: child),
                      ),
                      child: Material(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(18),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () {
                            HapticFeedback.selectionClick();
                            Navigator.of(context).pop(kind);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 6),
                            child: Column(
                              children: [
                                Icon(icon, size: 24, color: picture ? gold : scheme.onSurface),
                                const SizedBox(height: 6),
                                Text(label,
                                    textAlign: TextAlign.center,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// The picture under the ink: laid on the page like a print, coming into
/// focus as it arrives. "Original kept" says the picture itself is never
/// drawn on.
class _PageImage extends StatefulWidget {
  const _PageImage({super.key, required this.page, this.sync});
  final InkPage page;
  final InkSync? sync;

  @override
  State<_PageImage> createState() => _PageImageState();
}

class _PageImageState extends State<_PageImage> {
  Future<String?>? _url;

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _load() {
    final p = widget.page;
    if (p.localImage == null && p.imageRef != null) _url = widget.sync?.imageUrl(p);
  }

  Widget _reveal(Widget image, bool ready) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: ready ? 1 : 0),
        duration: const Duration(milliseconds: 1100),
        curve: Curves.easeOutCubic,
        builder: (_, t, child) => Opacity(
          opacity: t,
          child: Transform.scale(
            scale: 1.04 - 0.04 * t,
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: (1 - t) * 8, sigmaY: (1 - t) * 8),
              child: child,
            ),
          ),
        ),
        child: image,
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final local = widget.page.localImage;
    Widget frame(Widget image) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 44, 16, 16),
          child: Align(
            alignment: Alignment.topCenter,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(6),
                boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 18, offset: const Offset(0, 6))],
              ),
              child: ClipRRect(borderRadius: BorderRadius.circular(6), child: image),
            ),
          ),
        );
    Widget fromFrames(Image image) => Image(
          image: image.image,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          frameBuilder: (_, child, frame, sync) => _reveal(child, sync || frame != null),
          errorBuilder: (_, _, _) => _missing(scheme),
        );

    final Widget body;
    if (local != null) {
      body = frame(fromFrames(Image.memory(local)));
    } else {
      body = FutureBuilder<String?>(
        future: _url,
        builder: (_, snap) {
          final url = snap.data;
          if (snap.hasError) return _missing(scheme);
          if (url == null) return Center(child: _BusyPill(text: 'Opening the page…', quiet: true));
          return frame(fromFrames(Image.network(url)));
        },
      );
    }
    return Stack(
      children: [
        Positioned.fill(child: body),
        Positioned(
          right: 22,
          bottom: 22,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
            decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(99)),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.image_outlined, size: 13, color: Colors.white),
                SizedBox(width: 5),
                Text('Original kept', style: TextStyle(color: Colors.white, fontSize: 11)),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _missing(ColorScheme scheme) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.broken_image_outlined, color: scheme.onSurfaceVariant),
            const SizedBox(height: 6),
            Text("Couldn't open the picture", style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
            TextButton(onPressed: () => setState(_load), child: const Text('Try again')),
          ],
        ),
      );
}

/// A small floating pill with a spinner: something is on its way.
class _BusyPill extends StatelessWidget {
  const _BusyPill({super.key, required this.text, this.quiet = false});
  final String text;
  final bool quiet;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: quiet ? scheme.surfaceContainerHigh : scheme.onSurface,
        borderRadius: BorderRadius.circular(99),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 1.6, color: quiet ? scheme.onSurfaceVariant : const Color(0xFFE8B84B)),
          ),
          const SizedBox(width: 9),
          Text(text, style: TextStyle(fontSize: 12, color: quiet ? scheme.onSurfaceVariant : scheme.surface)),
        ],
      ),
    );
  }
}

// ===========================================================================
// AI on the page: a pill at the foot of the page that opens into a question,
// and the answer above it. It works on the page's handwriting as text, or on
// the lines inside the lasso. Answers stay apart until "Add to notes".
// ===========================================================================

class _PencilAi extends StatefulWidget {
  const _PencilAi({super.key, required this.sync, required this.drawing});
  final InkSync sync;

  /// A finger or pen is on the page: the pill steps back.
  final bool drawing;

  @override
  State<_PencilAi> createState() => _PencilAiState();
}

class _PencilAiState extends State<_PencilAi> {
  static const _gold = Color(0xFFE8B84B);
  static const _ease = Curves.easeOutCubic;
  static const _chips = ['What did I miss?', 'Explain this', 'Quiz me on this'];

  final _ask = TextEditingController();
  final _focus = FocusNode();
  StreamSubscription<SseEvent>? _sub;

  bool _open = false;
  bool _selection = false;

  // The answer: asked, streaming, done or failed.
  String? _question;
  String _body = '';
  List<String> _points = const [];
  String? _runId;
  String? _error;
  bool _streaming = false;
  bool _added = false;
  bool _adding = false;

  InkSync get sync => widget.sync;

  @override
  void dispose() {
    unawaited(_sub?.cancel());
    _ask.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Opens the question; [selection] asks about the lines in the lasso.
  void open({bool selection = false}) {
    HapticFeedback.selectionClick();
    setState(() {
      _open = true;
      _selection = selection && sync.ink.hasSelection;
    });
    _focus.requestFocus();
  }

  /// Folds the question away (the answer stays until it's closed).
  void collapse() {
    if (!_open) return;
    _focus.unfocus();
    setState(() => _open = false);
  }

  void _closeAnswer() {
    HapticFeedback.selectionClick();
    unawaited(_sub?.cancel());
    setState(() {
      _question = null;
      _streaming = false;
    });
  }

  /// The handwriting the question is about, as text.
  String _context() {
    final page = sync.ink.page;
    final sel = sync.ink.selected;
    final lines = [
      for (final l in sync.linesOf(page))
        if (!_selection || l.strokeIds.any(sel.contains)) l.text,
    ];
    return lines.join('\n');
  }

  Future<void> _send(String command) async {
    final cmd = command.trim();
    final api = sync.api;
    if (cmd.isEmpty || api == null) return;
    final text = _context();
    HapticFeedback.lightImpact();
    _focus.unfocus();
    _ask.clear();
    await _sub?.cancel();
    setState(() {
      _open = false;
      _question = cmd;
      _body = '';
      _points = const [];
      _runId = null;
      _error = null;
      _added = false;
      _streaming = true;
    });
    final contexts = [
      if (text.isNotEmpty) {'type': 'selection', 'text': text},
    ];
    var first = true;
    _sub = api.command(sync.sessionId, cmd, contexts: contexts).listen(
      (e) {
        if (!mounted) return;
        switch (e.event) {
          case 'delta':
            if (first) {
              first = false;
              HapticFeedback.selectionClick();
            }
            setState(() => _body += '${e.data['text'] ?? ''}');
          case 'result':
            setState(() {
              final body = e.data['body'];
              if (body is String && body.trim().isNotEmpty) _body = body;
              _points = [
                for (final p in e.data['points'] as List? ?? const [])
                  if (p is Map && p['text'] is String) p['text'] as String,
              ];
            });
          case 'done':
            setState(() => _runId = e.data['runId'] as String?);
          case 'error':
            setState(() => _error = '${e.data['message'] ?? 'AI could not help this time.'}');
        }
      },
      onError: (Object e) {
        if (!mounted) return;
        setState(() => _error = e is NotesApiException
            ? (e.isInsufficientCredits ? 'Not enough OctoCredits for AI.' : e.message)
            : 'AI could not help this time.');
      },
      onDone: () {
        if (!mounted) return;
        setState(() => _streaming = false);
        HapticFeedback.mediumImpact();
      },
    );
  }

  Future<void> _addToNotes() async {
    final api = sync.api, run = _runId;
    if (api == null || run == null || _added || _adding) return;
    setState(() => _adding = true);
    try {
      await api.insertAiRun(run);
      HapticFeedback.mediumImpact();
      if (mounted) setState(() => _added = true);
    } on Object catch (e) {
      if (mounted) setState(() => _error = e is NotesApiException ? e.message : "Couldn't add it to your notes.");
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final media = MediaQuery.of(context);
    final keyboard = media.viewInsets.bottom;
    final pillBg = scheme.onSurface;
    final pillFg = scheme.surface;
    final label = _selection ? 'Ask about the selection' : 'Ask about this page';
    // Steps back while you write, unless it's in use.
    final quiet = widget.drawing && !_open && _question == null;

    return Positioned(
      left: 0,
      right: 0,
      bottom: CockpitSpacing.sm + keyboard,
      child: AnimatedOpacity(
        duration: const Duration(milliseconds: 320),
        curve: _ease,
        opacity: quiet ? 0.18 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedSize(
              duration: const Duration(milliseconds: 520),
              curve: _ease,
              alignment: Alignment.bottomCenter,
              child: _question == null
                  ? const SizedBox(width: 0)
                  : _answer(theme, scheme, media.size.height - keyboard),
            ),
            GestureDetector(
              onTap: _open ? null : () => open(selection: sync.ink.hasSelection),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 560),
                curve: _ease,
                width: _open ? 440 : 310,
                padding: EdgeInsets.fromLTRB(16, _open ? 10 : 11, _open ? 8 : 16, _open ? 12 : 11),
                decoration: BoxDecoration(
                  color: pillBg,
                  borderRadius: BorderRadius.circular(_open ? 22 : 99),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.22), blurRadius: 18, offset: const Offset(0, 6))],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.auto_awesome_rounded, size: 18, color: scheme.primary),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _open
                              ? TextField(
                                  controller: _ask,
                                  focusNode: _focus,
                                  textInputAction: TextInputAction.send,
                                  onSubmitted: _send,
                                  cursorColor: scheme.primary,
                                  style: theme.textTheme.bodyMedium?.copyWith(color: pillFg),
                                  decoration: InputDecoration.collapsed(
                                    hintText: '$label…',
                                    hintStyle: theme.textTheme.bodyMedium?.copyWith(color: pillFg.withValues(alpha: 0.55)),
                                  ),
                                )
                              : Text(label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelLarge?.copyWith(color: pillFg.withValues(alpha: 0.8))),
                        ),
                        if (_open)
                          IconButton(
                            tooltip: 'Ask',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _send(_ask.text),
                            icon: Icon(Icons.arrow_upward_rounded, color: pillFg),
                          )
                        else
                          Icon(Icons.north_east_rounded, size: 15, color: pillFg.withValues(alpha: 0.45)),
                      ],
                    ),
                    AnimatedSize(
                      duration: const Duration(milliseconds: 480),
                      curve: _ease,
                      child: !_open
                          ? const SizedBox(height: 0, width: double.infinity)
                          : Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (var i = 0; i < _chips.length; i++)
                                    TweenAnimationBuilder<double>(
                                      key: ValueKey('chip$i'),
                                      tween: Tween(begin: 0, end: 1),
                                      duration: Duration(milliseconds: 420 + i * 110),
                                      curve: _ease,
                                      builder: (_, t, child) => Opacity(
                                        opacity: t,
                                        child: Transform.translate(offset: Offset(0, (1 - t) * 10), child: child),
                                      ),
                                      child: ActionChip(
                                        label: Text(_chips[i]),
                                        labelStyle: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurface),
                                        backgroundColor: scheme.surface,
                                        side: BorderSide.none,
                                        shape: const StadiumBorder(),
                                        onPressed: () => _send(_chips[i]),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _answer(ThemeData theme, ColorScheme scheme, double room) {
    final waiting = _streaming && _body.isEmpty && _points.isEmpty && _error == null;
    final body = _body.replaceAll('**', '').replaceAll(RegExp(r'^#+\s*', multiLine: true), '').trim();
    return Container(
      width: 460,
      constraints: BoxConstraints(maxHeight: math.max(120, room * 0.55)),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(18, 12, 8, 12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.2), blurRadius: 24, offset: const Offset(0, 8))],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.auto_awesome_rounded, size: 16, color: _gold),
              const SizedBox(width: 8),
              Expanded(
                child: Text(_question ?? '',
                    maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(color: _gold)),
              ),
              IconButton(
                tooltip: 'Close',
                visualDensity: VisualDensity.compact,
                onPressed: _closeAnswer,
                icon: Icon(Icons.close_rounded, size: 18, color: scheme.onSurfaceVariant),
              ),
            ],
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(right: 10),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 360),
                child: waiting
                    ? const _Thinking(key: ValueKey('thinking'))
                    : Column(
                        key: const ValueKey('answer'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (body.isNotEmpty) Text(body, style: theme.textTheme.bodyMedium?.copyWith(height: 1.55)),
                          for (final p in _points)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Padding(
                                    padding: EdgeInsets.only(top: 8, right: 8),
                                    child: SizedBox(width: 5, height: 5, child: DecoratedBox(decoration: BoxDecoration(color: _gold, shape: BoxShape.circle))),
                                  ),
                                  Expanded(child: Text(p, style: theme.textTheme.bodyMedium?.copyWith(height: 1.5))),
                                ],
                              ),
                            ),
                          if (_error != null)
                            Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.error)),
                            ),
                        ],
                      ),
              ),
            ),
          ),
          if (_runId != null && _error == null)
            Align(
              alignment: Alignment.centerRight,
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 320),
                child: _added
                    ? Padding(
                        key: const ValueKey('added'),
                        padding: const EdgeInsets.fromLTRB(0, 8, 12, 4),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.check_rounded, size: 16, color: CockpitColors.brand.success),
                          const SizedBox(width: 6),
                          Text('In your notes', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                        ]),
                      )
                    : TextButton.icon(
                        key: const ValueKey('add'),
                        onPressed: _adding ? null : _addToNotes,
                        icon: const Icon(Icons.playlist_add_rounded, size: 18),
                        label: const Text('Add to notes'),
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Three dots breathing in turn while the AI reads the page.
class _Thinking extends StatefulWidget {
  const _Thinking({super.key});

  @override
  State<_Thinking> createState() => _ThinkingState();
}

class _ThinkingState extends State<_Thinking> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          AnimatedBuilder(
            animation: _c,
            builder: (_, _) => Row(
              children: [
                for (var i = 0; i < 3; i++)
                  Container(
                    width: 6,
                    height: 6,
                    margin: const EdgeInsets.only(right: 5),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color.withValues(alpha: 0.25 + 0.75 * (0.5 + 0.5 * math.sin((_c.value - i * 0.18) * 2 * math.pi))),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 6),
          Text('Reading your page and the lecture', style: theme.textTheme.bodySmall?.copyWith(color: color)),
        ],
      ),
    );
  }
}

/// One line in the notes drawer: highlighted when the highlighter runs
/// along it, a quote in the lecturer's serif, and any open fixes underlined
/// (gold for spelling, blue for grammar) with a tap to take each one.
class _DrawerLine extends StatelessWidget {
  const _DrawerLine({required this.line, required this.highlighted, required this.time, required this.onAccept});
  final InkLine line;
  final bool highlighted;
  final String time;
  final ValueChanged<InkFix> onAccept;

  static const _spelling = Color(0xFFE8B84B);
  static const _grammar = Color(0xFF7FA6E8);

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final base = line.isQuote
        ? theme.textTheme.bodyMedium?.copyWith(fontFamily: quoteFont, fontStyle: FontStyle.italic, color: scheme.onSurfaceVariant)
        : theme.textTheme.bodyMedium;
    final Widget text = line.fixes.isEmpty || line.text.startsWith(r'$$')
        ? _LineText(text: line.text, style: base)
        : Text.rich(TextSpan(style: base, children: _spans(base)));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeOutCubic,
          padding: EdgeInsets.symmetric(horizontal: highlighted ? 4 : 0, vertical: highlighted ? 1 : 0),
          decoration: BoxDecoration(
            color: highlighted ? _spelling.withValues(alpha: 0.28) : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: text,
        ),
        for (final f in line.fixes)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Semantics(
              button: true,
              label: 'Change ${f.from} to ${f.to}',
              child: InkWell(
                borderRadius: BorderRadius.circular(99),
                onTap: () => onAccept(f),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (f.isGrammar ? _grammar : _spelling).withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(99),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text.rich(
                          TextSpan(children: [
                            TextSpan(text: f.isGrammar ? 'Grammar · ' : 'Spelling · ', style: TextStyle(color: scheme.onSurfaceVariant)),
                            TextSpan(text: f.to, style: const TextStyle(fontWeight: FontWeight.w600)),
                          ]),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.check_rounded, size: 14, color: f.isGrammar ? _grammar : _spelling),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Text(time, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
      ],
    );
  }

  /// The line's text with each fix's words underlined in its colour.
  List<InlineSpan> _spans(TextStyle? base) {
    final t = line.text;
    final marks = <(int, int, InkFix)>[];
    for (final f in line.fixes) {
      final i = t.indexOf(f.from);
      if (i >= 0 && !marks.any((m) => i < m.$2 && i + f.from.length > m.$1)) marks.add((i, i + f.from.length, f));
    }
    marks.sort((a, b) => a.$1.compareTo(b.$1));
    final out = <InlineSpan>[];
    var at = 0;
    for (final (s, e, f) in marks) {
      if (s > at) out.add(TextSpan(text: t.substring(at, s)));
      out.add(TextSpan(
        text: t.substring(s, e),
        style: base?.copyWith(
          decoration: TextDecoration.underline,
          decorationStyle: TextDecorationStyle.wavy,
          decorationColor: f.isGrammar ? _grammar : _spelling,
        ),
      ));
      at = e;
    }
    if (at < t.length) out.add(TextSpan(text: t.substring(at)));
    return out;
  }
}

/// A line of the page as text; a formula (`$$…$$`) is drawn as maths.
class _LineText extends StatelessWidget {
  const _LineText({required this.text, this.style});
  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final formula = text.length > 4 && text.startsWith(r'$$') && text.endsWith(r'$$');
    if (!formula) return Text(text, style: style);
    final tex = text.substring(2, text.length - 2);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Math.tex(
        tex,
        textStyle: style?.copyWith(fontSize: (style?.fontSize ?? 14) + 2),
        onErrorFallback: (_) => Text(tex, style: style?.copyWith(fontFamily: 'monospace')),
      ),
    );
  }
}
