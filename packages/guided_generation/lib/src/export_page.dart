import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:doc_oct/doc_oct.dart' as doc;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import 'config_models.dart';
import 'draft_store.dart';
import 'editor_page.dart' show titlePageDate;
import 'generation_models.dart';
import 'host.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

const _lf = '\n';
const _pdfMime = 'application/pdf';
const _txtMime = 'text/plain';

// ── The document as files ────────────────────────────────────────────────

/// The Editor's Quill ops as Doc Oct's formatted paragraphs (runs with bold,
/// italics, underline and strikethrough; list and indent from each line).
List<doc.PdfParagraph> pdfParagraphs(List<Map<String, dynamic>> delta) {
  final out = <doc.PdfParagraph>[];
  var runs = <doc.PdfRun>[];
  for (final op in delta) {
    final insert = op['insert'];
    if (insert is! String) continue;
    final a = (op['attributes'] as Map?) ?? const {};
    final parts = insert.split(_lf);
    for (final (i, part) in parts.indexed) {
      if (part.isNotEmpty) {
        runs.add(doc.PdfRun(part, bold: a['bold'] == true, italic: a['italic'] == true, underline: a['underline'] == true, strike: a['strike'] == true));
      }
      if (i < parts.length - 1) {
        // A line ends here; a lone newline op carries the line's own format.
        final line = insert == _lf ? a : const {};
        final list = line['list'];
        out.add(doc.PdfParagraph(runs, list: list == 'bullet' || list == 'ordered' ? list as String : null, indent: (line['indent'] as num?)?.toInt() ?? 0));
        runs = [];
      }
    }
  }
  if (runs.isNotEmpty) out.add(doc.PdfParagraph(runs));
  return [for (final p in out) if (p.text.trim().isNotEmpty) p];
}

/// A file name from the title: "Kings and Temples" → "kings-and-temples.pdf".
String exportFileName(String title, String ext) {
  final safe = title.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-').replaceAll(RegExp(r'^-+|-+$'), '');
  return '${safe.isEmpty ? 'octopilot-export' : safe}.$ext';
}

/// Pages in a finished PDF.
int pdfPageCount(Uint8List bytes) => RegExp(r'/Type\s*/Page(?![s\w])').allMatches(latin1.decode(bytes, allowInvalid: true)).length;

/// Everything the Export step hands out, built once from the draft.
class ExportDocument {
  ExportDocument(this.draft)
      : document = draft.document ?? GuidedDocument.start(draft.essay?.essay ?? '', draft.config?.citationStyle ?? 'APA');

  final GuidedDraft draft;
  final GuidedDocument document;

  GuidedFormat get _f => draft.format ?? const GuidedFormat();
  GuidedConfig get _c => draft.config ?? const GuidedConfig();

  String get title {
    final t = _f.finalEssayTitle.trim().isNotEmpty ? _f.finalEssayTitle.trim() : (draft.analysis?.essayTopic.trim() ?? '');
    return t.isEmpty ? 'Untitled document' : t;
  }

  doc.FormatStyle get style => switch (document.style) {
        'MLA' => doc.FormatStyle.mla,
        'Chicago' => doc.FormatStyle.chicago,
        'Harvard' => doc.FormatStyle.harvard,
        'IEEE' => doc.FormatStyle.ieee,
        _ => doc.FormatStyle.apa,
      };

  List<doc.PdfParagraph> get paragraphs => pdfParagraphs(document.delta);

  String get bodyText => [for (final p in paragraphs) p.text.trim()].join('$_lf$_lf');

  int get words => countWords(bodyText);

  List<String> get references => referenceEntries(
        style: document.style,
        writtenStyle: _c.citationStyle,
        bibliography: draft.essay?.bibliography ?? '',
        sources: sourcesForWriting(_c),
      );

  String get course => _f.subjectCode.trim().isEmpty ? _f.courseInfo.trim() : '${_f.courseInfo.trim()} (${_f.subjectCode.trim()})';

  doc.EssayInput get pdfInput => doc.DocPdf.inputFrom(
        style: style,
        title: title,
        studentName: _f.studentName,
        institution: _f.institutionName,
        course: course,
        instructor: _f.instructorName,
        date: titlePageDate(_f.essayDate),
        abstractText: '',
        keywords: '',
        bodyText: bodyText,
        sources: const [],
        references: references,
        richBody: paragraphs,
      );

  /// The plain-text file: the heading lines, the body, the references.
  String get text {
    final head = [title, _f.studentName, _f.institutionName, course, _f.instructorName, titlePageDate(_f.essayDate)]
        .where((l) => l.trim().isNotEmpty)
        .join(_lf);
    final heading = switch (document.style) {
      'MLA' => 'Works Cited',
      'Chicago' => 'Bibliography',
      'Harvard' => 'Reference List',
      _ => 'References',
    };
    final refs = references;
    return [head, bodyText, if (refs.isNotEmpty) '$heading$_lf$_lf${refs.join(_lf)}'].join('$_lf$_lf$_lf');
  }
}

/// Where files go: the PDF maker, the system's save dialog and share sheet.
class ExportService {
  const ExportService();

  Future<Uint8List> pdf(doc.EssayInput input, doc.FormatStyle style) => doc.DocPdf.render(input: input, style: style);

  /// True when the file was saved (false if the student closed the dialog).
  Future<bool> save(String name, Uint8List bytes) async {
    final path = await FilePicker.platform.saveFile(fileName: name, bytes: bytes);
    return path != null;
  }

  Future<void> share(String name, Uint8List bytes, String mime) =>
      SharePlus.instance.share(ShareParams(files: [XFile.fromData(bytes, mimeType: mime, name: name)], fileNameOverrides: [name]));
}

final exportServiceProvider = Provider<ExportService>((ref) => const ExportService());

// ── The page ─────────────────────────────────────────────────────────────

/// Step 9: Export. The finished pages fanned out, one Save (PDF or text) and a
/// Share, then the web's thank-you finale.
class GuidedExportPage extends ConsumerStatefulWidget {
  const GuidedExportPage({super.key, this.onNewEssay});

  /// "Start a new essay": the host's way back to step 1 (the draft is
  /// cleared first). Without it, this page pops to the first route.
  final VoidCallback? onNewEssay;

  @override
  ConsumerState<GuidedExportPage> createState() => _GuidedExportPageState();
}

class _GuidedExportPageState extends ConsumerState<GuidedExportPage> with TickerProviderStateMixin {
  ExportDocument? _doc;
  bool _loaded = false;
  bool _pdfMode = true;
  bool _busy = false;
  String? _error;
  int? _pages;
  Uint8List? _pdf;
  String? _savedName;
  bool _finale = false;

  late final _float = AnimationController(vsync: this, duration: const Duration(seconds: 4));
  late final _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  @override
  void initState() {
    super.initState();
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted) return;
      setState(() {
        _doc = d?.essay == null ? null : ExportDocument(d!);
        _loaded = true;
      });
      if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
        _intro.value = 1;
      } else {
        _intro.forward();
      }
      if (_doc != null) _makePdf();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _float.stop();
    } else if (!_float.isAnimating) {
      _float.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _float.dispose();
    _intro.dispose();
    super.dispose();
  }

  /// Made ahead, so Save is instant and the page count is real.
  Future<Uint8List?> _makePdf() async {
    final d = _doc;
    if (d == null) return null;
    if (_pdf != null) return _pdf;
    try {
      final bytes = await ref.read(exportServiceProvider).pdf(d.pdfInput, d.style);
      if (!mounted) return null;
      setState(() {
        _pdf = bytes;
        _pages = pdfPageCount(bytes);
      });
      return bytes;
    } on Object {
      if (mounted) setState(() => _error = "Your PDF couldn't be made just now. Try again.");
      return null;
    }
  }

  ({String name, Uint8List bytes, String mime})? _fileReady() {
    final d = _doc;
    if (d == null) return null;
    if (_pdfMode) {
      final b = _pdf;
      return b == null ? null : (name: exportFileName(d.title, 'pdf'), bytes: b, mime: _pdfMime);
    }
    return (name: exportFileName(d.title, 'txt'), bytes: Uint8List.fromList(utf8.encode(d.text)), mime: _txtMime);
  }

  Future<({String name, Uint8List bytes, String mime})?> _file() async {
    if (_pdfMode && _pdf == null) await _makePdf();
    return _fileReady();
  }

  Future<void> _save() async {
    if (_busy) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final f = await _file();
      if (f == null) return;
      final saved = await ref.read(exportServiceProvider).save(f.name, f.bytes);
      if (!mounted || !saved) return;
      HapticFeedback.mediumImpact();
      await Future<void>.delayed(const Duration(milliseconds: 90));
      HapticFeedback.lightImpact();
      setState(() {
        _savedName = f.name;
        _finale = true;
      });
    } on Object {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() => _error = "That file couldn't be saved. Try again, or share it instead.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _share() async {
    if (_busy) return;
    HapticFeedback.selectionClick();
    setState(() => _error = null);
    try {
      final f = await _file();
      if (f == null) return;
      await ref.read(exportServiceProvider).share(f.name, f.bytes, f.mime);
    } on Object {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      setState(() => _error = "That file couldn't be shared. Try again.");
    }
  }

  Future<void> _newEssay() async {
    HapticFeedback.mediumImpact();
    final go = await ggConfirm(
      context,
      title: 'Start a new essay?',
      body: 'This essay stays in your files. The guide starts again from the first step.',
      yes: 'Start a new essay',
      no: 'Not now',
      icon: Icons.auto_awesome_rounded,
    );
    if (!go || !mounted) return;
    await ref.read(draftStoreProvider).clear();
    if (!mounted) return;
    final host = widget.onNewEssay;
    if (host != null) {
      host();
    } else {
      Navigator.of(context).popUntil((r) => r.isFirst);
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return PopScope(
      canPop: !_finale,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _finale = false);
      },
      child: Theme(
        data: ggTheme(Theme.of(context).brightness),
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
                    : AnimatedSwitcher(
                        duration: ggMotion(context, const Duration(milliseconds: 520)),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(a), child: child),
                        ),
                        child: _finale ? _finaleView(context) : _exportView(context, account, host),
                      ),
              ),
            ),
          );
        }),
      ),
    );
  }

  Widget _exportView(BuildContext context, GuidedAccount? account, GuidedHost host) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final d = _doc;
    return Column(
      key: const ValueKey('export'),
      children: [
        GgTopBar(account: account, hasMenu: host.menu != null, title: 'Export', step: 9),
        Expanded(
          child: d == null
              ? const Center(
                  child: Padding(padding: EdgeInsets.all(24), child: GgNotice(text: 'There is no essay to export yet. Go back and generate it first.')),
                )
              : _CenteredScroll(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  children: [
                    _PageStack(doc: d, float: _float, intro: _intro),
                    const SizedBox(height: 10),
                    Center(
                      child: Semantics(
                        container: true,
                        label: 'Ready to submit',
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          decoration: BoxDecoration(color: const Color(0xFF22C55E).withValues(alpha: .14), borderRadius: BorderRadius.circular(99)),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.check_circle_outline_rounded, size: 16, color: Color(0xFF86EFAC)),
                              const SizedBox(width: 6),
                              Text('Ready to submit', style: theme.textTheme.labelMedium?.copyWith(color: const Color(0xFF86EFAC))),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Text(d.title, textAlign: TextAlign.center, style: theme.textTheme.headlineSmall),
                    const SizedBox(height: 4),
                    AnimatedSwitcher(
                      duration: ggMotion(context, const Duration(milliseconds: 260)),
                      child: Text(
                        [d.document.style, if (_pages != null) '$_pages pages', '${ggThousands(d.words)} words'].join(' · '),
                        key: ValueKey(_pages),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
        ),
        if (d != null) _actions(context),
      ],
    );
  }

  Widget _actions(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 220)),
            child: _error == null
                ? const SizedBox(width: double.infinity)
                : Padding(padding: const EdgeInsets.only(bottom: 10), child: GgNotice(text: _error!)),
          ),
          _FileKind(
            pdf: _pdfMode,
            onChanged: (pdf) {
              if (pdf == _pdfMode) return;
              HapticFeedback.selectionClick();
              setState(() {
                _pdfMode = pdf;
                _error = null;
              });
            },
          ),
          const SizedBox(height: 10),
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
              const SizedBox(width: 10),
              Expanded(
                child: GgPrimaryButton(
                  label: _pdfMode ? 'Save PDF' : 'Save text file',
                  icon: Icons.download_rounded,
                  busy: _busy,
                  onPressed: _save,
                ),
              ),
              const SizedBox(width: 10),
              GgCircle(
                icon: Icons.ios_share_rounded,
                tooltip: 'Share',
                size: 52,
                background: scheme.surfaceContainerHigh,
                foreground: scheme.onSurface,
                onTap: _share,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _finaleView(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const lines = [
      'Thanks for using Octopilot AI.',
      'This page is where your final draft stops being a file and starts becoming a memory.',
      'Every paragraph here was carried by long nights, stubborn ideas, and a workflow built to carry the weight.',
    ];
    Widget rise(int beat, Widget child) => TweenAnimationBuilder<double>(
          tween: Tween(begin: 0, end: 1),
          duration: ggMotion(context, Duration(milliseconds: 600 + beat * 280)),
          curve: Interval(math.min(.8, beat * .16), 1, curve: Curves.easeOutCubic),
          builder: (_, t, c) => Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 16 * (1 - t)), child: c)),
          child: child,
        );
    return Padding(
      key: const ValueKey('finale'),
      padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
      child: Column(
        children: [
          if (_savedName != null)
            rise(
              0,
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(99)),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.check_rounded, size: 16, color: Color(0xFF86EFAC)),
                    const SizedBox(width: 6),
                    Flexible(child: Text('$_savedName saved', overflow: TextOverflow.ellipsis, style: theme.textTheme.labelMedium)),
                  ],
                ),
              ),
            ),
          const Spacer(),
          rise(1, _GlowLogo(float: _float)),
          const SizedBox(height: 28),
          rise(2, Text('Your essay leaves here,', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall)),
          rise(3, Text('but a piece of us goes with it.', textAlign: TextAlign.center, style: theme.textTheme.headlineSmall?.copyWith(color: const Color(0xFFF09595)))),
          const SizedBox(height: 16),
          for (final (i, l) in lines.indexed)
            rise(
              4 + i,
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Text(l, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant, height: 1.6)),
              ),
            ),
          const Spacer(),
          rise(
            6,
            SizedBox(
              width: double.infinity,
              child: GgPrimaryButton(label: 'Start a new essay', icon: Icons.auto_awesome_rounded, onPressed: _newEssay),
            ),
          ),
          const SizedBox(height: 6),
          TextButton(
            onPressed: () {
              HapticFeedback.selectionClick();
              setState(() => _finale = false);
            },
            child: const Text('Back to my essay'),
          ),
        ],
      ),
    );
  }
}

/// Scrolls when it must; otherwise sits in the middle of the room.
class _CenteredScroll extends StatelessWidget {
  const _CenteredScroll({required this.padding, required this.children});
  final EdgeInsets padding;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
        builder: (context, box) => SingleChildScrollView(
          padding: padding,
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: math.max(0, box.maxHeight - padding.vertical)),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      );
}

/// PDF or plain text, as a two-way pill.
class _FileKind extends StatelessWidget {
  const _FileKind({required this.pdf, required this.onChanged});
  final bool pdf;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget side(bool isPdf, IconData icon, String label) {
      final on = pdf == isPdf;
      return Expanded(
        child: Semantics(
          container: true,
          button: true,
          selected: on,
          label: label,
          excludeSemantics: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onChanged(isPdf),
            child: SizedBox(
              height: 40,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 17, color: on ? const Color(0xFFF09595) : scheme.onSurfaceVariant),
                  const SizedBox(width: 6),
                  Text(label, style: theme.textTheme.labelLarge?.copyWith(color: on ? const Color(0xFFF09595) : scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(99)),
      child: Stack(
        children: [
          AnimatedAlign(
            duration: ggMotion(context, const Duration(milliseconds: 260)),
            curve: Curves.easeOutCubic,
            alignment: pdf ? Alignment.centerLeft : Alignment.centerRight,
            child: FractionallySizedBox(
              widthFactor: .5,
              child: Container(height: 40, decoration: BoxDecoration(color: GgTokens.red.withValues(alpha: .18), borderRadius: BorderRadius.circular(99))),
            ),
          ),
          Row(children: [side(true, Icons.picture_as_pdf_outlined, 'PDF'), side(false, Icons.description_outlined, 'Text')]),
        ],
      ),
    );
  }
}

/// The finished pages fanned out: the title page in front, the body and the
/// references behind, rising in and drifting a little.
class _PageStack extends StatelessWidget {
  const _PageStack({required this.doc, required this.float, required this.intro});
  final ExportDocument doc;
  final Animation<double> float;
  final Animation<double> intro;

  @override
  Widget build(BuildContext context) {
    const w = 168.0, h = 218.0;
    return Semantics(
      label: 'The finished pages of ${doc.title}',
      excludeSemantics: true,
      child: SizedBox(
        height: 270,
        child: AnimatedBuilder(
          animation: Listenable.merge([float, intro]),
          builder: (_, _) {
            final t = Curves.easeOutBack.transform(intro.value.clamp(0, 1));
            final drift = math.sin(float.value * math.pi) * 3;
            Widget sheet(Widget child, double angle, double dx, double dy, double fade) => Transform.translate(
                  offset: Offset(dx * t, dy + 24 * (1 - t)),
                  child: Transform.rotate(angle: angle * t, child: Opacity(opacity: (fade * intro.value).clamp(0, 1), child: child)),
                );
            return Stack(
              alignment: Alignment.center,
              children: [
                Positioned(
                  bottom: 22,
                  child: Container(
                    width: 170,
                    height: 26,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(99),
                      boxShadow: [BoxShadow(color: GgTokens.red.withValues(alpha: .38 * intro.value), blurRadius: 46, spreadRadius: 2)],
                    ),
                  ),
                ),
                sheet(const _Sheet(width: w, height: h, lines: 9), -.16, -44, 8, .75),
                sheet(_Sheet(width: w, height: h, lines: 6, heading: _referencesHeading(doc.document.style)), .14, 46, 6, .85),
                sheet(_Sheet(width: w, height: h, title: doc.title, front: true, subtitle: [doc.draft.format?.studentName ?? '', doc.course, titlePageDate(doc.draft.format?.essayDate ?? '')]), 0, 0, -4 + drift, 1),
              ],
            );
          },
        ),
      ),
    );
  }

  static String _referencesHeading(String style) => switch (style) {
        'MLA' => 'Works Cited',
        'Chicago' => 'Bibliography',
        'Harvard' => 'Reference List',
        _ => 'References',
      };
}

class _Sheet extends StatelessWidget {
  const _Sheet({required this.width, required this.height, this.lines = 0, this.heading, this.title, this.subtitle = const [], this.front = false});
  final double width, height;
  final int lines;
  final String? heading, title;
  final List<String> subtitle;
  final bool front;

  @override
  Widget build(BuildContext context) {
    const serif = TextStyle(fontFamily: 'packages/doc_oct/Tinos', fontFamilyFallback: ['Georgia', 'serif'], color: Color(0xFF1A1A1A));
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(6),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: front ? .5 : .35), blurRadius: front ? 30 : 18, offset: const Offset(0, 10))],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Align(alignment: Alignment.topRight, child: Text('1', style: TextStyle(fontSize: 7, color: Color(0xFF777777)))),
          if (title != null) ...[
            const SizedBox(height: 50),
            Text(title!, textAlign: TextAlign.center, maxLines: 3, overflow: TextOverflow.ellipsis, style: serif.copyWith(fontSize: 10, fontWeight: FontWeight.w700, height: 1.5)),
            const SizedBox(height: 8),
            for (final s in subtitle)
              if (s.trim().isNotEmpty)
                Text(s, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: serif.copyWith(fontSize: 7.5, height: 1.9, color: const Color(0xFF333333))),
          ],
          if (heading != null) ...[
            const SizedBox(height: 10),
            Text(heading!, textAlign: TextAlign.center, style: serif.copyWith(fontSize: 8, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
          ] else if (title == null)
            const SizedBox(height: 40),
          for (var i = 0; i < lines; i++)
            Container(
              height: 3,
              margin: EdgeInsets.only(bottom: 6, right: i % 3 == 2 ? 40 : 0),
              decoration: BoxDecoration(color: const Color(0xFFDCDCE0), borderRadius: BorderRadius.circular(2)),
            ),
        ],
      ),
    );
  }
}

/// The Octopilot logo in a breathing red glow.
class _GlowLogo extends StatelessWidget {
  const _GlowLogo({required this.float});
  final Animation<double> float;

  @override
  Widget build(BuildContext context) => SizedBox.square(
        dimension: 132,
        child: AnimatedBuilder(
          animation: float,
          builder: (_, _) {
            final t = Curves.easeInOut.transform(float.value);
            return Stack(
              alignment: Alignment.center,
              children: [
                Container(
                  width: 92 + 18 * t,
                  height: 92 + 18 * t,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [BoxShadow(color: GgTokens.red.withValues(alpha: .3 + .25 * t), blurRadius: 40 + 16 * t, spreadRadius: 4 + 4 * t)],
                  ),
                ),
                ClipOval(
                  child: Image.asset(
                    'assets/images/octopilot.png',
                    package: 'guided_generation',
                    width: 92,
                    height: 92,
                    fit: BoxFit.cover,
                    semanticLabel: 'Octopilot',
                    errorBuilder: (_, _, _) => const Icon(Icons.auto_awesome_rounded, size: 48, color: GgTokens.red),
                  ),
                ),
              ],
            );
          },
        ),
      );
}
