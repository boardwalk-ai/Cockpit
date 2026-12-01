import 'dart:async';

import 'package:cockpit_module/cockpit_module.dart' show HostMenuButton;
import 'package:cockpit_ui/cockpit_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import '../../application/session_providers.dart';
import '../../data/api/notes_api_client.dart';
import '../../data/api/octo_notes_api.dart';
import '../../domain/notes_doc.dart';
import '../widgets/octo_widgets.dart';
import 'doc_embeds.dart';
import 'marked_controller.dart';

/// Reading column from DESIGN.md.
const _reading = 760.0;

/// The notes editor: an Notes note as a quiet page, as in Apple Notes.
/// Write and format text, lists and checklists, add pictures and links;
/// voice quotes, slides and Magic Pencil pages stay as they came. Every change
/// saves itself.
class NotesEditorPage extends ConsumerStatefulWidget {
  const NotesEditorPage({super.key, this.docId, this.finalNotesId});

  /// An existing note, or the note made from these final notes.
  final String? docId;
  final String? finalNotesId;

  @override
  ConsumerState<NotesEditorPage> createState() => _NotesEditorPageState();
}

enum _Save { saved, saving, offline }

class _NotesEditorPageState extends ConsumerState<NotesEditorPage> {
  OctoNotesApi? get _api => ref.read(octoNotesApiProvider);

  NotesDoc? _doc;
  String? _error;
  final _ctl = <String, MarkedController>{};
  final _focus = <String, FocusNode>{};
  String? _focused;
  final _title = TextEditingController();
  final _files = <String, Future<Uint8List?>>{};
  final _scroll = ScrollController();

  Timer? _debounce;
  var _save = _Save.saved;
  var _saving = false;
  var _dirty = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    if (_dirty) unawaited(_saveNow());
    for (final c in _ctl.values) {
      c.dispose();
    }
    for (final f in _focus.values) {
      f.dispose();
    }
    _title.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = _api;
    if (api == null) {
      setState(() => _error = 'Sign in to open your notes.');
      return;
    }
    try {
      final doc = widget.docId != null ? await api.notesDoc(widget.docId!) : await api.createNotesDoc(finalNotesId: widget.finalNotesId);
      if (!mounted) return;
      _title.text = doc.title;
      for (final b in doc.blocks.where((b) => b.isText)) {
        _attach(b);
      }
      setState(() => _doc = doc);
    } on NotesApiException catch (e) {
      if (mounted) setState(() => _error = e.statusCode == 404 ? 'This note is no longer here.' : e.message);
    } on Object {
      if (mounted) setState(() => _error = "Couldn't open the note. Check your connection and try again.");
    }
  }

  // ── blocks ──────────────────────────────────────────────────────────────

  void _attach(DocBlock b) {
    final c = MarkedController(b.text, b.marks);
    final f = FocusNode();
    f.addListener(() {
      if (f.hasFocus && _focused != b.id) setState(() => _focused = b.id);
    });
    _ctl[b.id] = c;
    _focus[b.id] = f;
  }

  void _detach(String id) {
    final c = _ctl.remove(id);
    final f = _focus.remove(id);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      c?.dispose();
      f?.dispose();
    });
  }

  DocBlock? get _current {
    final d = _doc;
    if (d == null) return null;
    return d.blocks.where((b) => b.id == _focused && b.isText).firstOrNull;
  }

  void _focusAt(DocBlock b, int caret) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final c = _ctl[b.id];
      if (c == null) return;
      _focus[b.id]?.requestFocus();
      c.caretAt(caret);
    });
  }

  DocBlock _newBlock(String type, {String text = '', List<TextMark>? marks, int indent = 0}) {
    final b = DocBlock(id: OctoNotesApi.newId(), type: type, text: text, marks: marks, indent: indent, raw: {'origin': 'student'});
    _attach(b);
    return b;
  }

  /// A block's field changed: a newline splits it, a backspace at its start
  /// joins it to the block above, anything else just moves its marks.
  void _changed(DocBlock b) {
    final d = _doc!;
    final c = _ctl[b.id]!;
    final i = d.blocks.indexOf(b);
    if (c.guardGone) {
      final rest = c.text;
      final prev = i > 0 ? d.blocks[i - 1] : null;
      if (prev != null && prev.isText) {
        final pc = _ctl[prev.id]!;
        final at = pc.plain.length;
        final joined = '${pc.plain}$rest';
        final marks = joinMarks(pc.marks, at, shiftMarks(c.marks, b.text, rest), rest.length);
        setState(() {
          d.blocks.removeAt(i);
          prev.text = joined;
          prev.marks = marks;
          pc.setPlain(joined, marks, caret: at);
        });
        _detach(b.id);
        _focusAt(prev, at);
        HapticFeedback.selectionClick();
      } else {
        // nothing to join: an empty list item or heading becomes text
        setState(() {
          c.setPlain(rest, shiftMarks(c.marks, b.text, rest), caret: 0);
          if (b.type != 'paragraph' && rest.isEmpty) b.type = 'paragraph';
          b.text = rest;
        });
      }
      _touch();
      return;
    }
    final now = c.plain;
    if (now.contains('\n')) {
      _split(b, now);
      return;
    }
    if (c.sync()) {
      b.text = now;
      b.marks = c.marks;
      _touch();
    }
  }

  void _split(DocBlock b, String now) {
    final d = _doc!;
    final c = _ctl[b.id]!;
    // the marks as if the newlines were ordinary text
    final marks = shiftMarks(c.marks, b.text, now);
    final lines = now.split('\n');
    // Enter on an empty list item ends the list
    if (b.isList && lines.length == 2 && lines.every((l) => l.isEmpty)) {
      setState(() {
        b.type = 'paragraph';
        b.indent = 0;
        b.text = '';
        b.marks = [];
        c.setPlain('', []);
      });
      HapticFeedback.selectionClick();
      _touch();
      return;
    }
    final nextType = b.isList ? b.type : 'paragraph';
    final pieces = <(String, List<TextMark>)>[];
    var from = 0;
    for (final line in lines) {
      pieces.add((line, sliceMarks(marks, from, from + line.length)));
      from += line.length + 1;
    }
    final i = d.blocks.indexOf(b);
    final added = <DocBlock>[];
    setState(() {
      b.text = pieces.first.$1;
      b.marks = normalizeMarks(pieces.first.$2, b.text.length);
      c.setPlain(b.text, b.marks);
      for (final (text, m) in pieces.skip(1)) {
        added.add(_newBlock(nextType, text: text, marks: normalizeMarks(m, text.length), indent: b.isList ? b.indent : 0));
      }
      d.blocks.insertAll(i + 1, added);
    });
    _focusAt(added.last, 0);
    HapticFeedback.lightImpact();
    _touch();
  }

  void _setType(DocBlock b, String type) {
    HapticFeedback.selectionClick();
    setState(() {
      b.type = b.type == type && type != 'paragraph' ? 'paragraph' : type;
      if (!b.isList) b.indent = 0;
    });
    _touch();
  }

  void _indent(DocBlock b, int by) {
    if (!b.isList) return;
    HapticFeedback.selectionClick();
    setState(() => b.indent = (b.indent + by).clamp(0, 8));
    _touch();
  }

  void _style(MarkStyle s) {
    final b = _current;
    if (b == null) return;
    final c = _ctl[b.id]!;
    final (start, end) = c.range;
    HapticFeedback.selectionClick();
    setState(() {
      if (start == end) {
        c.pending.contains(s) ? c.pending.remove(s) : c.pending.add(s);
      } else {
        c.marks = toggleStyle(c.marks, start, end, s, c.plain.length);
        b.marks = c.marks;
      }
    });
    _touch();
  }

  Future<void> _link() async {
    final b = _current;
    if (b == null) return;
    final c = _ctl[b.id]!;
    final (start, end) = c.range;
    final existing = c.marks.where((m) => m.link != null && m.start <= start && end <= m.end).firstOrNull?.link;
    final url = await showDialog<String>(context: context, builder: (_) => _LinkDialog(initial: existing));
    if (url == null || !mounted) return;
    setState(() {
      if (url.isEmpty) {
        c.marks = setLink(c.marks, start, end, null, c.plain.length);
      } else if (start == end) {
        // no selection: the link's address becomes its text
        final t = c.plain;
        final text = '${t.substring(0, start)}$url${t.substring(start)}';
        final moved = shiftMarks(c.marks, t, text);
        c.setPlain(text, setLink(moved, start, start + url.length, url, text.length), caret: start + url.length);
      } else {
        c.marks = setLink(c.marks, start, end, url, c.plain.length);
      }
      b.text = c.plain;
      b.marks = c.marks;
    });
    _focusAt(b, c.range.$2);
    _touch();
  }

  Future<void> _picture() async {
    final d = _doc, api = _api;
    if (d == null || api == null) return;
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 4096, maxHeight: 4096, imageQuality: 88);
    if (picked == null || !mounted) return;
    final bytes = await picked.readAsBytes();
    final name = picked.name.toLowerCase();
    final type = name.endsWith('.png') ? 'image/png' : name.endsWith('.webp') ? 'image/webp' : 'image/jpeg';
    try {
      final path = await api.uploadNotesPicture(d.id, bytes, picked.name, type);
      if (!mounted) return;
      d.files.add(path);
      _files[path] = Future.value(bytes);
      final at = _current == null ? d.blocks.length : d.blocks.indexOf(_current!) + 1;
      final img = DocBlock(id: OctoNotesApi.newId(), type: 'image', raw: {'src': path, 'alt': ''});
      final after = _newBlock('paragraph');
      setState(() => d.blocks.insertAll(at, [img, after]));
      _focusAt(after, 0);
      HapticFeedback.lightImpact();
      _touch();
    } on NotesApiException catch (e) {
      _say(e.message);
    } on Object {
      _say("Couldn't add the picture. Try again.");
    }
  }

  Future<void> _embedMenu(DocBlock b) async {
    final d = _doc!;
    final i = d.blocks.indexOf(b);
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (i > 0) ListTile(leading: const Icon(Icons.arrow_upward_rounded), title: const Text('Move up'), onTap: () => Navigator.pop(context, 'up')),
          if (i < d.blocks.length - 1) ListTile(leading: const Icon(Icons.arrow_downward_rounded), title: const Text('Move down'), onTap: () => Navigator.pop(context, 'down')),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.error),
            title: Text('Delete', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (pick == null || !mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      switch (pick) {
        case 'up':
          d.blocks.insert(i - 1, d.blocks.removeAt(i));
        case 'down':
          d.blocks.insert(i + 1, d.blocks.removeAt(i));
        case 'delete':
          d.blocks.removeAt(i);
      }
    });
    _touch();
  }

  // ── saving ──────────────────────────────────────────────────────────────

  void _touch() {
    _dirty = true;
    if (_save != _Save.saving) setState(() => _save = _Save.saving);
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 900), _saveNow);
  }

  Future<void> _saveNow() async {
    final d = _doc, api = _api;
    if (d == null || api == null || _saving || !_dirty) return;
    _saving = true;
    _dirty = false;
    final title = _title.text.trim().isEmpty ? 'Untitled note' : _title.text.trim();
    try {
      try {
        d.revision = await api.saveNotesDoc(d.id, baseRevision: d.revision, title: title, content: d.contentJson());
      } on NotesApiException catch (e) {
        if (e.statusCode != 409) rethrow;
        // changed on another device: keep what is on this screen, on top of it
        d.revision = (e.details?['revision'] as num?)?.toInt() ?? (await api.notesDoc(d.id)).revision;
        d.revision = await api.saveNotesDoc(d.id, baseRevision: d.revision, title: title, content: d.contentJson());
        _say('This note was also changed on another device. Your version is kept.');
      }
      if (mounted) setState(() => _save = _dirty ? _Save.saving : _Save.saved);
    } on NotesApiException catch (e) {
      _dirty = true;
      if (mounted) {
        setState(() => _save = _Save.offline);
        if (e.statusCode == 400) _say(e.message);
      }
    } on Object {
      _dirty = true;
      if (mounted) setState(() => _save = _Save.offline);
    } finally {
      _saving = false;
    }
    if (_dirty && mounted) {
      _debounce?.cancel();
      _debounce = Timer(Duration(seconds: _save == _Save.offline ? 5 : 1), _saveNow);
    }
  }

  void _say(String m) {
    if (!mounted) return;
    ScaffoldMessenger.maybeOf(context)
      ?..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(m)));
  }

  Future<Uint8List?> _file(String path) => _files[path] ??= () async {
        final d = _doc, api = _api;
        if (d == null || api == null) return null;
        try {
          return Uint8List.fromList(await api.notesDocFile(d.id, path));
        } on Object {
          _files.remove(path);
          return null;
        }
      }();

  Future<void> _more() async {
    final pick = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(leading: const Icon(Icons.save_alt_rounded), title: const Text('Save as a .notes file'), onTap: () => Navigator.pop(context, 'file')),
          ListTile(
            leading: Icon(Icons.delete_outline_rounded, color: Theme.of(context).colorScheme.error),
            title: Text('Delete note', style: TextStyle(color: Theme.of(context).colorScheme.error)),
            onTap: () => Navigator.pop(context, 'delete'),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (!mounted || pick == null) return;
    final d = _doc!, api = _api!;
    if (pick == 'file') {
      await _saveNow();
      try {
        final bytes = Uint8List.fromList(await api.notesDocDownload(d.id));
        final name = '${(_title.text.trim().isEmpty ? 'Note' : _title.text.trim()).replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ')}.notes';
        final saved = await FilePicker.platform.saveFile(dialogTitle: 'Save the note', fileName: name, bytes: bytes);
        if (saved != null) {
          HapticFeedback.mediumImpact();
          _say('Saved $name');
        }
      } on Object {
        _say("Couldn't save the file. Try again.");
      }
    } else if (pick == 'delete') {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Delete this note?'),
          content: const Text('The lecture and its final notes stay in Notes.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Delete')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
      try {
        _dirty = false;
        await api.deleteNotesDoc(d.id);
        HapticFeedback.mediumImpact();
        if (mounted) context.canPop() ? context.pop() : context.go('/notes');
      } on Object {
        _say("Couldn't delete the note. Try again.");
      }
    }
  }

  // ── the page ────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final d = _doc;
    return PopScope(
      onPopInvokedWithResult: (_, _) {
        if (_dirty) unawaited(_saveNow());
      },
      child: Scaffold(
        backgroundColor: c.surface,
        body: SafeArea(
          child: Column(children: [
            _TopBar(
              where: [if (d?.courseName != null) d!.courseName!, switch (_save) { _Save.saved => 'Saved', _Save.saving => 'Saving…', _Save.offline => 'Not saved yet' }].join(' · '),
              offline: _save == _Save.offline,
              onMore: d == null ? null : _more,
            ),
            Expanded(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 350),
                child: _error != null
                    ? _Message(key: const ValueKey('error'), text: _error!, onRetry: () {
                        setState(() => _error = null);
                        _load();
                      })
                    : d == null
                        ? const Center(key: ValueKey('loading'), child: CircularProgressIndicator(strokeWidth: 2.5))
                        : _page(context, d),
              ),
            ),
            if (d != null)
              _Toolbar(
                onAa: _aa,
                onChecklist: () {
                  final b = _current;
                  if (b != null) _setType(b, 'checklist');
                },
                onList: () {
                  final b = _current;
                  if (b != null) _setType(b, 'bulleted');
                },
                onPicture: _picture,
                onLink: _link,
                onDone: () => FocusScope.of(context).unfocus(),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _page(BuildContext context, NotesDoc d) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final date = d.modifiedAt?.toLocal();
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: _reading),
        child: ListView.builder(
      key: const ValueKey('page'),
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(CockpitSpacing.xl, CockpitSpacing.xs, CockpitSpacing.xl, 120),
      itemCount: d.blocks.length + 2,
      itemBuilder: (context, i) {
        if (i == 0) {
          return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            if (date != null)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Center(child: Text(MaterialLocalizations.of(context).formatMediumDate(date), style: t.labelSmall?.copyWith(color: c.onSurfaceVariant))),
              ),
            TextField(
              controller: _title,
              onChanged: (_) => _touch(),
              maxLines: null,
              textCapitalization: TextCapitalization.sentences,
              style: t.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
              decoration: const InputDecoration(border: InputBorder.none, hintText: 'Title', isCollapsed: true, contentPadding: EdgeInsets.symmetric(vertical: CockpitSpacing.md)),
            ),
          ]);
        }
        if (i == d.blocks.length + 1) {
          // tap below the last line: keep writing there
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              final last = d.blocks.lastOrNull;
              if (last != null && last.isText && last.text.isEmpty) {
                _focusAt(last, 0);
                return;
              }
              final b = _newBlock('paragraph');
              setState(() => d.blocks.add(b));
              _focusAt(b, 0);
            },
            child: const SizedBox(height: 240),
          );
        }
        final b = d.blocks[i - 1];
        return KeyedSubtree(
          key: ValueKey(b.id),
          child: b.isText ? _textBlock(context, d, b, i - 1) : DocEmbed(block: b, load: _file, onMenu: () => _embedMenu(b)),
        );
      },
        ),
      ),
    );
  }

  int _number(NotesDoc d, int index) {
    final b = d.blocks[index];
    var n = 1;
    for (var j = index - 1; j >= 0; j--) {
      final p = d.blocks[j];
      if (p.type != 'numbered' || p.indent < b.indent) break;
      if (p.indent == b.indent) n++;
    }
    return n;
  }

  Widget _textBlock(BuildContext context, NotesDoc d, DocBlock b, int index) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final ctl = _ctl[b.id]!;
    final style = switch (b.type) {
      'h1' => t.headlineSmall?.copyWith(fontWeight: FontWeight.w600),
      'h2' => t.titleLarge?.copyWith(fontWeight: FontWeight.w600),
      'h3' => t.titleMedium?.copyWith(fontWeight: FontWeight.w600),
      'formula' => t.bodyLarge,
      'quote' => t.bodyLarge?.copyWith(fontStyle: FontStyle.italic, color: c.onSurfaceVariant),
      _ => t.bodyLarge?.copyWith(height: 1.5),
    };
    final field = TextField(
      controller: ctl,
      focusNode: _focus[b.id],
      onChanged: (_) => _changed(b),
      maxLines: null,
      keyboardType: TextInputType.multiline,
      textCapitalization: TextCapitalization.sentences,
      style: style?.copyWith(
        decoration: b.type == 'checklist' && b.checked ? TextDecoration.lineThrough : null,
        color: b.type == 'checklist' && b.checked ? c.onSurfaceVariant : null,
      ),
      decoration: InputDecoration(
        border: InputBorder.none,
        isCollapsed: true,
        contentPadding: EdgeInsets.symmetric(vertical: b.type.startsWith('h') ? 8 : 4),
        hintText: d.blocks.length == 1 && b.text.isEmpty ? 'Start writing' : null,
      ),
    );
    Widget? lead;
    if (b.type == 'bulleted') {
      lead = Padding(padding: const EdgeInsets.only(top: 12), child: Icon(b.indent.isOdd ? Icons.circle_outlined : Icons.circle, size: 7, color: c.onSurface));
    } else if (b.type == 'numbered') {
      lead = Padding(padding: const EdgeInsets.only(top: 4), child: Text('${_number(d, index)}.', style: style));
    } else if (b.type == 'checklist') {
      lead = Semantics(
        checked: b.checked,
        label: 'Done',
        child: InkResponse(
          radius: 18,
          onTap: () {
            HapticFeedback.selectionClick();
            setState(() => b.checked = !b.checked);
            _touch();
          },
          child: Padding(
            padding: const EdgeInsets.only(top: 3, right: 2),
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 220),
              transitionBuilder: (w, a) => ScaleTransition(scale: a, child: w),
              child: Icon(b.checked ? Icons.check_circle_rounded : Icons.circle_outlined, key: ValueKey(b.checked), size: 22, color: b.checked ? c.primary : c.outline),
            ),
          ),
        ),
      );
    }
    Widget body = lead == null
        ? field
        : Row(crossAxisAlignment: CrossAxisAlignment.start, children: [SizedBox(width: 26, child: lead), Expanded(child: field)]);
    if (b.isList && b.indent > 0) body = Padding(padding: EdgeInsets.only(left: 22.0 * b.indent), child: body);
    if (b.type == 'formula' && b.text.trim().isNotEmpty) {
      body = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        body,
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Math.tex(b.text, onErrorFallback: (_) => const SizedBox.shrink())),
        ),
      ]);
    }
    final label = academicLabels[b.type];
    if (label != null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: CockpitSpacing.sm),
        child: OctoSurface(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Eyebrow(label),
            const SizedBox(height: CockpitSpacing.sm),
            body,
          ]),
        ),
      );
    }
    if (b.type == 'quote') {
      return Padding(
        padding: const EdgeInsets.only(left: CockpitSpacing.lg, top: CockpitSpacing.xs, bottom: CockpitSpacing.xs),
        child: body,
      );
    }
    return body;
  }

  Future<void> _aa() async {
    final b = _current;
    if (b == null) {
      _say('Tap a line first.');
      return;
    }
    final c = _ctl[b.id]!;
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (context) => StatefulBuilder(
        builder: (context, setSheet) {
          final cs = Theme.of(context).colorScheme;
          final (start, end) = c.range;
          bool on(MarkStyle s) => start == end ? c.pending.contains(s) : hasStyle(c.marks, start, end, s);
          Widget type(String label, String t, {TextStyle? style}) => Padding(
                padding: const EdgeInsets.only(right: 8, bottom: 8),
                child: ChoiceChip(
                  label: Text(label, style: style),
                  selected: b.type == t,
                  showCheckmark: false,
                  onSelected: (_) {
                    _setType(b, t);
                    setSheet(() {});
                  },
                ),
              );
          Widget toggle(MarkStyle s, Widget child, String tip) => Tooltip(
                message: tip,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Material(
                    color: on(s) ? cs.primary : cs.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(CockpitRadii.md),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(CockpitRadii.md),
                      onTap: () {
                        _style(s);
                        setSheet(() {});
                      },
                      child: SizedBox(
                        width: 48,
                        height: 42,
                        child: Center(child: DefaultTextStyle.merge(style: TextStyle(fontSize: 17, color: on(s) ? cs.onPrimary : cs.onSurface), child: child)),
                      ),
                    ),
                  ),
                ),
              );
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Wrap(children: [
                  type('Title', 'h1', style: const TextStyle(fontWeight: FontWeight.w600)),
                  type('Heading', 'h2', style: const TextStyle(fontWeight: FontWeight.w600)),
                  type('Subheading', 'h3'),
                  type('Body', 'paragraph'),
                  type('Quote', 'quote'),
                ]),
                const SizedBox(height: 4),
                Row(children: [
                  toggle(MarkStyle.bold, const Text('B', style: TextStyle(fontWeight: FontWeight.w600)), 'Bold'),
                  toggle(MarkStyle.italic, const Text('I', style: TextStyle(fontStyle: FontStyle.italic)), 'Italic'),
                  toggle(MarkStyle.underline, const Text('U', style: TextStyle(decoration: TextDecoration.underline)), 'Underline'),
                  toggle(MarkStyle.strike, const Text('S', style: TextStyle(decoration: TextDecoration.lineThrough)), 'Strikethrough'),
                ]),
                const SizedBox(height: 12),
                Row(children: [
                  IconButton.filledTonal(tooltip: 'Bulleted list', onPressed: () => setSheet(() => _setType(b, 'bulleted')), icon: const Icon(Icons.format_list_bulleted_rounded)),
                  IconButton.filledTonal(tooltip: 'Numbered list', onPressed: () => setSheet(() => _setType(b, 'numbered')), icon: const Icon(Icons.format_list_numbered_rounded)),
                  IconButton.filledTonal(tooltip: 'Checklist', onPressed: () => setSheet(() => _setType(b, 'checklist')), icon: const Icon(Icons.checklist_rounded)),
                  const SizedBox(width: 8),
                  IconButton(tooltip: 'Indent less', onPressed: b.isList ? () => setSheet(() => _indent(b, -1)) : null, icon: const Icon(Icons.format_indent_decrease_rounded)),
                  IconButton(tooltip: 'Indent more', onPressed: b.isList ? () => setSheet(() => _indent(b, 1)) : null, icon: const Icon(Icons.format_indent_increase_rounded)),
                ]),
              ]),
            ),
          );
        },
      ),
    );
    _focusAt(b, c.range.$2);
  }
}

class _TopBar extends StatelessWidget {
  const _TopBar({required this.where, required this.offline, this.onMore});
  final String where;
  final bool offline;
  final VoidCallback? onMore;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 0),
      child: Row(children: [
        IconButton(
          tooltip: 'Back',
          icon: const Icon(Icons.arrow_back_rounded),
          onPressed: () {
            HapticFeedback.lightImpact();
            context.canPop() ? context.pop() : context.go('/notes');
          },
        ),
        const HostMenuButton(),
        Expanded(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 250),
            child: Text(where, key: ValueKey(where), maxLines: 1, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium?.copyWith(color: offline ? c.error : c.onSurfaceVariant)),
          ),
        ),
        if (onMore != null) IconButton(tooltip: 'More', icon: const Icon(Icons.more_horiz_rounded), onPressed: onMore),
      ]),
    );
  }
}

class _Toolbar extends StatelessWidget {
  const _Toolbar({required this.onAa, required this.onChecklist, required this.onList, required this.onPicture, required this.onLink, required this.onDone});
  final VoidCallback onAa, onChecklist, onList, onPicture, onLink, onDone;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    Widget b(String tip, Widget icon, VoidCallback f) => IconButton(
          tooltip: tip,
          icon: icon,
          onPressed: () {
            HapticFeedback.selectionClick();
            f();
          },
        );
    final typing = MediaQuery.viewInsetsOf(context).bottom > 0;
    return Padding(
      padding: const EdgeInsets.fromLTRB(CockpitSpacing.md, CockpitSpacing.xs, CockpitSpacing.md, CockpitSpacing.sm),
      child: DecoratedBox(
        decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(CockpitRadii.pill)),
        child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: CockpitSpacing.xs),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
          b('Text styles', const Text('Aa', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)), onAa),
          b('Checklist', const Icon(Icons.checklist_rounded), onChecklist),
          b('List', const Icon(Icons.format_list_bulleted_rounded), onList),
          b('Picture', const Icon(Icons.photo_camera_outlined), onPicture),
          b('Link', const Icon(Icons.link_rounded), onLink),
          AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: typing ? b('Done', const Icon(Icons.keyboard_hide_outlined), onDone) : const SizedBox(width: 48),
          ),
        ]),
        ),
      ),
    );
  }
}

class _LinkDialog extends StatefulWidget {
  const _LinkDialog({this.initial});
  final String? initial;

  @override
  State<_LinkDialog> createState() => _LinkDialogState();
}

class _LinkDialogState extends State<_LinkDialog> {
  late final _url = TextEditingController(text: widget.initial ?? 'https://');
  String? _err;

  void _ok() {
    var u = _url.text.trim();
    if (u.isEmpty || u == 'https://') {
      Navigator.pop(context, '');
      return;
    }
    if (!u.contains('://') && !u.startsWith('mailto:')) u = 'https://$u';
    final ok = (u.startsWith('https://') && (Uri.tryParse(u)?.host.contains('.') ?? false)) || u.startsWith('mailto:');
    if (!ok) {
      setState(() => _err = 'Enter a web address, like khanacademy.org');
      return;
    }
    Navigator.pop(context, u);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Link'),
        content: TextField(
          controller: _url,
          autofocus: true,
          keyboardType: TextInputType.url,
          onChanged: (_) => _err == null ? null : setState(() => _err = null),
          onSubmitted: (_) => _ok(),
          decoration: InputDecoration(errorText: _err),
        ),
        actions: [
          if (widget.initial != null) TextButton(onPressed: () => Navigator.pop(context, ''), child: const Text('Remove')),
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          FilledButton(onPressed: _ok, child: const Text('Done')),
        ],
      );
}

class _Message extends StatelessWidget {
  const _Message({super.key, required this.text, required this.onRetry});
  final String text;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(text, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onRetry, child: const Text('Try again')),
          ]),
        ),
      );
}
