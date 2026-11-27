import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import 'api.dart';
import 'config_models.dart';
import 'pdf_flow.dart' show CitationBox;
import 'theme.dart';
import 'widgets.dart';

/// A photo of a page, to read text from.
class SourcePhoto {
  const SourcePhoto(this.name, this.bytes, this.mime);
  final String name;
  final Uint8List? bytes;
  final String mime;
  String get dataUrl => 'data:$mime;base64,${base64Encode(bytes!)}';
}

/// Picks photos of pages: several from the gallery, or one from the camera.
Future<List<SourcePhoto>> pickSourcePhotos(BuildContext context) async {
  final how = await showModalBottomSheet<String>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(leading: const Icon(Icons.photo_camera_outlined), title: const Text('Take a photo'), onTap: () => Navigator.pop(context, 'camera')),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Choose photos'),
            subtitle: const Text('We support multiple image uploads'),
            onTap: () => Navigator.pop(context, 'gallery'),
          ),
        ],
      ),
    ),
  );
  if (how == null) return const [];
  try {
    final picker = ImagePicker();
    final files = how == 'camera'
        ? [?await picker.pickImage(source: ImageSource.camera, maxWidth: 2200, maxHeight: 2200, imageQuality: 85)]
        : await picker.pickMultiImage(maxWidth: 2200, maxHeight: 2200, imageQuality: 85);
    return [
      for (final f in files)
        SourcePhoto(f.name, await f.readAsBytes(), (f.mimeType?.startsWith('image/') ?? false) ? f.mimeType! : 'image/jpeg'),
    ];
  } on PlatformException {
    if (context.mounted) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(content: Text("Octopilot can't open that. Check its permissions in Settings.")));
    }
    return const [];
  }
}

class _Contributor {
  _Contributor([Map? m])
      : first = TextEditingController(text: m?['firstName'] as String? ?? ''),
        middle = TextEditingController(text: m?['middleName'] as String? ?? ''),
        last = TextEditingController(text: m?['lastName'] as String? ?? ''),
        suffix = TextEditingController(text: m?['suffix'] as String? ?? '');
  final TextEditingController first, middle, last, suffix;
  Map<String, String> toJson() => {'firstName': first.text.trim(), 'middleName': middle.text.trim(), 'lastName': last.text.trim(), 'suffix': suffix.text.trim()};
  void dispose() {
    for (final c in [first, middle, last, suffix]) {
      c.dispose();
    }
  }
}

/// Use My Source → images, the web's three steps: read text out of each
/// photo into the buffer and confirm it into the final snippet; build the
/// citation with Spoonie; review and save.
class ImageSourcePage extends ConsumerStatefulWidget {
  const ImageSourcePage({super.key, required this.photos, required this.citationStyle, this.existing, this.viewOnly = false});

  final List<SourcePhoto> photos;
  final String citationStyle;
  final GuidedSource? existing;
  final bool viewOnly;

  @override
  ConsumerState<ImageSourcePage> createState() => _ImageSourcePageState();
}

class _ImageSourcePageState extends ConsumerState<ImageSourcePage> {
  late final Map<String, dynamic> _m = widget.existing?.imageMeta ?? const {};
  late final Map<String, dynamic> _cd = Map<String, dynamic>.from(_m['citationData'] as Map? ?? const {});
  late final _photos = List.of(widget.photos);
  late int _total = (_m['imageCount'] as num?)?.toInt() ?? widget.photos.length;
  late final List<String> _snippets = [for (final s in (_m['snippets'] as List? ?? const [])) s as String];
  int _active = 0;
  int _step = 1;
  bool _scanning = false;
  bool _citing = false;
  String? _note;
  String? _citationNote;
  late String _citation = _m['citationPreview'] as String? ?? '';
  late String _kind = _m['citationKind'] as String? ?? 'book';
  final _buffer = TextEditingController();
  late final _final = TextEditingController(text: _m['finalSnippet'] as String? ?? widget.existing?.fullContent ?? '');
  late final _label = TextEditingController(
    text: _m['sourceLabel'] as String? ?? widget.existing?.title ?? (widget.photos.isEmpty ? '' : widget.photos.first.name.replaceAll(RegExp(r'\.[^.]+$'), '')),
  );
  late final _contributors = [for (final c in (_cd['contributors'] as List? ?? const [null])) _Contributor(c as Map?)];
  late final _bookTitle = TextEditingController(text: _cd['title'] as String? ?? '');
  late final _articleTitle = TextEditingController(text: _cd['articleTitle'] as String? ?? '');
  late final _journalTitle = TextEditingController(text: _cd['journalTitle'] as String? ?? '');
  late final _year = TextEditingController(text: _cd['publicationYear'] as String? ?? '');
  late final _publisher = TextEditingController(text: _cd['publisher'] as String? ?? '');
  late final _volume = TextEditingController(text: _cd['volume'] as String? ?? '');
  late final _issue = TextEditingController(text: _cd['issue'] as String? ?? '');
  late final _pageRange = TextEditingController(text: _cd['pageRange'] as String? ?? '');
  final _viewer = TransformationController();

  bool get _ro => widget.viewOnly;

  @override
  void dispose() {
    for (final c in _contributors) {
      c.dispose();
    }
    for (final c in [_buffer, _final, _label, _bookTitle, _articleTitle, _journalTitle, _year, _publisher, _volume, _issue, _pageRange]) {
      c.dispose();
    }
    _viewer.dispose();
    super.dispose();
  }

  Future<void> _addPhotos() async {
    final more = await pickSourcePhotos(context);
    if (more.isEmpty || !mounted) return;
    HapticFeedback.selectionClick();
    setState(() {
      _photos.addAll(more);
      _total += more.length;
      if (_label.text.trim().isEmpty) _label.text = more.first.name.replaceAll(RegExp(r'\.[^.]+$'), '');
    });
  }

  Future<void> _extract() async {
    if (_photos.isEmpty || _photos[_active].bytes == null || _scanning) return;
    setState(() {
      _scanning = true;
      _note = null;
    });
    try {
      final text = await ref.read(guidedApiProvider).readPhoto(_photos[_active].dataUrl);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _buffer.text = _buffer.text.trim().isEmpty ? text : '${_buffer.text.trim()}\n\n$text');
    } on GuidedApiException catch (e) {
      if (mounted) setState(() => _note = e.message);
    } finally {
      if (mounted) setState(() => _scanning = false);
    }
  }

  /// The buffer joins the final snippet; that photo is done.
  void _confirmBuffer() {
    final cleaned = _buffer.text.trim();
    if (cleaned.isEmpty) {
      HapticFeedback.heavyImpact();
      setState(() => _note = 'Extract or type some text first.');
      return;
    }
    HapticFeedback.mediumImpact();
    setState(() {
      _snippets.add(cleaned);
      _final.text = _final.text.trim().isEmpty ? cleaned : '${_final.text.trim()}\n\n$cleaned';
      _buffer.clear();
      if (_photos.isNotEmpty) {
        _photos.removeAt(_active);
        _active = _active.clamp(0, (_photos.length - 1).clamp(0, 1 << 20));
      }
      _viewer.value = Matrix4.identity();
      _note = null;
    });
  }

  String get _authorString => [
        for (final c in _contributors)
          if (c.last.text.trim().isNotEmpty || c.first.text.trim().isNotEmpty) [c.last.text.trim(), c.first.text.trim()].where((x) => x.isNotEmpty).join(', '),
      ].join('; ');

  String get _docTitle {
    final t = (_kind == 'book' ? _bookTitle : _articleTitle).text.trim();
    return t.isNotEmpty ? t : (_label.text.trim().isNotEmpty ? _label.text.trim() : 'Untitled');
  }

  Future<void> _askSpoonie() async {
    if (_final.text.trim().isEmpty) {
      setState(() => _citationNote = 'Final snippet is empty.');
      return;
    }
    setState(() {
      _citing = true;
      _citationNote = null;
    });
    try {
      final c = await ref.read(guidedApiProvider).citation('CITATION_PREVIEW', {
        'citationStyle': widget.citationStyle,
        'documentTitle': _docTitle,
        'publicationYear': _year.text.trim().isEmpty ? 'n.d.' : _year.text.trim(),
        'authors': [for (final c in _contributors) {'firstName': c.first.text, 'lastName': c.last.text}],
        'journalName': _kind == 'journal' ? _journalTitle.text.trim() : '',
        'publisher': _publisher.text.trim(),
        'volume': _volume.text.trim(),
        'issue': _issue.text.trim(),
        'pageRange': _pageRange.text.trim(),
      });
      if (mounted) setState(() => _citation = c);
    } on GuidedApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _citationNote = e.message;
        _citation = formatReference(
          widget.citationStyle,
          GuidedSource({
            'url': '',
            'title': _docTitle,
            'author': _authorString,
            'publishedYear': _year.text.trim().isEmpty ? 'n.d.' : _year.text.trim(),
            'publisher': _kind == 'journal'
                ? (_journalTitle.text.trim().isNotEmpty ? _journalTitle.text.trim() : (_publisher.text.trim().isEmpty ? 'Unknown' : _publisher.text.trim()))
                : (_publisher.text.trim().isEmpty ? 'Unknown' : _publisher.text.trim()),
          }),
          1,
        );
      });
    } finally {
      if (mounted) setState(() => _citing = false);
    }
  }

  void _next() {
    if (_step == 1 && _final.text.trim().isEmpty && !_ro) {
      HapticFeedback.heavyImpact();
      setState(() => _note = 'Confirm some text into the final snippet first.');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _step++;
      _note = null;
    });
  }

  void _save() {
    if (_ro) {
      Navigator.pop(context);
      return;
    }
    if (_final.text.trim().isEmpty) {
      setState(() => _note = 'Final snippet is empty.');
      return;
    }
    final label = _label.text.trim().isEmpty ? 'Image OCR Source' : _label.text.trim();
    HapticFeedback.mediumImpact();
    Navigator.pop(
      context,
      GuidedSource({
        'url': 'image://${Uri.encodeComponent(label)}',
        'status': 'scraped',
        'manualSourceType': 'image',
        'title': label,
        'author': _authorString,
        'publishedYear': _year.text.trim(),
        'publisher': _kind == 'journal' ? (_journalTitle.text.trim().isNotEmpty ? _journalTitle.text.trim() : _publisher.text.trim()) : _publisher.text.trim(),
        'fullContent': _final.text.trim(),
        'imageMeta': {
          'sourceLabel': label,
          'imageCount': _total,
          'snippets': _snippets,
          'finalSnippet': _final.text.trim(),
          'citationKind': _kind,
          'citationData': {
            'contributors': [for (final c in _contributors) c.toJson()],
            'title': _bookTitle.text.trim(),
            'articleTitle': _articleTitle.text.trim(),
            'journalTitle': _journalTitle.text.trim(),
            'publicationYear': _year.text.trim(),
            'publisher': _publisher.text.trim(),
            'volume': _volume.text.trim(),
            'issue': _issue.text.trim(),
            'pageRange': _pageRange.text.trim(),
          },
          'citationPreview': _citation,
        },
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: ggTheme(Theme.of(context).brightness),
      child: Builder(builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        const titles = ['Read the photos', 'Citation builder', 'Review before saving'];
        return PopScope(
          canPop: _step == 1,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) setState(() => _step--);
          },
          child: Scaffold(
            backgroundColor: scheme.surface,
            appBar: AppBar(
              backgroundColor: scheme.surface,
              surfaceTintColor: Colors.transparent,
              leading: IconButton(
                tooltip: _step == 1 ? 'Close' : 'Back',
                icon: Icon(_step == 1 ? Icons.close_rounded : Icons.arrow_back_rounded),
                onPressed: () => _step == 1 ? Navigator.pop(context) : setState(() => _step--),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(titles[_step - 1], style: theme.textTheme.titleMedium),
                  Text('Step $_step of 3 · $_total photo${_total == 1 ? '' : 's'}', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            body: SafeArea(
              top: false,
              child: Column(
                children: [
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: ggMotion(context, const Duration(milliseconds: 320)),
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(position: Tween(begin: const Offset(.05, 0), end: Offset.zero).animate(a), child: child),
                      ),
                      child: switch (_step) {
                        1 => _read(context),
                        2 => _cite(context),
                        _ => _review(context),
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_note != null) Padding(padding: const EdgeInsets.only(bottom: 8), child: GgNotice(text: _note!)),
                        GgPrimaryButton(
                          label: _step < 3 ? 'Next' : (_ro ? 'Done' : 'Save source'),
                          icon: _step < 3 ? Icons.arrow_forward_rounded : Icons.check_rounded,
                          onPressed: _step < 3 ? _next : _save,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _read(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final current = _photos.isEmpty ? null : _photos[_active];
    return ListView(
      key: const ValueKey(1),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        SizedBox(
          height: 64,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              for (final (i, p) in _photos.indexed)
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Semantics(
                    button: true,
                    selected: i == _active,
                    label: 'Photo ${i + 1}',
                    excludeSemantics: true,
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _active = i;
                          _viewer.value = Matrix4.identity();
                        });
                      },
                      child: AnimatedContainer(
                        duration: ggMotion(context, const Duration(milliseconds: 200)),
                        width: 64,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: i == _active ? GgTokens.red : Colors.transparent, width: 2),
                          color: scheme.surfaceContainerHigh,
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: p.bytes == null ? Icon(Icons.image_outlined, color: scheme.onSurfaceVariant) : Image.memory(p.bytes!, fit: BoxFit.cover),
                      ),
                    ),
                  ),
                ),
              if (!_ro)
                Tooltip(
                  message: 'Add photos',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: _addPhotos,
                    child: Container(
                      width: 64,
                      decoration: BoxDecoration(borderRadius: BorderRadius.circular(16), border: Border.all(color: scheme.outlineVariant)),
                      child: Icon(Icons.add_a_photo_outlined, color: scheme.onSurfaceVariant),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AspectRatio(
          aspectRatio: 3 / 4,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: ColoredBox(
              color: scheme.surfaceContainerHigh,
              child: current?.bytes == null
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _photos.isEmpty ? (_snippets.isEmpty ? 'No images uploaded yet' : 'Every photo has been read.') : 'This photo was read before.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  : InteractiveViewer(
                      transformationController: _viewer,
                      minScale: 1,
                      maxScale: 5,
                      child: Image.memory(current!.bytes!, fit: BoxFit.contain, semanticLabel: 'Current image'),
                    ),
            ),
          ),
        ),
        if (current?.bytes != null)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text('Pinch to zoom in on the part to read.', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant), textAlign: TextAlign.center),
          ),
        if (!_ro) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              GgPill(icon: Icons.document_scanner_outlined, label: _scanning ? 'Extracting...' : 'Extract text', busy: _scanning, onTap: _extract),
              const Spacer(),
              GgPill(icon: Icons.keyboard_double_arrow_down_rounded, label: 'Confirm', selected: _buffer.text.trim().isNotEmpty, onTap: _confirmBuffer, semantics: 'Confirm into the final snippet'),
            ],
          ),
          const GgSection(title: 'Buffer workspace'),
          GgField(controller: _buffer, label: 'Selected text', hint: 'Selected text will appear here for editing...', minLines: 4, maxLines: 10, onChanged: (_) => setState(() {})),
        ],
        const GgSection(title: 'Final snippet'),
        GgField(controller: _final, label: 'Final snippet', hint: 'Confirmed text will accumulate here...', minLines: 5, maxLines: 14, readOnly: _ro),
      ],
    );
  }

  Widget _cite(BuildContext context) {
    final ro = _ro;
    return ListView(
      key: const ValueKey(2),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        const GgSection(title: 'Source label'),
        GgField(controller: _label, label: 'Source label', readOnly: ro),
        const GgSection(title: 'Source type'),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: 'book', label: Text('Book'), icon: Icon(Icons.menu_book_outlined)),
            ButtonSegment(value: 'journal', label: Text('Journal'), icon: Icon(Icons.article_outlined)),
          ],
          selected: {_kind},
          onSelectionChanged: ro
              ? null
              : (s) {
                  HapticFeedback.selectionClick();
                  setState(() {
                    _kind = s.first;
                    _citation = '';
                  });
                },
        ),
        const GgSection(title: 'Contributor names'),
        for (final (i, c) in _contributors.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: GgField(controller: c.first, label: 'First name', readOnly: ro)),
                    const SizedBox(width: 8),
                    Expanded(child: GgField(controller: c.middle, label: 'Middle name', readOnly: ro)),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: GgField(controller: c.last, label: 'Last name', readOnly: ro)),
                    const SizedBox(width: 8),
                    Expanded(child: GgField(controller: c.suffix, label: 'Suffix / title', readOnly: ro)),
                    if (!ro && _contributors.length > 1)
                      IconButton(
                        tooltip: 'Remove contributor',
                        icon: const Icon(Icons.remove_circle_outline_rounded),
                        onPressed: () => setState(() => _contributors.removeAt(i).dispose()),
                      ),
                  ],
                ),
              ],
            ),
          ),
        if (!ro)
          Align(
            alignment: Alignment.centerLeft,
            child: GgPill(icon: Icons.person_add_alt_rounded, label: 'Add another contributor', tonal: true, onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _contributors.add(_Contributor()));
            }),
          ),
        const GgSection(title: 'Details'),
        AnimatedSize(
          duration: ggSizeMotion(context, const Duration(milliseconds: 260)),
          curve: Curves.easeOutCubic,
          child: Column(
            children: _kind == 'book'
                ? [
                    GgField(controller: _bookTitle, label: 'Book title', readOnly: ro),
                    const SizedBox(height: 10),
                    GgField(controller: _year, label: 'Publication year', readOnly: ro, keyboardType: TextInputType.number),
                    const SizedBox(height: 10),
                    GgField(controller: _publisher, label: 'Publisher', readOnly: ro),
                    const SizedBox(height: 10),
                    GgField(controller: _pageRange, label: 'Page range', readOnly: ro),
                  ]
                : [
                    GgField(controller: _articleTitle, label: 'Article title', readOnly: ro),
                    const SizedBox(height: 10),
                    GgField(controller: _journalTitle, label: 'Journal title', readOnly: ro),
                    const SizedBox(height: 10),
                    GgField(controller: _year, label: 'Publication year', readOnly: ro, keyboardType: TextInputType.number),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: GgField(controller: _volume, label: 'Volume', readOnly: ro)),
                        const SizedBox(width: 8),
                        Expanded(child: GgField(controller: _issue, label: 'Issue', readOnly: ro)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    GgField(controller: _pageRange, label: 'Page range', readOnly: ro),
                  ],
          ),
        ),
        const GgSection(title: 'Citation'),
        CitationBox(citation: _citation, busy: _citing, note: _citationNote, onAsk: ro ? null : _askSpoonie, style: widget.citationStyle),
      ],
    );
  }

  Widget _review(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return ListView(
      key: const ValueKey(3),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        const GgSection(title: 'Snippet'),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
          child: SelectableText(_final.text.trim(), style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)),
        ),
        const GgSection(title: 'Citation'),
        CitationBox(citation: _citation, busy: _citing, note: _citationNote, onAsk: _ro ? null : _askSpoonie, style: widget.citationStyle),
      ],
    );
  }
}
