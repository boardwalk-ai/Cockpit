import 'package:flutter/foundation.dart';

/// A note the student edits in the notes editor: the `.notes` format v1
/// (`docs/notes-file-format.md`). Text blocks are edited here; embeds (voice
/// quotes, materials, Magic Pencil pages, pictures) are moved and deleted, and
/// kept as they came.
class NotesDoc {
  NotesDoc({
    required this.id,
    required this.title,
    required this.blocks,
    required this.revision,
    this.course,
    this.source = const {},
    this.files = const {},
    this.modifiedAt,
  });

  final String id;
  String title;
  final List<DocBlock> blocks;
  int revision;
  final Map<String, dynamic>? course;
  final Map<String, dynamic> source;

  /// Package paths the server has for this note.
  final Set<String> files;
  final DateTime? modifiedAt;

  String? get courseName => course?['name'] as String?;

  factory NotesDoc.fromJson(Map<String, dynamic> j) => NotesDoc(
        id: j['id'] as String,
        title: j['title'] as String? ?? 'Untitled note',
        blocks: [
          for (final b in ((j['content'] as Map?)?['blocks'] as List? ?? const []))
            if (b is Map) DocBlock.fromJson(b.cast<String, dynamic>()),
        ],
        revision: (j['revision'] as num?)?.toInt() ?? 1,
        course: (j['course'] as Map?)?.cast<String, dynamic>(),
        source: (j['source'] as Map?)?.cast<String, dynamic>() ?? const {},
        files: {for (final f in (j['files'] as List? ?? const [])) f.toString()},
        modifiedAt: DateTime.tryParse(j['modifiedAt'] as String? ?? ''),
      );

  Map<String, dynamic> contentJson() => {'blocks': [for (final b in blocks) b.toJson()]};
}

/// The block types whose text is edited.
const textBlockTypes = {
  'paragraph', 'h1', 'h2', 'h3', 'bulleted', 'numbered', 'checklist', 'quote',
  'definition', 'keyIdea', 'formula', 'example', 'question', 'examHint', 'warning', 'assignment', 'summary',
};

/// OctoNotes' study blocks, shown as labelled callouts.
const academicLabels = {
  'definition': 'Definition',
  'keyIdea': 'Key idea',
  'formula': 'Formula',
  'example': 'Example',
  'question': 'Question',
  'examHint': 'Exam hint',
  'warning': 'Warning',
  'assignment': 'Assignment',
  'summary': 'Summary',
};

/// Inline styles a mark can carry.
enum MarkStyle { bold, italic, underline, strike }

/// A range of a block's text with styles, in UTF-16 units (Dart's own).
@immutable
class TextMark {
  const TextMark(this.start, this.end, {this.styles = const {}, this.link});

  final int start, end;
  final Set<MarkStyle> styles;
  final String? link;

  bool get isEmpty => end <= start || (styles.isEmpty && link == null);

  TextMark copyWith({int? start, int? end, Set<MarkStyle>? styles, String? link, bool clearLink = false}) =>
      TextMark(start ?? this.start, end ?? this.end, styles: styles ?? this.styles, link: clearLink ? null : (link ?? this.link));

  Map<String, dynamic> toJson() => {
        'start': start,
        'end': end,
        for (final s in styles) s.name: true,
        'link': ?link,
      };

  static TextMark? fromJson(Map<String, dynamic> j) {
    final s = (j['start'] as num?)?.toInt(), e = (j['end'] as num?)?.toInt();
    if (s == null || e == null) return null;
    return TextMark(s, e, styles: {for (final m in MarkStyle.values) if (j[m.name] == true) m}, link: j['link'] as String?);
  }

  @override
  bool operator ==(Object other) => other is TextMark && other.start == start && other.end == end && setEquals(other.styles, styles) && other.link == link;

  @override
  int get hashCode => Object.hash(start, end, Object.hashAllUnordered(styles), link);
}

class DocBlock {
  DocBlock({required this.id, required this.type, this.text = '', List<TextMark>? marks, this.indent = 0, this.checked = false, Map<String, dynamic>? raw})
      : marks = marks ?? [],
        raw = raw ?? {};

  final String id;
  String type;
  String text;
  List<TextMark> marks;
  int indent;
  bool checked;

  /// Everything else the block carries (origin, provenance, an embed's
  /// fields, a newer app's fields), written back as it came.
  final Map<String, dynamic> raw;

  bool get isText => textBlockTypes.contains(type);
  bool get isList => type == 'bulleted' || type == 'numbered' || type == 'checklist';

  factory DocBlock.fromJson(Map<String, dynamic> j) {
    final raw = Map<String, dynamic>.of(j)..removeWhere((k, _) => const {'id', 'type', 'text', 'marks', 'indent', 'checked'}.contains(k));
    return DocBlock(
      id: j['id'] as String? ?? '',
      type: j['type'] as String? ?? 'paragraph',
      text: j['text'] as String? ?? '',
      marks: [
        for (final m in (j['marks'] as List? ?? const []))
          if (m is Map) ?TextMark.fromJson(m.cast<String, dynamic>()),
      ],
      indent: ((j['indent'] as num?)?.toInt() ?? 0).clamp(0, 8),
      checked: j['checked'] == true,
      raw: raw,
    );
  }

  Map<String, dynamic> toJson() {
    final m = <String, dynamic>{...raw, 'id': id, 'type': type};
    if (isText || raw.containsKey('text') || text.isNotEmpty) m['text'] = text;
    if (isText) {
      final ms = normalizeMarks(marks, text.length);
      if (ms.isNotEmpty) m['marks'] = [for (final x in ms) x.toJson()];
      if (isList) m['indent'] = indent;
      if (type == 'checklist') m['checked'] = checked;
    }
    return m;
  }
}

/// Marks kept inside the text, empty ones dropped, touching ones with the
/// same styles merged, in order.
List<TextMark> normalizeMarks(List<TextMark> marks, int length) {
  final clipped = [
    for (final m in marks)
      if (m.start < length) m.copyWith(start: m.start.clamp(0, length), end: m.end.clamp(0, length)),
  ].where((m) => !m.isEmpty).toList()
    ..sort((a, b) => a.start != b.start ? a.start.compareTo(b.start) : a.end.compareTo(b.end));
  final out = <TextMark>[];
  for (final m in clipped) {
    final last = out.isEmpty ? null : out.last;
    if (last != null && last.end >= m.start && setEquals(last.styles, m.styles) && last.link == m.link) {
      out[out.length - 1] = last.copyWith(end: m.end > last.end ? m.end : last.end);
    } else {
      out.add(m);
    }
  }
  return out;
}

/// Moves marks along with an edit: [old] became [now]. Text typed inside or
/// at the end of a mark takes its styles (as in Notes); text deleted takes
/// its marks' coverage with it.
List<TextMark> shiftMarks(List<TextMark> marks, String old, String now) {
  if (old == now) return marks;
  var pre = 0;
  final maxPre = old.length < now.length ? old.length : now.length;
  while (pre < maxPre && old.codeUnitAt(pre) == now.codeUnitAt(pre)) {
    pre++;
  }
  var suf = 0;
  while (suf < old.length - pre && suf < now.length - pre && old.codeUnitAt(old.length - 1 - suf) == now.codeUnitAt(now.length - 1 - suf)) {
    suf++;
  }
  final delStart = pre, delEnd = old.length - suf; // replaced range in old
  final inserted = now.length - suf - pre;
  int move(int p, {required bool isEnd}) {
    if (p < delStart) return p;
    if (p > delEnd) return p - (delEnd - delStart) + inserted;
    // inside or at the edges of the replaced range
    if (isEnd) return delStart + inserted;
    return delStart;
  }

  return normalizeMarks([
    for (final m in marks)
      // a mark ending exactly where typing starts grows with it
      m.copyWith(start: move(m.start, isEnd: false), end: m.end == delStart && delStart == delEnd ? m.end + inserted : move(m.end, isEnd: true)),
  ], now.length);
}

/// Whether every character of [start, end) has [style].
bool hasStyle(List<TextMark> marks, int start, int end, MarkStyle style) {
  if (end <= start) {
    return marks.any((m) => m.styles.contains(style) && m.start < start && start <= m.end);
  }
  for (var i = start; i < end; i++) {
    if (!marks.any((m) => m.styles.contains(style) && m.start <= i && i < m.end)) return false;
  }
  return true;
}

/// Turns [style] on or off over [start, end).
List<TextMark> toggleStyle(List<TextMark> marks, int start, int end, MarkStyle style, int length) {
  if (end <= start) return marks;
  final on = !hasStyle(marks, start, end, style);
  final out = <TextMark>[];
  for (final m in marks) {
    if (!m.styles.contains(style) || m.end <= start || m.start >= end) {
      out.add(m);
      continue;
    }
    // split the mark around the range, removing the style inside it
    if (m.start < start) out.add(m.copyWith(end: start));
    if (m.end > end) out.add(m.copyWith(start: end));
    final rest = {...m.styles}..remove(style);
    final s = m.start < start ? start : m.start, e = m.end > end ? end : m.end;
    if (rest.isNotEmpty || m.link != null) out.add(TextMark(s, e, styles: rest, link: m.link));
  }
  if (on) out.add(TextMark(start, end, styles: {style}));
  return normalizeMarks(out, length);
}

/// Sets (or with null, removes) a link over [start, end).
List<TextMark> setLink(List<TextMark> marks, int start, int end, String? url, int length) {
  final out = <TextMark>[];
  for (final m in marks) {
    if (m.link == null || m.end <= start || m.start >= end) {
      out.add(m);
      continue;
    }
    if (m.start < start) out.add(m.copyWith(end: start));
    if (m.end > end) out.add(m.copyWith(start: end));
    if (m.styles.isNotEmpty) out.add(TextMark(m.start < start ? start : m.start, m.end > end ? end : m.end, styles: m.styles));
  }
  if (url != null && end > start) out.add(TextMark(start, end, link: url));
  return normalizeMarks(out, length);
}

/// Splits [marks] at [at]: the marks of the text before, and of the text after
/// (moved to start at 0).
(List<TextMark>, List<TextMark>) splitMarks(List<TextMark> marks, int at, int length) {
  final before = normalizeMarks([for (final m in marks) if (m.start < at) m.copyWith(end: m.end < at ? m.end : at)], at);
  final after = normalizeMarks([for (final m in marks) if (m.end > at) m.copyWith(start: (m.start > at ? m.start : at) - at, end: m.end - at)], length - at);
  return (before, after);
}

/// [b]'s marks appended after [aLength] characters of another block's text.
List<TextMark> joinMarks(List<TextMark> a, int aLength, List<TextMark> b, int bLength) =>
    normalizeMarks([...a, for (final m in b) m.copyWith(start: m.start + aLength, end: m.end + aLength)], aLength + bLength);

/// The marks of [start, end), moved to start at 0.
List<TextMark> sliceMarks(List<TextMark> marks, int start, int end) => normalizeMarks([
      for (final m in marks)
        if (m.end > start && m.start < end) m.copyWith(start: (m.start > start ? m.start : start) - start, end: (m.end < end ? m.end : end) - start),
    ], end - start);
