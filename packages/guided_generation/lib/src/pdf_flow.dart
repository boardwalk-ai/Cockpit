import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_models.dart';
import 'theme.dart';
import 'widgets.dart';

/// Use My Source → PDF, the web's two steps: pick the pages and say what the
/// document is; then read (and fix) the text, with Spoonie's citation.
/// Returns the source (the web's `SourceData` with `pdfMeta`).
class PdfSourcePage extends ConsumerStatefulWidget {
  const PdfSourcePage({
    super.key,
    required this.fileName,
    required this.pageCount,
    required this.pages,
    required this.citationStyle,
    this.existing,
    this.viewOnly = false,
  });

  final String fileName;
  final int pageCount;
  final List<String> pages;
  final String citationStyle;
  final GuidedSource? existing;
  final bool viewOnly;

  /// Opens a saved PDF source to view or edit.
  static PdfSourcePage of(GuidedSource s, String citationStyle, {required bool viewOnly}) {
    final m = s.pdfMeta ?? const {};
    final pages = [for (final p in (m['pages'] as List? ?? const [])) p as String];
    return PdfSourcePage(
      fileName: m['fileName'] as String? ?? 'Document.pdf',
      pageCount: (m['pageCount'] as num?)?.toInt() ?? (pages.isEmpty ? 1 : pages.length),
      pages: pages.isEmpty ? [s.fullContent] : pages,
      citationStyle: citationStyle,
      existing: s,
      viewOnly: viewOnly,
    );
  }

  @override
  ConsumerState<PdfSourcePage> createState() => _PdfSourcePageState();
}

class _Author {
  _Author(String first, String last)
      : first = TextEditingController(text: first),
        last = TextEditingController(text: last);
  final TextEditingController first, last;
  void dispose() {
    first.dispose();
    last.dispose();
  }
}

class _PdfSourcePageState extends ConsumerState<PdfSourcePage> {
  late final Map<String, dynamic> _m = widget.existing?.pdfMeta ?? const {};
  late int _start = ((_m['startPage'] as num?)?.toInt() ?? 1).clamp(1, _max);
  late int _end = ((_m['endPage'] as num?)?.toInt() ?? _max).clamp(1, _max);
  late final List<String> _pages = List.of(widget.pages);
  late final _authors = [
    for (final a in (_m['authors'] as List? ?? const [{'firstName': '', 'lastName': ''}]))
      _Author((a as Map)['firstName'] as String? ?? '', a['lastName'] as String? ?? ''),
  ];
  late final _title = TextEditingController(text: _m['documentTitle'] as String? ?? widget.existing?.title ?? widget.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), ''));
  late final _year = TextEditingController(text: _m['publicationYear'] as String? ?? widget.existing?.publishedYear ?? '');
  late final _journal = TextEditingController(text: _m['journalName'] as String? ?? '');
  late final _publisher = TextEditingController(text: _m['publisher'] as String? ?? '');
  late final _volume = TextEditingController(text: _m['volume'] as String? ?? '');
  late final _issue = TextEditingController(text: _m['issue'] as String? ?? '');
  late final _edition = TextEditingController(text: _m['edition'] as String? ?? '');
  late String _citation = _m['citationPreview'] as String? ?? '';
  String? _citationNote;
  bool _citing = false;
  int _step = 1;
  int _review = 0;
  bool _tried = false;
  late final _pageText = TextEditingController();

  int get _max => widget.pageCount < 1 ? 1 : widget.pageCount;

  @override
  void initState() {
    super.initState();
    if (_authors.isEmpty) _authors.add(_Author('', ''));
    for (final c in [_title, _year, _journal, _publisher, _volume, _issue, _edition]) {
      // Like the web: any change makes the citation stale.
      c.addListener(_stale);
    }
  }

  @override
  void dispose() {
    for (final a in _authors) {
      a.dispose();
    }
    for (final c in [_title, _year, _journal, _publisher, _volume, _issue, _edition, _pageText]) {
      c.dispose();
    }
    super.dispose();
  }

  void _stale() {
    if (_citation.isNotEmpty && widget.existing == null) setState(() => _citation = '');
  }

  bool get _hasRequired => _title.text.trim().isNotEmpty && _year.text.trim().isNotEmpty && (_journal.text.trim().isNotEmpty || _publisher.text.trim().isNotEmpty);

  String get _authorString => [
        for (final a in _authors)
          if (a.first.text.trim().isNotEmpty || a.last.text.trim().isNotEmpty)
            a.last.text.trim().isNotEmpty && a.first.text.trim().isNotEmpty
                ? '${a.last.text.trim()}, ${a.first.text.trim()}'
                : (a.last.text.trim().isNotEmpty ? a.last.text.trim() : a.first.text.trim()),
      ].join('; ');

  List<String> get _chosenPages => _pages.length >= _end ? _pages.sublist(_start - 1, _end) : _pages.skip(_start - 1).toList();

  GuidedSource _fallbackSource() => GuidedSource({
        'url': '',
        'status': 'scraped',
        'title': _title.text.trim().isEmpty ? 'Untitled Document' : _title.text.trim(),
        'author': _authorString.isEmpty ? 'Unknown' : _authorString,
        'publishedYear': _year.text.trim().isEmpty ? 'n.d.' : _year.text.trim(),
        'publisher': _journal.text.trim().isNotEmpty ? _journal.text.trim() : (_publisher.text.trim().isEmpty ? 'Unknown Publisher' : _publisher.text.trim()),
      });

  Future<void> _askSpoonie() async {
    if (widget.viewOnly) return;
    if (!_hasRequired) {
      setState(() => _citationNote = 'Document title, publication year, and a journal name or publisher are required.');
      return;
    }
    setState(() {
      _citing = true;
      _citationNote = null;
    });
    try {
      final c = await ref.read(guidedApiProvider).citation('CITATION_PREVIEW', {
        'citationStyle': widget.citationStyle,
        'documentTitle': _title.text.trim(),
        'publicationYear': _year.text.trim(),
        'authors': [for (final a in _authors) {'firstName': a.first.text, 'lastName': a.last.text}],
        'journalName': _journal.text.trim(),
        'publisher': _publisher.text.trim(),
        'volume': _volume.text.trim(),
        'issue': _issue.text.trim(),
        'edition': _edition.text.trim(),
        'pageRange': '$_start-$_end',
      });
      if (mounted) setState(() => _citation = c);
    } on GuidedApiException {
      if (mounted) {
        setState(() {
          _citationNote = 'Could not generate citation from Spoonie. Showing template fallback.';
          _citation = formatReference(widget.citationStyle, _fallbackSource(), 1);
        });
      }
    } finally {
      if (mounted) setState(() => _citing = false);
    }
  }

  void _toReview() {
    if (!widget.viewOnly && !_hasRequired) {
      HapticFeedback.heavyImpact();
      setState(() => _tried = true);
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _step = 2;
      _review = 0;
      _pageText.text = _chosenPages.isEmpty ? '' : _chosenPages.first;
    });
    if (_citation.isEmpty) _askSpoonie();
  }

  void _goPage(int i) {
    // Keep what was typed on this page.
    _pages[_start - 1 + _review] = _pageText.text;
    HapticFeedback.selectionClick();
    setState(() {
      _review = i;
      _pageText.text = _pages[_start - 1 + i];
    });
  }

  void _save() {
    if (widget.viewOnly) {
      Navigator.pop(context);
      return;
    }
    _pages[_start - 1 + _review] = _pageText.text;
    final journal = _journal.text.trim(), publisher = _publisher.text.trim();
    final citation = _citation.isNotEmpty ? _citation : formatReference(widget.citationStyle, _fallbackSource(), 1);
    HapticFeedback.mediumImpact();
    Navigator.pop(
      context,
      GuidedSource({
        'url': 'pdf://${Uri.encodeComponent(widget.fileName)}#pages=$_start-$_end',
        'status': 'scraped',
        'manualSourceType': 'pdf',
        'title': _title.text.trim().isEmpty ? widget.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '') : _title.text.trim(),
        'author': _authorString.isEmpty ? 'Unknown' : _authorString,
        'publishedYear': _year.text.trim(),
        'publisher': [journal, publisher].where((x) => x.isNotEmpty).join(' • '),
        'fullContent': _chosenPages.join('\n\n'),
        'pdfMeta': {
          'fileName': widget.fileName,
          'pageCount': widget.pageCount,
          'startPage': _start,
          'endPage': _end,
          'pages': _pages,
          'authors': [for (final a in _authors) {'firstName': a.first.text.trim(), 'lastName': a.last.text.trim()}],
          'documentTitle': _title.text.trim(),
          'publicationYear': _year.text.trim(),
          'journalName': journal,
          'publisher': publisher,
          'volume': _volume.text.trim(),
          'issue': _issue.text.trim(),
          'edition': _edition.text.trim(),
          'citationPreview': citation,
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
        return PopScope(
          canPop: _step == 1,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) setState(() => _step = 1);
          },
          child: Scaffold(
            backgroundColor: scheme.surface,
            appBar: AppBar(
              backgroundColor: scheme.surface,
              surfaceTintColor: Colors.transparent,
              leading: IconButton(
                tooltip: _step == 1 ? 'Close' : 'Back',
                icon: Icon(_step == 1 ? Icons.close_rounded : Icons.arrow_back_rounded),
                onPressed: () => _step == 1 ? Navigator.pop(context) : setState(() => _step = 1),
              ),
              title: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(widget.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
                  Text(
                    '${widget.viewOnly ? 'Viewing' : 'Step $_step of 2'} · $_max pages',
                    style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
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
                      child: _step == 1 ? _stepOne(context) : _stepTwo(context),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                    child: GgPrimaryButton(
                      label: _step == 1 ? 'Review pages' : (widget.viewOnly ? 'Done' : 'Save source'),
                      icon: _step == 1 ? Icons.arrow_forward_rounded : Icons.check_rounded,
                      muted: _step == 1 && !widget.viewOnly && !_hasRequired,
                      onPressed: _step == 1 ? _toReview : _save,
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

  Widget _pageMenu(String label, int value, int min, ValueChanged<int> onPick) => Expanded(
        child: DropdownMenu<int>(
          key: ValueKey('$label-$min'),
          label: Text(label),
          initialSelection: value,
          enabled: !widget.viewOnly,
          expandedInsets: EdgeInsets.zero,
          menuHeight: 300,
          inputDecorationTheme: InputDecorationTheme(border: OutlineInputBorder(borderRadius: BorderRadius.circular(18))),
          dropdownMenuEntries: [for (var p = min; p <= _max; p++) DropdownMenuEntry(value: p, label: 'Page $p')],
          onSelected: (p) {
            if (p == null) return;
            HapticFeedback.selectionClick();
            onPick(p);
          },
        ),
      );

  Widget _stepOne(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ro = widget.viewOnly;
    return ListView(
      key: const ValueKey(1),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        const GgSection(title: 'Page selection', caption: 'Select the page range you want to cite from this PDF.'),
        Row(
          children: [
            _pageMenu('Start page', _start, 1, (p) => setState(() {
                  _start = p;
                  if (_end < p) _end = p;
                  _stale();
                })),
            const SizedBox(width: 10),
            _pageMenu('End page', _end, _start, (p) => setState(() {
                  _end = p;
                  _stale();
                })),
          ],
        ),
        const GgSection(title: 'Authors'),
        for (final (i, a) in _authors.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(
              children: [
                Expanded(child: GgField(controller: a.first, label: 'First name', readOnly: ro, onChanged: (_) => _stale())),
                const SizedBox(width: 8),
                Expanded(child: GgField(controller: a.last, label: 'Last name', readOnly: ro, onChanged: (_) => _stale())),
                if (!ro && _authors.length > 1)
                  IconButton(
                    tooltip: 'Remove author',
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                    onPressed: () => setState(() {
                      _authors.removeAt(i).dispose();
                      _stale();
                    }),
                  ),
              ],
            ),
          ),
        if (!ro)
          Align(
            alignment: Alignment.centerLeft,
            child: GgPill(icon: Icons.person_add_alt_rounded, label: 'Add author', tonal: true, onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _authors.add(_Author('', '')));
            }),
          ),
        const GgSection(title: 'Required information'),
        GgField(controller: _title, label: 'Document title *', hint: 'Enter the title of the document', readOnly: ro, error: _tried && _title.text.trim().isEmpty ? 'Add the title' : null),
        const SizedBox(height: 10),
        GgField(controller: _year, label: 'Publication year *', hint: 'e.g. 2024', readOnly: ro, keyboardType: TextInputType.number, error: _tried && _year.text.trim().isEmpty ? 'Add the year' : null),
        const SizedBox(height: 10),
        GgField(controller: _journal, label: 'Journal name', hint: 'Enter journal name (if applicable)', readOnly: ro),
        const SizedBox(height: 10),
        GgField(controller: _publisher, label: 'Publisher', hint: 'Enter publisher name (if applicable)', readOnly: ro),
        if (_tried && _journal.text.trim().isEmpty && _publisher.text.trim().isEmpty)
          const Padding(padding: EdgeInsets.only(top: 8), child: GgNotice(text: 'Journal name or publisher is required.')),
        const GgSection(title: 'Optional information'),
        Row(
          children: [
            Expanded(child: GgField(controller: _volume, label: 'Volume', readOnly: ro)),
            const SizedBox(width: 8),
            Expanded(child: GgField(controller: _issue, label: 'Issue', readOnly: ro)),
            const SizedBox(width: 8),
            Expanded(child: GgField(controller: _edition, label: 'Edition', readOnly: ro)),
          ],
        ),
        const GgSection(title: 'Citation preview'),
        CitationBox(citation: _citation, busy: _citing, note: _citationNote, onAsk: ro ? null : _askSpoonie, style: widget.citationStyle),
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text('${_chosenPages.length} of $_max pages chosen', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ),
      ],
    );
  }

  Widget _stepTwo(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final count = _end - _start + 1;
    return ListView(
      key: const ValueKey(2),
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
      children: [
        GgSection(title: 'Extracted text', caption: 'Page ${_start + _review} · ${_review + 1} of $count'),
        GgField(controller: _pageText, label: 'Page ${_start + _review}', minLines: 10, maxLines: 18, readOnly: widget.viewOnly),
        const SizedBox(height: 10),
        Row(
          children: [
            GgPill(icon: Icons.chevron_left_rounded, label: 'Previous', tonal: true, onTap: () {
              if (_review > 0) _goPage(_review - 1);
            }),
            const Spacer(),
            GgPill(icon: Icons.chevron_right_rounded, label: 'Next', tonal: true, onTap: () {
              if (_review + 1 < count) _goPage(_review + 1);
            }),
          ],
        ),
        const GgSection(title: 'Generated citation'),
        CitationBox(citation: _citation, busy: _citing, note: _citationNote, onAsk: widget.viewOnly ? null : _askSpoonie, style: widget.citationStyle),
        const SizedBox(height: 14),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(20)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final (k, v) in [
                ('Title', _title.text.trim()),
                ('Author(s)', _authorString),
                ('Year', _year.text.trim()),
                ('Pages', '$_start-$_end'),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(width: 84, child: Text(k, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant))),
                      Expanded(child: Text(v.isEmpty ? '—' : v, style: theme.textTheme.bodyMedium)),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Spoonie's citation, with a button to ask again.
class CitationBox extends StatelessWidget {
  const CitationBox({super.key, required this.citation, required this.busy, required this.note, required this.onAsk, required this.style});
  final String citation;
  final bool busy;
  final String? note;
  final VoidCallback? onAsk;
  final String style;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(20)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSwitcher(
            duration: ggMotion(context, const Duration(milliseconds: 260)),
            child: busy
                ? Row(
                    key: const ValueKey('busy'),
                    children: [
                      const SizedBox.square(dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: GgTokens.red)),
                      const SizedBox(width: 10),
                      Text('Spoonie is generating your citation...', style: theme.textTheme.bodyMedium),
                    ],
                  )
                : SelectableText(
                    key: ValueKey(citation),
                    citation.isEmpty ? 'Ask Spoonie preview will appear here.' : citation,
                    style: theme.textTheme.bodyMedium?.copyWith(color: citation.isEmpty ? scheme.onSurfaceVariant : null, height: 1.5),
                  ),
          ),
          if (note != null) Padding(padding: const EdgeInsets.only(top: 10), child: GgNotice(text: note!)),
          if (onAsk != null) ...[
            const SizedBox(height: 12),
            GgPill(icon: Icons.auto_awesome_rounded, label: busy ? 'Spoonie…' : 'Ask Spoonie · $style', busy: busy, onTap: onAsk!),
          ],
        ],
      ),
    );
  }
}
