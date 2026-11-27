import 'dart:async';
import 'dart:convert';

import 'package:audioplayers/audioplayers.dart';
import 'package:cockpit_ui/cockpit_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';

import '../../domain/notes_doc.dart';
import '../widgets/octo_widgets.dart';

/// Reads one of the note's files (null when it isn't there).
typedef NoteFileLoader = Future<Uint8List?> Function(String path);

/// A voice quote, a material page, a Magic Pencil page, a picture, a table or
/// a divider, as the editor shows it. Embeds are moved and deleted (long
/// press), not edited here.
class DocEmbed extends StatelessWidget {
  const DocEmbed({super.key, required this.block, required this.load, required this.onMenu});

  final DocBlock block;
  final NoteFileLoader load;
  final VoidCallback onMenu;

  @override
  Widget build(BuildContext context) {
    final r = block.raw;
    final child = switch (block.type) {
      'voice' => _Voice(block: block, load: load),
      'material' => _Material(block: block, load: load),
      'ink' => _Ink(block: block, load: load),
      'image' => _Picture(path: r['src'] as String?, alt: r['alt'] as String?, load: load),
      'table' => _Table(rows: r['rows'] as List? ?? const []),
      'divider' => const SizedBox(height: CockpitSpacing.xxl),
      _ => _Unknown(type: block.type),
    };
    return GestureDetector(
      onLongPress: () {
        HapticFeedback.mediumImpact();
        onMenu();
      },
      child: Padding(padding: const EdgeInsets.symmetric(vertical: CockpitSpacing.sm), child: child),
    );
  }
}

class _Card extends StatelessWidget {
  const _Card({required this.icon, required this.label, required this.child});
  final IconData icon;
  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final c = theme.colorScheme;
    return OctoSurface(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, size: 15, color: c.onSurfaceVariant),
          const SizedBox(width: CockpitSpacing.xs),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.labelSmall?.copyWith(color: c.onSurfaceVariant),
            ),
          ),
        ]),
        const SizedBox(height: CockpitSpacing.sm),
        child,
      ]),
    );
  }
}

/// Loads a file once and shows it as it arrives.
class _FileImage extends StatefulWidget {
  const _FileImage({required this.path, required this.load, this.fit = BoxFit.cover, this.aspect});
  final String path;
  final NoteFileLoader load;
  final BoxFit fit;
  final double? aspect;

  @override
  State<_FileImage> createState() => _FileImageState();
}

class _FileImageState extends State<_FileImage> {
  late final Future<Uint8List?> _bytes = widget.load(widget.path);

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snap) {
        final b = snap.data;
        final box = b == null
            ? ColoredBox(color: c.surfaceContainerHigh, child: snap.connectionState == ConnectionState.done ? Icon(Icons.image_not_supported_outlined, color: c.onSurfaceVariant) : null)
            : Image.memory(b, fit: widget.fit, gaplessPlayback: true);
        return ClipRRect(
          borderRadius: BorderRadius.circular(CockpitRadii.md),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: widget.aspect == null ? KeyedSubtree(key: ValueKey(b != null), child: box) : AspectRatio(key: ValueKey(b != null), aspectRatio: widget.aspect!, child: box),
          ),
        );
      },
    );
  }
}

class _Voice extends StatefulWidget {
  const _Voice({required this.block, required this.load});
  final DocBlock block;
  final NoteFileLoader load;

  @override
  State<_Voice> createState() => _VoiceState();
}

class _VoiceState extends State<_Voice> {
  AudioPlayer? _player;
  var _playing = false;
  var _progress = 0.0;
  var _loading = false;
  final _subs = <StreamSubscription<Object?>>[];

  String? get _clip => widget.block.raw['clip'] as String?;

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  Future<void> _toggle() async {
    HapticFeedback.selectionClick();
    final p = _player;
    if (p != null) {
      _playing ? await p.pause() : await p.resume();
      return;
    }
    final clip = _clip;
    if (clip == null) return;
    setState(() => _loading = true);
    final bytes = await widget.load(clip);
    if (!mounted) return;
    setState(() => _loading = false);
    if (bytes == null) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text("Couldn't load the recording.")));
      return;
    }
    final player = AudioPlayer();
    _player = player;
    _subs
      ..add(player.onPlayerStateChanged.listen((s) {
        if (mounted) setState(() => _playing = s == PlayerState.playing);
      }))
      ..add(player.onPositionChanged.listen((d) async {
        final total = await player.getDuration();
        if (mounted && total != null && total.inMilliseconds > 0) setState(() => _progress = d.inMilliseconds / total.inMilliseconds);
      }))
      ..add(player.onPlayerComplete.listen((_) {
        if (mounted) setState(() => _progress = 0);
      }));
    await player.play(BytesSource(bytes, mimeType: 'audio/mp4'));
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final r = widget.block.raw;
    final who = switch (r['speaker']) {
      'professor' => 'Professor',
      'student' => 'Student',
      _ => 'Speaker',
    };
    return _Card(
      icon: Icons.mic_none_rounded,
      label: [who, if (r['at'] != null) '${r['at']}'].join(' · '),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('“${widget.block.text}”', style: const TextStyle(fontSize: 15, height: 1.45, fontStyle: FontStyle.italic)),
        if (_clip != null) ...[
          const SizedBox(height: 8),
          Row(children: [
            Semantics(
              button: true,
              label: _playing ? 'Pause' : 'Play the quote',
              child: InkResponse(
                onTap: _toggle,
                radius: 22,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  width: 32,
                  height: 32,
                  decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle),
                  child: _loading
                      ? Padding(padding: const EdgeInsets.all(8), child: CircularProgressIndicator(strokeWidth: 2, color: c.onPrimary))
                      : AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
                          child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded, key: ValueKey(_playing), size: 20, color: c.onPrimary),
                        ),
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(value: _progress, minHeight: 3, backgroundColor: c.outlineVariant),
              ),
            ),
          ]),
        ],
      ]),
    );
  }
}

class _Material extends StatelessWidget {
  const _Material({required this.block, required this.load});
  final DocBlock block;
  final NoteFileLoader load;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final r = block.raw;
    final image = r['image'] as String?;
    final label = [r['filename'] ?? 'Material', if (r['page'] != null) 'page ${r['page']}'].join(' · ');
    final ocr = (r['ocrText'] as String? ?? block.text).trim();
    return _Card(
      icon: Icons.slideshow_outlined,
      label: label,
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (image != null) SizedBox(width: 112, child: _FileImage(path: image, load: load, aspect: 16 / 9)),
        if (image != null) const SizedBox(width: 10),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if ((r['title'] as String?)?.isNotEmpty ?? false) Text(r['title'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
            if (ocr.isNotEmpty) Text(ocr, maxLines: 4, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)),
          ]),
        ),
      ]),
    );
  }
}

class _Ink extends StatefulWidget {
  const _Ink({required this.block, required this.load});
  final DocBlock block;
  final NoteFileLoader load;

  @override
  State<_Ink> createState() => _InkState();
}

class _InkState extends State<_Ink> {
  late final Future<Map<String, dynamic>?> _page = _read();

  Future<Map<String, dynamic>?> _read() async {
    final path = widget.block.raw['strokes'] as String?;
    if (path == null) return null;
    final b = await widget.load(path);
    if (b == null) return null;
    try {
      return (jsonDecode(utf8.decode(b)) as Map).cast<String, dynamic>();
    } on Object {
      return null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final r = widget.block.raw;
    final image = r['image'] as String?;
    final picture = r['picture'] as String?;
    final text = (r['recognizedText'] as String?)?.trim();
    final formula = (r['formula'] as String?)?.trim();
    return _Card(
      icon: Icons.draw_outlined,
      label: 'Magic Pencil · ${r['title'] ?? 'Page'}',
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (image != null)
          _FileImage(path: image, load: widget.load, fit: BoxFit.contain)
        else
          FutureBuilder<Map<String, dynamic>?>(
            future: _page,
            builder: (context, snap) {
              final p = snap.data;
              final w = (p?['width'] as num?)?.toDouble() ?? 1240, h = (p?['height'] as num?)?.toDouble() ?? 1754;
              final strokes = p?['strokes'] as List? ?? const [];
              // Stroke colors are stored as ink (often black), so the page stays
              // the light writing surface in both themes.
              final paperColor = Theme.of(context).brightness == Brightness.dark ? c.onSurface : c.surface;
              final paper = AspectRatio(
                aspectRatio: w / h,
                child: DecoratedBox(
                  decoration: BoxDecoration(color: paperColor, borderRadius: BorderRadius.circular(CockpitRadii.md)),
                  child: CustomPaint(painter: _StrokesPainter(strokes, Size(w, h))),
                ),
              );
              return ClipRRect(
                borderRadius: BorderRadius.circular(CockpitRadii.md),
                child: picture == null ? paper : Stack(children: [Positioned.fill(child: _FileImage(path: picture, load: widget.load, fit: BoxFit.contain)), paper]),
              );
            },
          ),
        if (formula != null && formula.isNotEmpty) ...[
          const SizedBox(height: 8),
          SingleChildScrollView(scrollDirection: Axis.horizontal, child: Math.tex(formula, onErrorFallback: (_) => Text(formula))),
        ] else if (text != null && text.isNotEmpty) ...[
          const SizedBox(height: 6),
          Text(text, style: TextStyle(fontSize: 13, color: c.onSurfaceVariant)),
        ],
      ]),
    );
  }
}

/// Draws a Magic Pencil page's strokes (`ink/<page>.json`), scaled to fit.
class _StrokesPainter extends CustomPainter {
  _StrokesPainter(this.strokes, this.page);
  final List strokes;
  final Size page;

  static Color _color(String? hex) {
    final h = (hex ?? '#FF000000').replaceFirst('#', '');
    final v = int.tryParse(h.length == 6 ? 'FF$h' : h, radix: 16) ?? 0xFF000000;
    return Color(v);
  }

  @override
  void paint(Canvas canvas, Size size) {
    final k = size.width / page.width;
    canvas.scale(k);
    for (final s in strokes) {
      if (s is! Map) continue;
      final pts = (s['points'] as List? ?? const []).whereType<List>().toList();
      if (pts.isEmpty) continue;
      final tool = s['tool'] as String? ?? 'pen';
      final color = _color(s['color'] as String?);
      final paint = Paint()
        ..color = tool == 'highlighter' ? color.withValues(alpha: .35) : color
        ..strokeWidth = ((s['width'] as num?)?.toDouble() ?? 2) * (tool == 'highlighter' ? 4 : 1)
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo((pts.first[0] as num).toDouble(), (pts.first[1] as num).toDouble());
      for (final p in pts.skip(1)) {
        path.lineTo((p[0] as num).toDouble(), (p[1] as num).toDouble());
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_StrokesPainter old) => old.strokes != strokes;
}

class _Picture extends StatelessWidget {
  const _Picture({required this.path, required this.alt, required this.load});
  final String? path;
  final String? alt;
  final NoteFileLoader load;

  @override
  Widget build(BuildContext context) {
    final p = path;
    if (p == null) return const _Unknown(type: 'image');
    return Semantics(image: true, label: alt ?? 'Picture', child: _FileImage(path: p, load: load, fit: BoxFit.fitWidth));
  }
}

class _Table extends StatelessWidget {
  const _Table({required this.rows});
  final List rows;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final data = [for (final r in rows) if (r is List) [for (final cell in r) '$cell']];
    if (data.isEmpty) return const SizedBox.shrink();
    final cols = data.map((r) => r.length).reduce((a, b) => a > b ? a : b);
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Table(
        defaultColumnWidth: const IntrinsicColumnWidth(),
        children: [
          for (final (i, r) in data.indexed)
            TableRow(
              decoration: i == 0 ? BoxDecoration(color: c.surfaceContainerLow) : null,
              children: [
                for (var j = 0; j < cols; j++)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: CockpitSpacing.md, vertical: CockpitSpacing.sm),
                    child: Text(
                      j < r.length ? r[j] : '',
                      style: i == 0 ? Theme.of(context).textTheme.titleSmall : Theme.of(context).textTheme.bodyMedium,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _Unknown extends StatelessWidget {
  const _Unknown({required this.type});
  final String type;

  @override
  Widget build(BuildContext context) => _Card(
        icon: Icons.extension_outlined,
        label: type,
        child: const Text('This part needs a newer Octopilot.'),
      );
}
