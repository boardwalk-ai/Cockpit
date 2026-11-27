import 'package:flutter/material.dart';

import '../../domain/notes_doc.dart';

/// A zero-width space kept at the start of every block's field, so a
/// backspace at the start of a block can be seen (it deletes this) and the
/// block joins the one above, as in Notes.
const blockGuard = '​';

/// The text of one block with its marks, drawn bold, italic, underlined,
/// struck through or as links. [plain] and the marks never include the guard.
class MarkedController extends TextEditingController {
  MarkedController(String text, this.marks) : super(text: '$blockGuard$text') {
    _last = text;
    selection = TextSelection.collapsed(offset: this.text.length);
  }

  List<TextMark> marks;
  String _last = '';

  /// Styles to give the next typed text at a collapsed cursor (B/I/U/S tapped
  /// with nothing selected).
  Set<MarkStyle> pending = {};

  /// The block's text without the guard.
  String get plain => text.startsWith(blockGuard) ? text.substring(1) : text;

  /// Whether the guard was deleted (a backspace at the start).
  bool get guardGone => !text.startsWith(blockGuard);

  /// The selection in [plain]'s offsets.
  (int, int) get range {
    final s = selection;
    if (!s.isValid) return (plain.length, plain.length);
    int p(int o) => (o - 1).clamp(0, plain.length);
    final a = p(s.start), b = p(s.end);
    return (a, b);
  }

  /// Puts the cursor at [offset] of [plain].
  void caretAt(int offset) => selection = TextSelection.collapsed(offset: offset.clamp(0, plain.length) + 1);

  /// Replaces the whole text (and marks), keeping the guard.
  void setPlain(String t, List<TextMark> m, {int? caret}) {
    marks = m;
    _last = t;
    value = TextEditingValue(text: '$blockGuard$t', selection: TextSelection.collapsed(offset: (caret ?? t.length).clamp(0, t.length) + 1));
  }

  /// Call after an edit: moves the marks with the text and gives typed text
  /// the pending styles. Returns false when nothing changed.
  bool sync() {
    if (guardGone) return false;
    final now = plain;
    if (now == _last) return false;
    final old = _last;
    marks = shiftMarks(marks, old, now);
    if (pending.isNotEmpty && now.length > old.length) {
      final (_, end) = range;
      final start = end - (now.length - old.length);
      for (final st in pending) {
        if (!hasStyle(marks, start, end, st)) marks = toggleStyle(marks, start, end, st, now.length);
      }
    }
    _last = now;
    return true;
  }

  @override
  set value(TextEditingValue v) {
    // the caret never goes before the guard
    final sel = v.selection;
    if (v.text.startsWith(blockGuard) && sel.isValid && (sel.start < 1 || sel.end < 1)) {
      v = v.copyWith(selection: TextSelection(baseOffset: sel.baseOffset < 1 ? 1 : sel.baseOffset, extentOffset: sel.extentOffset < 1 ? 1 : sel.extentOffset));
    }
    super.value = v;
  }

  @override
  TextSpan buildTextSpan({required BuildContext context, TextStyle? style, required bool withComposing}) {
    final t = text;
    if (!t.startsWith(blockGuard)) return TextSpan(text: t, style: style);
    final body = t.substring(1);
    final link = Theme.of(context).colorScheme.primary;
    // cut the text at every mark edge, style each piece
    final cuts = <int>{0, body.length};
    for (final m in marks) {
      cuts
        ..add(m.start.clamp(0, body.length))
        ..add(m.end.clamp(0, body.length));
    }
    final edges = cuts.toList()..sort();
    final spans = <InlineSpan>[const TextSpan(text: blockGuard)];
    for (var i = 0; i + 1 < edges.length; i++) {
      final a = edges[i], b = edges[i + 1];
      if (b <= a) continue;
      final on = marks.where((m) => m.start <= a && b <= m.end);
      final styles = {for (final m in on) ...m.styles};
      final href = on.map((m) => m.link).whereType<String>().firstOrNull;
      final deco = [
        if (styles.contains(MarkStyle.underline) || href != null) TextDecoration.underline,
        if (styles.contains(MarkStyle.strike)) TextDecoration.lineThrough,
      ];
      spans.add(TextSpan(
        text: body.substring(a, b),
        style: TextStyle(
          fontWeight: styles.contains(MarkStyle.bold) ? FontWeight.w700 : null,
          fontStyle: styles.contains(MarkStyle.italic) ? FontStyle.italic : null,
          decoration: deco.isEmpty ? null : TextDecoration.combine(deco),
          color: href != null ? link : null,
        ),
      ));
    }
    return TextSpan(style: style, children: spans);
  }
}
