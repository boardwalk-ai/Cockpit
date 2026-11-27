import 'dart:async';
import 'dart:math' as math;

import 'package:doc_oct/doc_oct.dart' as doc;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_quill/flutter_quill.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_models.dart';
import 'draft_store.dart';
import 'export_page.dart';
import 'generation_models.dart';
import 'host.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

const _lf = '\n';

doc.FormatStyle _formatStyle(String s) => switch (s) {
      'MLA' => doc.FormatStyle.mla,
      'Chicago' => doc.FormatStyle.chicago,
      'Harvard' => doc.FormatStyle.harvard,
      'IEEE' => doc.FormatStyle.ieee,
      _ => doc.FormatStyle.apa,
    };

/// The sections Doc Oct lays out for [style] (Guided has no abstract page).
List<String> editorSections(String style) => switch (style) {
      'MLA' => ['Essay', 'Works Cited'],
      'Chicago' => ['Title page', 'Essay', 'Bibliography'],
      'IEEE' => ['Essay', 'References'],
      'Harvard' => ['Title page', 'Essay', 'Reference List'],
      _ => ['Title page', 'Essay', 'References'],
    };

/// "November 22 2026" (Format's) as a title page writes it.
String titlePageDate(String essayDate) {
  final parts = essayDate.trim().split(RegExp(r'\s+'));
  if (parts.length < 3) return essayDate.trim();
  return '${parts[0]} ${parts[1]}, ${parts[2]}';
}

/// Step 8: Editor. The essay laid out by Doc Oct's formatter, in any of its
/// five styles (switched live, like Doc Oct); text edited full width with
/// text tools; in-text citations brought up to a new style on request.
class GuidedEditorPage extends ConsumerStatefulWidget {
  const GuidedEditorPage({super.key, this.resume = false});

  /// Opened from Continue: go on to Export when the draft is already there.
  final bool resume;

  @override
  ConsumerState<GuidedEditorPage> createState() => _GuidedEditorPageState();
}

class _GuidedEditorPageState extends ConsumerState<GuidedEditorPage> with TickerProviderStateMixin {
  GuidedDraft? _draft;
  GuidedDocument? _doc;
  bool _loaded = false;
  bool _editing = false;
  bool _reciting = false;
  String? _error;
  String? _note;
  Timer? _noteTimer;
  Timer? _saveTimer;
  int? _pageCount;

  /// The body being edited: the truth for the text.
  QuillController? _body;
  final _bodyFocus = FocusNode();
  final _bodyScroll = ScrollController();
  final _paperFocus = FocusNode(canRequestFocus: false);
  final _paperScroll = ScrollController();

  /// A read-only copy laid on the paper, refreshed when editing ends.
  QuillController? _paper;

  // Title-page fields, from Format (edited there, not here).
  final _title = TextEditingController();
  final _abstract = TextEditingController();
  final _keywords = TextEditingController();
  final _fields = {for (final k in doc.DocFieldKind.values) k: TextEditingController()};

  final _view = TransformationController();
  final _contentKey = GlobalKey();
  final _pageKeys = <GlobalKey>[];
  double? _fit;
  late final _move = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  Animation<Matrix4>? _moveTo;

  @override
  void initState() {
    super.initState();
    _move.addListener(() {
      final m = _moveTo;
      if (m != null) _view.value = m.value;
    });
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted || d == null) {
        if (mounted) setState(() => _loaded = true);
        return;
      }
      final c = d.config ?? const GuidedConfig();
      final document = d.document ?? GuidedDocument.start(d.essay?.essay ?? '', c.citationStyle);
      _fillFields(d);
      _body = QuillController(
        document: Document.fromJson(document.delta),
        selection: const TextSelection.collapsed(offset: 0),
      )..addListener(_onBody);
      _paper = _readOnlyCopy();
      setState(() {
        _draft = d.document == null ? d.copyWith(document: document) : d;
        _doc = document;
        _loaded = true;
      });
      if (d.document == null) ref.read(draftStoreProvider).save(_draft!);
      _measureSoon();
      if (widget.resume && d.step.index >= GuidedStep.export.index) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _openExport();
        });
      }
    });
  }

  @override
  void dispose() {
    _noteTimer?.cancel();
    _saveTimer?.cancel();
    _body?.removeListener(_onBody);
    _body?.dispose();
    _paper?.dispose();
    _bodyFocus.dispose();
    _bodyScroll.dispose();
    _paperFocus.dispose();
    _paperScroll.dispose();
    _move.dispose();
    _view.dispose();
    for (final c in [_title, _abstract, _keywords, ..._fields.values]) {
      c.dispose();
    }
    super.dispose();
  }

  void _fillFields(GuidedDraft d) {
    final f = d.format ?? const GuidedFormat();
    _title.text = f.finalEssayTitle.isNotEmpty ? f.finalEssayTitle : (d.analysis?.essayTopic ?? '');
    _fields[doc.DocFieldKind.studentName]!.text = f.studentName;
    _fields[doc.DocFieldKind.institutionName]!.text = f.institutionName;
    _fields[doc.DocFieldKind.courseName]!.text =
        f.subjectCode.trim().isEmpty ? f.courseInfo : '${f.courseInfo} (${f.subjectCode.trim()})'.trim();
    _fields[doc.DocFieldKind.instructorName]!.text = f.instructorName;
    _fields[doc.DocFieldKind.date]!.text = titlePageDate(f.essayDate);
  }

  QuillController _readOnlyCopy() => QuillController(
        document: Document.fromJson(_body!.document.toDelta().toJson()),
        selection: const TextSelection.collapsed(offset: 0),
        readOnly: true,
      );

  String get _plain => _body?.document.toPlainText() ?? '';

  // ── Saving ─────────────────────────────────────────────────────────────

  void _onBody() {
    if (!mounted) return;
    setState(() {});
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(milliseconds: 800), _save);
  }

  Future<void> _save() async {
    final d = _draft;
    final document = _doc;
    final body = _body;
    if (d == null || document == null || body == null) return;
    final next = document.copyWith(delta: [for (final op in body.document.toDelta().toJson()) Map<String, dynamic>.from(op as Map)]);
    _doc = next;
    // The essay's text follows the edits (paragraphs apart, as Lucas wrote
    // them), so Preview and Humanizer show what's here.
    final text = [for (final l in _plain.split(_lf)) if (l.trim().isNotEmpty) l.trimRight()].join('$_lf$_lf');
    final essay = d.essay;
    _draft = d.copyWith(document: next, essay: essay == null || essay.essay == text ? null : essay.withText(text));
    await ref.read(draftStoreProvider).save(_draft!);
  }

  void _flash(String text) {
    _noteTimer?.cancel();
    setState(() {
      _note = text;
      _error = null;
    });
    _noteTimer = Timer(const Duration(milliseconds: 2600), () {
      if (mounted) setState(() => _note = null);
    });
  }

  // ── Style ──────────────────────────────────────────────────────────────

  Future<void> _setStyle(String style) async {
    final document = _doc;
    if (document == null || document.style == style) return;
    HapticFeedback.selectionClick();
    setState(() {
      _doc = document.copyWith(style: style);
      _pageCount = null;
      _error = null;
    });
    _draft = _draft!.copyWith(document: _doc);
    await ref.read(draftStoreProvider).save(_draft!);
    _measureSoon();
  }

  Future<void> _updateCitations() async {
    final document = _doc;
    final body = _body;
    if (document == null || body == null || _reciting) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _reciting = true;
      _error = null;
    });
    final c = _draft?.config ?? const GuidedConfig();
    try {
      final swaps = await ref.read(guidedApiProvider).recite(
            essay: _plain,
            from: document.citationsStyle,
            to: document.style,
            sources: sourcesForWriting(c),
          );
      if (!mounted) return;
      var changed = 0;
      for (final s in swaps) {
        // From the end, so earlier offsets stay right.
        final text = body.document.toPlainText();
        final at = <int>[];
        var i = text.indexOf(s.find);
        while (i >= 0) {
          at.add(i);
          i = text.indexOf(s.find, i + s.find.length);
        }
        for (final start in at.reversed) {
          body.replaceText(start, s.find.length, s.replace, null);
          changed++;
        }
      }
      _doc = _doc!.copyWith(citationsStyle: document.style);
      await _save();
      _refreshPaper();
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() => _reciting = false);
      _flash(changed == 0 ? 'No citations needed changing.' : 'Citations updated to ${document.style} ($changed change${changed == 1 ? '' : 's'}).');
    } on GuidedApiException catch (e) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() {
        _reciting = false;
        _error = e.message;
      });
    }
  }

  // ── Editing ────────────────────────────────────────────────────────────

  void _startEditing() {
    HapticFeedback.selectionClick();
    setState(() {
      _editing = true;
      _error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _bodyFocus.requestFocus();
    });
  }

  Future<void> _doneEditing() async {
    _saveTimer?.cancel();
    FocusScope.of(context).unfocus();
    await _save();
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    _refreshPaper();
    setState(() => _editing = false);
    _measureSoon();
  }

  void _refreshPaper() {
    final old = _paper;
    setState(() => _paper = _readOnlyCopy());
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  // ── Paper view ─────────────────────────────────────────────────────────

  /// Sheets, counting the body's overflow onto more pages (Doc Oct's content
  /// box is 864px tall).
  void _measureSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      var pages = 0;
      for (final k in _pageKeys) {
        final box = k.currentContext?.findRenderObject() as RenderBox?;
        if (box == null || !box.hasSize) continue;
        pages += math.max(1, (box.size.height / 864).ceil());
      }
      if (pages > 0 && pages != _pageCount) setState(() => _pageCount = pages);
    });
  }

  void _fitTo(double width) {
    final fit = width / (doc.PagedDocument.pageWidth + 32);
    if (_fit == fit) return;
    _fit = fit;
    _view.value = Matrix4.identity()..scaleByDouble(fit, fit, 1, 1);
  }

  Future<void> _jumpTo(int section) async {
    if (section >= _pageKeys.length) return;
    final target = _pageKeys[section].currentContext?.findRenderObject() as RenderBox?;
    final content = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (target == null || content == null) return;
    final y = target.localToGlobal(Offset.zero, ancestor: content).dy;
    final scale = _view.value.getMaxScaleOnAxis();
    final end = Matrix4.identity()
      ..translateByDouble(0, -math.max(0.0, (y - 70) * scale), 0, 1)
      ..scaleByDouble(scale, scale, 1, 1);
    _moveTo = Matrix4Tween(begin: _view.value, end: end).animate(CurvedAnimation(parent: _move, curve: Curves.easeInOutCubic));
    HapticFeedback.lightImpact();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _view.value = end;
    } else {
      await _move.forward(from: 0);
    }
  }

  Future<void> _showOutline() async {
    final document = _doc;
    if (document == null) return;
    HapticFeedback.selectionClick();
    final picked = await showModalBottomSheet<int>(
      context: context,
      builder: (_) => Theme(
        data: ggTheme(Theme.of(context).brightness),
        child: _OutlineSheet(sections: editorSections(document.style), pages: _pageCount, words: countWords(_plain)),
      ),
    );
    if (picked != null && mounted) await _jumpTo(picked);
  }

  Future<void> _export() async {
    _saveTimer?.cancel();
    await _save();
    final d = _draft;
    if (d == null || !mounted) return;
    final saved = d.copyWith(step: d.step.index > GuidedStep.export.index ? d.step : GuidedStep.export);
    await ref.read(draftStoreProvider).save(saved);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    _draft = saved;
    await _openExport();
  }

  Future<void> _openExport() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 520),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => const GuidedExportPage(),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: SlideTransition(position: Tween(begin: const Offset(0, .05), end: Offset.zero).animate(t), child: child),
          );
        },
      ),
    );
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return PopScope(
      canPop: !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _saveTimer?.cancel();
          _save();
        } else {
          _doneEditing();
        }
      },
      child: Theme(
        data: ggTheme(Theme.of(context).brightness),
        child: Localizations.override(
          context: context,
          delegates: const [FlutterQuillLocalizations.delegate],
          child: Builder(builder: (context) {
            final scheme = Theme.of(context).colorScheme;
            return ValueListenableBuilder<GuidedAccount?>(
              valueListenable: host.account,
              builder: (context, account, _) => Scaffold(
                backgroundColor: scheme.surface,
                drawer: host.menu?.call(context),
                body: SafeArea(
                  child: !_loaded
                      ? const Center(child: CircularProgressIndicator())
                      : _doc == null
                          ? Column(
                              children: [
                                GgTopBar(account: account, hasMenu: host.menu != null, title: 'Editor', step: 8),
                                const Expanded(
                                  child: Center(
                                    child: Padding(
                                      padding: EdgeInsets.all(24),
                                      child: GgNotice(text: 'There is no essay to edit yet. Go back and generate it first.'),
                                    ),
                                  ),
                                ),
                              ],
                            )
                          : AnimatedSwitcher(
                              duration: ggMotion(context, const Duration(milliseconds: 320)),
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, a) => FadeTransition(
                                opacity: a,
                                child: ScaleTransition(scale: Tween(begin: .97, end: 1.0).animate(a), child: child),
                              ),
                              child: _editing ? _editor(context) : _reader(context, account, host),
                            ),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }

  // ── Reading: the formatted pages ───────────────────────────────────────

  Widget _reader(BuildContext context, GuidedAccount? account, GuidedHost host) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final document = _doc!;
    return Column(
      key: const ValueKey('read'),
      children: [
        GgTopBar(account: account, hasMenu: host.menu != null, title: 'Editor', step: 8),
        SizedBox(
          height: 44,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
            children: [
              for (final s in editorStyles)
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _StylePill(style: _formatStyle(s), name: s, selected: document.style == s, onTap: () => _setStyle(s)),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 16, 6),
          child: Row(
            children: [
              Expanded(
                child: AnimatedSwitcher(
                  duration: ggMotion(context, const Duration(milliseconds: 220)),
                  child: Text(
                    '${_pageCount == null ? '' : '$_pageCount pages · '}${ggThousands(countWords(_plain))} words',
                    key: ValueKey('$_pageCount-${countWords(_plain)}'),
                    style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
              _RedPill(icon: Icons.edit_rounded, label: 'Edit text', onTap: _startEditing),
            ],
          ),
        ),
        Expanded(child: _paperView(context)),
        AnimatedSize(
          duration: ggSizeMotion(context, const Duration(milliseconds: 260)),
          curve: Curves.easeOutCubic,
          child: document.citationsBehind ? _citationsBanner(context, document) : const SizedBox(width: double.infinity),
        ),
        _bottom(context),
      ],
    );
  }

  Widget _paperView(BuildContext context) {
    final document = _doc!;
    final style = _formatStyle(document.style);
    final spec = doc.FormatSpec.of(style);
    final profile = spec.profile;
    final paperStyle = TextStyle(
      fontFamily: 'packages/doc_oct/Tinos',
      fontFamilyFallback: const ['Georgia', 'serif'],
      fontSize: profile.fontSize,
      height: profile.lineHeight,
      color: const Color(0xFF1A1A1A),
    );
    final fields = doc.EditorFields(
      title: _title,
      fields: _fields,
      abstractText: _abstract,
      keywords: _keywords,
      baseStyle: paperStyle,
      hintColor: const Color(0xFFB4B8BE),
      cursorColor: GgTokens.red,
    );
    final body = QuillEditor(
      controller: _paper!,
      focusNode: _paperFocus,
      scrollController: _paperScroll,
      config: QuillEditorConfig(
        scrollable: false,
        expands: false,
        showCursor: false,
        padding: EdgeInsets.zero,
        customStyles: DefaultStyles(
          paragraph: DefaultTextBlockStyle(paperStyle, const HorizontalSpacing(0, 0), const VerticalSpacing(0, 0), const VerticalSpacing(0, 0), null),
        ),
      ),
    );
    final d = _draft!;
    final pages = spec.buildPages(
      context,
      fields,
      body: body,
      sources: const [],
      style: style,
      options: doc.FormatOptions(
        includeAbstract: false,
        runningHeadHint: false,
        referenceEntries: referenceEntries(
          style: document.style,
          writtenStyle: d.config?.citationStyle ?? 'APA',
          bibliography: d.essay?.bibliography ?? '',
          sources: sourcesForWriting(d.config ?? const GuidedConfig()),
        ),
      ),
    );
    while (_pageKeys.length < pages.length) {
      _pageKeys.add(GlobalKey());
    }
    final keyed = [
      for (final (i, p) in pages.indexed)
        doc.DocPage(
          content: KeyedSubtree(key: _pageKeys[i], child: p.content),
          runningHead: p.runningHead,
          showPageNumber: p.showPageNumber,
        ),
    ];
    final last = fields.authorLastName;
    return LayoutBuilder(builder: (context, box) {
      _fitTo(box.maxWidth);
      final fit = _fit ?? 1;
      return ColoredBox(
        color: const Color(0xFF2A2A2E),
        child: InteractiveViewer(
          transformationController: _view,
          constrained: false,
          minScale: fit,
          maxScale: fit * 3,
          onInteractionStart: (_) => _move.stop(),
          child: IgnorePointer(
            child: Padding(
              key: _contentKey,
              padding: const EdgeInsets.all(16),
              child: AnimatedSwitcher(
                duration: ggMotion(context, const Duration(milliseconds: 360)),
                layoutBuilder: (current, previous) => Stack(alignment: Alignment.topCenter, children: [...previous, ?current]),
                child: doc.PagedDocument(
                  key: ValueKey(document.style),
                  pages: keyed,
                  pageLabel: (n) => style == doc.FormatStyle.mla ? '$last $n' : '$n',
                ),
              ),
            ),
          ),
        ),
      );
    });
  }

  Widget _citationsBanner(BuildContext context, GuidedDocument document) {
    final theme = Theme.of(context);
    final color = _formatStyle(document.style).color;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      padding: const EdgeInsets.fromLTRB(14, 10, 10, 10),
      decoration: BoxDecoration(color: color.withValues(alpha: .16), borderRadius: BorderRadius.circular(18)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.sync_rounded, size: 18, color: color),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Laid out in ${document.style}. Citations in the text are still ${document.citationsStyle}.',
                  style: theme.textTheme.bodySmall?.copyWith(height: 1.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Semantics(
            container: true,
            button: true,
            label: 'Update citations',
            excludeSemantics: true,
            child: Material(
              color: color,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: _reciting ? null : _updateCitations,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  child: AnimatedSwitcher(
                    duration: ggMotion(context, const Duration(milliseconds: 200)),
                    child: _reciting
                        ? const SizedBox.square(key: ValueKey('busy'), dimension: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : Text('Update citations', key: const ValueKey('label'), style: theme.textTheme.labelMedium?.copyWith(color: Colors.white)),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _bottom(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final notice = _error ?? _note;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 220)),
            child: notice == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: GgNotice(text: notice, error: _error != null, icon: _error != null ? null : Icons.check_circle_outline_rounded),
                  ),
          ),
          Row(
            children: [
              GgCircle(
                icon: Icons.arrow_back_rounded,
                tooltip: 'Back',
                size: 52,
                background: scheme.surfaceContainerHigh,
                foreground: scheme.onSurface,
                onTap: () {
                  HapticFeedback.selectionClick();
                  Navigator.of(context).maybePop();
                },
              ),
              const SizedBox(width: 8),
              GgCircle(
                icon: Icons.account_tree_outlined,
                tooltip: 'Pages',
                size: 52,
                background: scheme.surfaceContainerHigh,
                foreground: scheme.onSurface,
                onTap: _showOutline,
              ),
              const SizedBox(width: 10),
              Expanded(child: GgPrimaryButton(label: 'Export', icon: Icons.arrow_forward_rounded, onPressed: _export)),
            ],
          ),
        ],
      ),
    );
  }

  // ── Editing: full width, with text tools ───────────────────────────────

  Widget _editor(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final body = _body!;
    final text = theme.textTheme.bodyLarge?.copyWith(height: 1.75, color: scheme.onSurface) ?? const TextStyle();
    return Column(
      key: const ValueKey('edit'),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          child: Row(
            children: [
              _DonePill(onTap: _doneEditing),
              Expanded(
                child: Text(
                  '${ggThousands(countWords(_plain))} words',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
              _Tool(
                semantics: 'Undo',
                icon: Icons.undo_rounded,
                enabled: body.hasUndo,
                onTap: () {
                  HapticFeedback.selectionClick();
                  body.undo();
                },
              ),
              _Tool(
                semantics: 'Redo',
                icon: Icons.redo_rounded,
                enabled: body.hasRedo,
                onTap: () {
                  HapticFeedback.selectionClick();
                  body.redo();
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 12),
            padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
            decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(24)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Body · the title page and references stay as formatted',
                  style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: QuillEditor(
                    controller: body,
                    focusNode: _bodyFocus,
                    scrollController: _bodyScroll,
                    config: QuillEditorConfig(
                      placeholder: 'Your essay',
                      padding: EdgeInsets.zero,
                      customStyles: DefaultStyles(
                        paragraph: DefaultTextBlockStyle(text, const HorizontalSpacing(0, 0), const VerticalSpacing(0, 10), const VerticalSpacing(0, 0), null),
                        placeHolder: DefaultTextBlockStyle(
                          text.copyWith(color: scheme.onSurfaceVariant),
                          const HorizontalSpacing(0, 0),
                          const VerticalSpacing(0, 0),
                          const VerticalSpacing(0, 0),
                          null,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: _TextTools(controller: body),
        ),
      ],
    );
  }
}

/// Doc Oct's style pill: the style's letter in its colour.
class _StylePill extends StatelessWidget {
  const _StylePill({required this.style, required this.name, required this.selected, required this.onTap});
  final doc.FormatStyle style;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: '$name style',
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 220)),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? style.color.withValues(alpha: .2) : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: selected ? style.color : Colors.transparent, width: 1.4),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(99),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(6, 5, 12, 5),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 20,
                    height: 20,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: style.color, shape: BoxShape.circle),
                    child: Text(style.abbr, style: theme.textTheme.labelSmall?.copyWith(color: Colors.white)),
                  ),
                  const SizedBox(width: 6),
                  Text(name, style: theme.textTheme.labelLarge),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _RedPill extends StatelessWidget {
  const _RedPill({required this.icon, required this.label, required this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: GgTokens.red,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon, size: 16, color: Colors.white),
                  const SizedBox(width: 6),
                  Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: Colors.white)),
                ],
              ),
            ),
          ),
        ),
      );
}

class _DonePill extends StatelessWidget {
  const _DonePill({required this.onTap});
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Semantics(
        container: true,
        button: true,
        label: 'Done',
        excludeSemantics: true,
        child: Material(
          color: const Color(0xFF22C55E).withValues(alpha: .18),
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.check_rounded, size: 17, color: Color(0xFF4ADE80)),
                  const SizedBox(width: 6),
                  Text('Done', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: const Color(0xFF4ADE80))),
                ],
              ),
            ),
          ),
        ),
      );
}

/// One round tool button; lit when its format is on at the caret.
class _Tool extends StatelessWidget {
  const _Tool({required this.semantics, required this.onTap, this.icon, this.text, this.textStyle, this.active = false, this.enabled = true});
  final String semantics;
  final IconData? icon;
  final String? text;
  final TextStyle? textStyle;
  final bool active, enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = !enabled
        ? scheme.onSurface.withValues(alpha: .3)
        : active
            ? const Color(0xFFF09595)
            : scheme.onSurface;
    return Semantics(
      container: true,
      button: true,
      toggled: active,
      enabled: enabled,
      label: semantics,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 180)),
        width: 38,
        height: 38,
        decoration: BoxDecoration(color: active ? GgTokens.red.withValues(alpha: .22) : Colors.transparent, shape: BoxShape.circle),
        child: Material(
          type: MaterialType.transparency,
          shape: const CircleBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: enabled ? onTap : null,
            child: Center(
              child: icon != null ? Icon(icon, size: 20, color: fg) : Text(text!, style: (textStyle ?? const TextStyle()).copyWith(color: fg, fontSize: 17)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Bold, italic, underline, strikethrough, lists, indent and clear: the text
/// tools that keep to the formatter's layout (no fonts or alignment).
class _TextTools extends StatelessWidget {
  const _TextTools({required this.controller});
  final QuillController controller;

  bool _has(String key) => controller.getSelectionStyle().attributes.containsKey(key);
  bool _list(String value) => controller.getSelectionStyle().attributes[Attribute.list.key]?.value == value;

  void _toggle(Attribute a) {
    HapticFeedback.selectionClick();
    controller.formatSelection(_has(a.key) ? Attribute.clone(a, null) : a);
  }

  void _toggleList(Attribute a) {
    HapticFeedback.selectionClick();
    controller.formatSelection(_list(a.value as String) ? Attribute.clone(Attribute.list, null) : a);
  }

  void _clear() {
    HapticFeedback.selectionClick();
    for (final a in <Attribute<dynamic>>[Attribute.bold, Attribute.italic, Attribute.underline, Attribute.strikeThrough, Attribute.list, Attribute.indent]) {
      controller.formatSelection(Attribute.clone(a, null));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const serif = TextStyle(fontFamily: 'packages/doc_oct/Tinos', fontFamilyFallback: ['Georgia', 'serif']);
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 5),
      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(99)),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          _Tool(semantics: 'Bold', text: 'B', textStyle: serif.copyWith(fontWeight: FontWeight.w700), active: _has('bold'), onTap: () => _toggle(Attribute.bold)),
          _Tool(semantics: 'Italic', text: 'I', textStyle: serif.copyWith(fontStyle: FontStyle.italic), active: _has('italic'), onTap: () => _toggle(Attribute.italic)),
          _Tool(
            semantics: 'Underline',
            text: 'U',
            textStyle: serif.copyWith(decoration: TextDecoration.underline),
            active: _has('underline'),
            onTap: () => _toggle(Attribute.underline),
          ),
          _Tool(
            semantics: 'Strikethrough',
            text: 'S',
            textStyle: serif.copyWith(decoration: TextDecoration.lineThrough),
            active: _has('strike'),
            onTap: () => _toggle(Attribute.strikeThrough),
          ),
          Center(child: Container(width: 1, height: 22, margin: const EdgeInsets.symmetric(horizontal: 4), color: scheme.outlineVariant)),
          _Tool(semantics: 'Bulleted list', icon: Icons.format_list_bulleted_rounded, active: _list('bullet'), onTap: () => _toggleList(Attribute.ul)),
          _Tool(semantics: 'Numbered list', icon: Icons.format_list_numbered_rounded, active: _list('ordered'), onTap: () => _toggleList(Attribute.ol)),
          _Tool(
            semantics: 'Decrease indent',
            icon: Icons.format_indent_decrease_rounded,
            onTap: () {
              HapticFeedback.selectionClick();
              controller.indentSelection(false);
            },
          ),
          _Tool(
            semantics: 'Increase indent',
            icon: Icons.format_indent_increase_rounded,
            onTap: () {
              HapticFeedback.selectionClick();
              controller.indentSelection(true);
            },
          ),
          _Tool(semantics: 'Clear formatting', icon: Icons.format_clear_rounded, onTap: _clear),
        ],
      ),
    );
  }
}

class _OutlineSheet extends StatelessWidget {
  const _OutlineSheet({required this.sections, required this.pages, required this.words});
  final List<String> sections;
  final int? pages;
  final int words;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(
                children: [
                  Expanded(child: Text('Pages', style: theme.textTheme.titleLarge)),
                  Text(
                    '${pages == null ? '' : '$pages pages · '}${ggThousands(words)} words',
                    style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
            for (final (i, s) in sections.indexed)
              ListTile(
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                leading: CircleAvatar(
                  radius: 14,
                  backgroundColor: scheme.surfaceContainerHigh,
                  child: Text('${i + 1}', style: theme.textTheme.labelMedium),
                ),
                title: Text(s),
                trailing: const Icon(Icons.arrow_forward_rounded, size: 18),
                onTap: () => Navigator.pop(context, i),
              ),
          ],
        ),
      ),
    );
  }
}
