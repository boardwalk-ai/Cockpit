import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_digital_ink_recognition/google_mlkit_digital_ink_recognition.dart' as mlkit;

import '../data/api/octo_notes_api.dart';
import '../domain/ink_controller.dart';
import '../domain/ink_models.dart';

/// Reads a line of handwriting; null when there's nothing to read.
typedef InkReader = Future<({String text, double confidence})?> Function(List<Stroke> strokes);

/// A spelling or grammar fix the server proposes for a line: [from] in the
/// line's text becomes [to].
class InkFix {
  const InkFix({required this.from, required this.to, required this.kind});
  final String from;
  final String to;

  /// `spelling` | `grammar`
  final String kind;

  bool get isGrammar => kind == 'grammar';

  static InkFix? fromJson(Object? j) {
    if (j is! Map) return null;
    final from = j['from'], to = j['to'], kind = j['kind'];
    if (from is! String || to is! String || kind is! String) return null;
    return InkFix(from: from, to: to, kind: kind);
  }

  Map<String, dynamic> toJson() => {'from': from, 'to': to, 'kind': kind};
}

/// A line of handwriting as text, kept with the strokes it came from.
class InkLine {
  InkLine({required this.text, required this.strokeIds, required this.at, this.id, List<InkFix>? fixes})
      : fixes = fixes ?? [];
  String text;
  final List<String> strokeIds;
  final DateTime at;
  String? id;

  /// Proposed fixes still open, in the order they appear.
  final List<InkFix> fixes;

  /// The lecturer's words placed on the page, not handwriting.
  bool get isQuote => text.startsWith('“');
}

/// Magic Pencil with the server: loads the session's pages and strokes, then
/// sends every change (add, move or recolour, erase, new page). It watches
/// [InkController] and sends what differs from what the server has, so
/// undo, lasso and eraser need nothing of their own.
///
/// It also reads each line: about a second after the pen stops, the new pen
/// strokes are read on the device and the text is kept with the page.
class InkSync extends ChangeNotifier {
  InkSync({
    required this.api,
    required this.sessionId,
    required this.ink,
    required this.read,
    this.deviceId,
    this.pause = const Duration(milliseconds: 1200),
  }) {
    ink.live = true;
    ink.addListener(_changed);
  }

  final OctoNotesApi? api;
  final String sessionId;
  final InkController ink;
  final InkReader read;
  final String? deviceId;
  final Duration pause;

  /// Lines read, per page.
  final Map<String, List<InkLine>> lines = {};

  /// Reading a line right now.
  bool reading = false;

  // What the server has: stroke (as last sent) and its revision, per local id.
  final Map<String, Stroke> _sent = {};
  final Map<String, int> _rev = {};
  final Set<String> _pages = {};
  // The picture each page has on the server.
  final Map<String, String?> _imageSent = {};
  // Picture links, with when they were made (they expire).
  final Map<String, (String, DateTime)> _imageUrls = {};
  // A stroke erased then brought back by undo returns under a new id.
  final Map<String, String> _alias = {};
  final Set<String> _erased = {};
  // Strokes already read, or there before this visit.
  final Set<String> _seen = {};
  Timer? _flushTimer;
  Timer? _readTimer;
  bool _flushing = false;
  bool _disposed = false;

  String _server(String id) => _alias[id] ?? id;

  /// Lines on the page still backed by ink (erased ink takes its text away).
  List<InkLine> linesOf(InkPage p) {
    final live = {for (final s in p.strokes) s.id};
    return [for (final l in lines[p.id] ?? const <InkLine>[]) if (l.strokeIds.any(live.contains)) l];
  }

  Future<void> load() async {
    final a = api;
    if (a == null) return;
    final res = await a.inkPages(sessionId);
    final raw = [...(res['pages'] as List? ?? const []).cast<Map<String, dynamic>>()]
      ..sort((x, y) => ((x['ordinal'] as num?) ?? 0).compareTo((y['ordinal'] as num?) ?? 0));
    final pages = <InkPage>[];
    for (var i = 0; i < raw.length; i++) {
      final id = raw[i]['id'] as String;
      final strokes = await a.inkStrokes(id);
      final image = raw[i]['background'] == 'image' ? raw[i]['backgroundRef'] as String? : null;
      final page = InkPage(id: id, title: 'Page ${i + 1}', background: PaperBackground.blank, imageRef: image);
      _imageSent[id] = image;
      for (final j in (strokes['strokes'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        if (j['deletedAt'] != null) continue;
        final s = strokeFromJson(j, id);
        if (s == null) continue;
        page.strokes.add(s);
        _sent[s.id] = s;
        _rev[s.id] = (j['revision'] as num?)?.toInt() ?? 1;
        _seen.add(s.id);
      }
      _pages.add(id);
      pages.add(page);
      try {
        final r = await a.inkRecognitions(id);
        lines[id] = [
          for (final x in (r['items'] as List? ?? const []).cast<Map<String, dynamic>>())
            InkLine(
              id: x['id'] as String?,
              text: x['text'] as String? ?? '',
              strokeIds: [...(x['strokeIds'] as List? ?? const []).cast<String>()],
              at: DateTime.tryParse(x['createdAt'] as String? ?? '') ?? DateTime.now(),
              fixes: [for (final f in x['fixes'] as List? ?? const []) ?InkFix.fromJson(f)],
            ),
        ];
      } on Object {
        // Old server: no lines yet.
      }
    }
    ink.removeListener(_changed);
    ink.load(pages);
    ink.addListener(_changed);
    // A first visit: the blank page is new to the server.
    _changed();
    notifyListeners();
  }

  void _changed() {
    if (_disposed) return;
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(milliseconds: 400), () => unawaited(flush()));
    final pending = _unread();
    _readTimer?.cancel();
    if (pending.isNotEmpty) _readTimer = Timer(pause, () => unawaited(_readLine()));
  }

  List<Stroke> _unread() => [
        for (final s in ink.page.strokes)
          if ((s.tool == InkTool.pen || s.tool == InkTool.pencil) && !_seen.contains(s.id)) s,
      ];

  Future<void> _readLine() async {
    final strokes = _unread();
    if (strokes.isEmpty || _disposed) return;
    final pageId = ink.page.id;
    _seen.addAll(strokes.map((s) => s.id));
    reading = true;
    notifyListeners();
    try {
      final r = await read(strokes);
      final text = r?.text.trim() ?? '';
      if (text.isEmpty || _disposed) return;
      final line = InkLine(text: text, strokeIds: [for (final s in strokes) s.id], at: DateTime.now());
      (lines[pageId] ??= []).add(line);
      notifyListeners();
      final a = api;
      if (a != null) {
        await flush(); // the server needs the strokes first
        final saved = await a.addInkRecognition(pageId, [for (final id in line.strokeIds) _server(id)], text, r!.confidence);
        line.id = saved['id'] as String?;
        unawaited(_proofread(line));
      }
    } on Object catch (e) {
      debugPrint('ink read: $e');
    } finally {
      reading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Asks the server for spelling and grammar fixes to the line.
  Future<void> _proofread(InkLine line) async {
    final a = api, id = line.id;
    if (a == null || id == null || line.text.startsWith(r'$$')) return;
    try {
      final res = await a.proofreadInk(id);
      if (_disposed) return;
      line.fixes
        ..clear()
        ..addAll([for (final f in res['fixes'] as List? ?? const []) ?InkFix.fromJson(f)]);
      if (line.fixes.isNotEmpty) notifyListeners();
    } on Object catch (e) {
      // An older server, or offline: the line just stays as read.
      debugPrint('ink proofread: $e');
    }
  }

  /// Takes [fix] into the line's text (the ink stays as written).
  Future<void> acceptFix(InkLine line, InkFix fix) async {
    final i = line.text.indexOf(fix.from);
    line.fixes.remove(fix);
    if (i >= 0) line.text = line.text.replaceRange(i, i + fix.from.length, fix.to);
    // A fix whose words the change took away no longer applies.
    line.fixes.removeWhere((f) => !line.text.contains(f.from));
    notifyListeners();
    final a = api, id = line.id;
    if (a == null || id == null) return;
    try {
      await a.correctInkLine(id, line.text, [for (final f in line.fixes) f.toJson()]);
    } on Object catch (e) {
      debugPrint('ink fix: $e');
    }
  }

  /// Every open fix on [page], one line after another.
  Future<void> acceptAll(InkPage page) async {
    for (final l in linesOf(page)) {
      for (final f in [...l.fixes]) {
        await acceptFix(l, f);
      }
    }
  }

  /// Open fixes on [page].
  int fixCount(InkPage page) => linesOf(page).fold(0, (n, l) => n + l.fixes.length);

  /// Puts the lecturer's [words] on the page under the last ink, as a quote,
  /// and keeps them with the page's text.
  Future<void> addQuote(String words, {double left = 28}) async {
    final w = words.trim();
    if (w.isEmpty) return;
    final page = ink.page;
    var bottom = 24.0;
    for (final s in page.strokes) {
      final b = s.isQuote ? quoteRect(s) : s.bounds;
      if (b.bottom > bottom) bottom = b.bottom;
    }
    final text = '“$w”';
    final stroke = Stroke(
      id: ink.newStrokeId(),
      tool: InkTool.text,
      points: [Offset(left, bottom + 14)],
      pressures: const [1],
      color: ink.color,
      width: 2,
      pageId: page.id,
      text: text,
    );
    ink.beginEdit();
    _seen.add(stroke.id);
    ink.addStroke(stroke);
    final line = InkLine(text: text, strokeIds: [stroke.id], at: DateTime.now());
    (lines[page.id] ??= []).add(line);
    notifyListeners();
    final a = api;
    if (a == null) return;
    try {
      await flush(); // the server needs the stroke first
      final saved = await a.addInkRecognition(page.id, [_server(stroke.id)], text, 1);
      line.id = saved['id'] as String?;
    } on Object catch (e) {
      debugPrint('ink quote: $e');
    }
  }

  // ── Pictures to write on ─────────────────────────────────────────────────

  /// A new page that is [bytes], a photo: it shows at once from the bytes,
  /// and becomes the session's own picture once it's uploaded.
  Future<InkPage> addPhotoPage(Uint8List bytes, {String filename = 'page.jpg'}) async {
    final page = ink.addPage(localImage: bytes);
    final a = api;
    if (a == null) return page;
    final m = await a.uploadMaterial(sessionId, bytes, filename, filename.toLowerCase().endsWith('.png') ? 'image/png' : 'image/jpeg');
    page.imageRef = '${m['id']}:1';
    notifyListeners();
    unawaited(flush());
    return page;
  }

  /// One page per page of the PDF in [bytes], each to write on. The server
  /// turns the PDF into pictures first; [onProgress] hears how far it got.
  /// Returns how many pages were added.
  Future<int> addPdfPages(
    Uint8List bytes, {
    String filename = 'document.pdf',
    void Function(String status)? onProgress,
    Duration every = const Duration(milliseconds: 1500),
    Duration patience = const Duration(minutes: 2),
  }) async {
    final a = api;
    if (a == null) throw StateError('PDF pages need the OctoNotes server.');
    onProgress?.call('Uploading the PDF…');
    final m = await a.uploadMaterial(sessionId, bytes, filename, 'application/pdf');
    final id = m['id'] as String;
    final until = DateTime.now().add(patience);
    while (true) {
      if (_disposed) return 0;
      final pages = (await a.materialPages(id)).cast<Map<String, dynamic>>();
      final ready = [
        for (final p in pages)
          if (p['hasImage'] == true) (p['number'] as num).toInt(),
      ]..sort();
      if (pages.isNotEmpty && ready.length == pages.length) {
        for (final n in ready) {
          ink.addPage(imageRef: '$id:$n');
        }
        // Back to the first of them.
        ink.setPage(ink.pageCount - ready.length);
        notifyListeners();
        unawaited(flush());
        return ready.length;
      }
      if (pages.isNotEmpty && ready.isEmpty) {
        throw StateError("Couldn't turn that PDF into pages.");
      }
      if (DateTime.now().isAfter(until)) throw StateError('The PDF is taking too long. Try again in a moment.');
      onProgress?.call(pages.isEmpty ? 'Turning the PDF into pages…' : 'Preparing ${pages.length} pages…');
      await Future<void>.delayed(every);
    }
  }

  /// A link to the page's picture (links last 15 minutes; this keeps one
  /// for 12).
  Future<String?> imageUrl(InkPage page) async {
    final ref = page.imageRef, a = api;
    if (ref == null || a == null) return null;
    final cached = _imageUrls[ref];
    if (cached != null && DateTime.now().difference(cached.$2) < const Duration(minutes: 12)) return cached.$1;
    final i = ref.lastIndexOf(':');
    if (i <= 0) return null;
    final res = await a.materialPageImage(ref.substring(0, i), int.tryParse(ref.substring(i + 1)) ?? 1);
    final url = res['url'] as String?;
    if (url != null) _imageUrls[ref] = (url, DateTime.now());
    return url;
  }

  // ── Highlights ───────────────────────────────────────────────────────────

  /// Where a line's ink sits on [page]: the bounds of its pen strokes.
  Rect? lineRect(InkPage page, InkLine line) {
    Rect? r;
    for (final s in page.strokes) {
      if (!line.strokeIds.contains(s.id)) continue;
      final b = s.isQuote ? quoteRect(s) : _inkBounds(s);
      r = r == null ? b : r.expandToInclude(b);
    }
    return r;
  }

  /// The line a highlighter stroke [s] runs along, if it runs along one: it
  /// covers most of its own length inside the line's height.
  InkLine? lineUnder(InkPage page, Stroke s) {
    final h = _inkBounds(s);
    if (h.width < 12) return null;
    InkLine? best;
    var bestCover = 0.0;
    for (final l in linesOf(page)) {
      final r = lineRect(page, l);
      if (r == null) continue;
      final band = r.inflate(r.height * 0.25);
      if (h.center.dy < band.top || h.center.dy > band.bottom) continue;
      final cover = (math.min(h.right, r.right) - math.max(h.left, r.left)) / h.width;
      if (cover > 0.5 && cover > bestCover) {
        best = l;
        bestCover = cover;
      }
    }
    return best;
  }

  /// Lines on [page] that a highlighter stroke runs along.
  Set<InkLine> highlightedOn(InkPage page) => {
        for (final s in page.strokes)
          if (s.tool == InkTool.highlighter) ?lineUnder(page, s),
      };

  /// A freehand highlighter stroke laid neatly along the line it covers: one
  /// straight band through the middle of the writing, as wide as the stroke
  /// went. Strokes that cover no line stay as drawn.
  Stroke snapHighlight(InkPage page, Stroke s) {
    final l = lineUnder(page, s);
    if (l == null) return s;
    final r = lineRect(page, l)!;
    final h = _inkBounds(s);
    final y = r.center.dy;
    final from = math.max(h.left, r.left - 6), to = math.min(h.right, r.right + 6);
    // The painter draws a highlighter at five times its width.
    final width = (r.height * 0.62 / 5).clamp(1.0, 14.0);
    return Stroke(
      id: s.id,
      tool: s.tool,
      points: [Offset(from, y), Offset(to, y)],
      pressures: const [1, 1],
      color: s.color,
      width: width,
      pageId: s.pageId,
      audioTimestamp: s.audioTimestamp,
    );
  }

  static Rect _inkBounds(Stroke s) {
    if (s.points.isEmpty) return Rect.zero;
    var r = Rect.fromPoints(s.points.first, s.points.first);
    for (final p in s.points) {
      r = r.expandToInclude(Rect.fromPoints(p, p));
    }
    return r;
  }

  /// Reads [strokes] as a formula on the server. It replaces any text read
  /// from the same ink. Returns the LaTeX.
  Future<String> readFormula(List<Stroke> strokes) async {
    final a = api;
    if (a == null) throw StateError('Formulas need the OctoNotes server.');
    final pageId = ink.page.id;
    final ids = [for (final s in strokes) s.id];
    _seen.addAll(ids);
    reading = true;
    notifyListeners();
    try {
      await flush(); // the server needs the strokes first
      final r = await a.inkFormula(pageId, [for (final id in ids) _server(id)]);
      lines[pageId]?.removeWhere((l) => l.strokeIds.every(ids.contains));
      (lines[pageId] ??= []).add(InkLine(id: r['id'] as String?, text: r['text'] as String, strokeIds: ids, at: DateTime.now()));
      return r['latex'] as String;
    } finally {
      reading = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Sends what changed since the last send.
  Future<void> flush() async {
    final a = api;
    if (a == null || _flushing || _disposed) return;
    _flushing = true;
    try {
      for (final p in ink.pages) {
        final image = p.imageRef;
        if (!_pages.contains(p.id)) {
          await a.addInkPage(sessionId, id: p.id, background: image == null ? 'blank' : 'image', backgroundRef: image);
          _pages.add(p.id);
          _imageSent[p.id] = image;
        } else if (_imageSent[p.id] != image) {
          await a.setInkPageBackground(p.id, image == null ? 'blank' : 'image', backgroundRef: image);
          _imageSent[p.id] = image;
        }
        final ops = <Map<String, dynamic>>[];
        final here = {for (final s in p.strokes) s.id: s};
        for (final s in p.strokes) {
          final before = _sent[s.id];
          if (identical(before, s) && !_erased.contains(s.id)) continue;
          if (before == null || _erased.contains(s.id)) {
            if (_erased.remove(s.id)) _alias[s.id] = OctoNotesApi.newId();
            ops.add({'clientOpId': OctoNotesApi.newId(), 'op': 'add', 'strokeId': _server(s.id), 'stroke': strokeToJson(s)});
          } else {
            ops.add({
              'clientOpId': OctoNotesApi.newId(),
              'op': 'update',
              'strokeId': _server(s.id),
              'baseRevision': _rev[s.id] ?? 1,
              'stroke': strokeToJson(s),
            });
          }
          _sent[s.id] = s;
        }
        for (final id in [..._sent.keys]) {
          if (_sent[id]!.pageId == p.id && !here.containsKey(id) && !_erased.contains(id)) {
            ops.add({'clientOpId': OctoNotesApi.newId(), 'op': 'erase', 'strokeId': _server(id)});
            _erased.add(id);
          }
        }
        if (ops.isEmpty) continue;
        final res = await a.strokeOps(p.id, ops, deviceId: deviceId);
        for (final r in (res['results'] as List? ?? const []).cast<Map<String, dynamic>>()) {
          final st = r['stroke'] as Map<String, dynamic>?;
          if (st == null) continue;
          final local = _alias.entries.where((e) => e.value == st['id']).firstOrNull?.key ?? st['id'] as String;
          _rev[local] = (st['revision'] as num?)?.toInt() ?? 1;
        }
      }
    } on Object catch (e) {
      // Offline: strokes the server never took go again with the next change.
      // shortcut: a failed move or erase isn't retried; queue ops like
      // BlockSyncEngine if that shows up in use.
      debugPrint('ink sync: $e');
      _sent.removeWhere((id, _) => !_rev.containsKey(id) && !_erased.contains(id));
    } finally {
      _flushing = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _flushTimer?.cancel();
    _readTimer?.cancel();
    ink.removeListener(_changed);
    unawaited(flush()); // the last strokes still go out
    _disposed = true;
    super.dispose();
  }
}

// ---------------------------------------------------------------------------
// Stroke format v1: [u8 1][u32 count][count × (f32 x, f32 y, f32 pressure)], LE.
// ---------------------------------------------------------------------------

String encodePoints(List<Offset> pts, List<double> pressures) {
  final b = ByteData(5 + pts.length * 12)
    ..setUint8(0, 1)
    ..setUint32(1, pts.length, Endian.little);
  for (var i = 0; i < pts.length; i++) {
    b
      ..setFloat32(5 + i * 12, pts[i].dx, Endian.little)
      ..setFloat32(9 + i * 12, pts[i].dy, Endian.little)
      ..setFloat32(13 + i * 12, i < pressures.length ? pressures[i] : 1, Endian.little);
  }
  return base64Encode(b.buffer.asUint8List());
}

(List<Offset>, List<double>)? decodePoints(String b64) {
  final bytes = base64Decode(b64);
  if (bytes.length < 5 || bytes[0] != 1) return null;
  final d = ByteData.sublistView(bytes);
  final n = d.getUint32(1, Endian.little);
  if (bytes.length != 5 + n * 12) return null;
  return (
    [for (var i = 0; i < n; i++) Offset(d.getFloat32(5 + i * 12, Endian.little), d.getFloat32(9 + i * 12, Endian.little))],
    [for (var i = 0; i < n; i++) d.getFloat32(13 + i * 12, Endian.little)],
  );
}

String _hex(Color c) => '#${c.toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()}';

Color _color(String? v) {
  final h = v?.replaceFirst('#', '') ?? '';
  final n = int.tryParse(h, radix: 16);
  if (n == null) return const Color(0xFF16213E);
  return Color(h.length == 6 ? 0xFF000000 | n : n);
}

Map<String, dynamic> strokeToJson(Stroke s) => {
      'tool': s.tool.name,
      'points': encodePoints(s.points, s.pressures),
      'color': _hex(s.color),
      'width': s.width,
      'text': ?s.text,
    };

Stroke? strokeFromJson(Map<String, dynamic> j, String pageId) {
  final tool = InkTool.values.where((t) => t.name == j['tool']).firstOrNull;
  final pts = decodePoints(j['points'] as String? ?? '');
  if (tool == null || pts == null) return null;
  return Stroke(
    id: j['id'] as String,
    tool: tool,
    points: pts.$1,
    pressures: pts.$2,
    color: _color(j['color'] as String?),
    width: (j['width'] as num?)?.toDouble() ?? 2,
    pageId: pageId,
    text: j['text'] as String?,
    revision: (j['revision'] as num?)?.toInt() ?? 1,
  );
}

// ---------------------------------------------------------------------------
// On-device reading (Google ML Kit digital ink, English).
// ---------------------------------------------------------------------------

/// Reads English handwriting on the phone. The model (~20 MB) downloads once,
/// the first time it's needed; until then lines wait and are read after.
class DeviceInkReader {
  static const _model = 'en-US';
  final _recognizer = mlkit.DigitalInkRecognizer(languageCode: _model);
  Future<bool>? _ready;

  Future<bool> _ensure() => _ready ??= () async {
        final m = mlkit.DigitalInkRecognizerModelManager();
        if (await m.isModelDownloaded(_model)) return true;
        return m.downloadModel(_model, isWifiRequired: false);
      }();

  Future<({String text, double confidence})?> call(List<Stroke> strokes) async {
    if (strokes.isEmpty) return null;
    if (!await _ensure()) {
      _ready = null; // try the download again next time
      return null;
    }
    final ink = mlkit.Ink();
    // Our points carry no time; a steady 10 ms between them keeps the order.
    var t = DateTime.now().millisecondsSinceEpoch;
    for (final s in strokes) {
      final st = mlkit.Stroke();
      for (final p in s.points) {
        st.points.add(mlkit.StrokePoint(x: p.dx, y: p.dy, t: t += 10));
      }
      ink.strokes.add(st);
    }
    final c = await _recognizer.recognize(ink);
    if (c.isEmpty) return null;
    // ML Kit's score is a cost (lower is better); keep a rough 0..1.
    return (text: c.first.text, confidence: (1 / (1 + c.first.score)).clamp(0.0, 1.0));
  }

  Future<void> close() => _recognizer.close();
}
