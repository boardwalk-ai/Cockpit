import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_models.dart';
import 'draft_store.dart';
import 'generation_models.dart';
import 'host.dart';
import 'humanizer_page.dart';
import 'models.dart';
import 'source_sheets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Step 6: Preview, the web's: the essay's details, its rubric grade (graded
/// once, when there's a rubric), the essay with its keywords lit up and
/// editable, and its references.
class GuidedPreviewPage extends ConsumerStatefulWidget {
  const GuidedPreviewPage({super.key, this.resume = false});

  /// Opened from Continue: go on to Humanizer when the draft is already there.
  final bool resume;

  @override
  ConsumerState<GuidedPreviewPage> createState() => _GuidedPreviewPageState();
}

class _GuidedPreviewPageState extends ConsumerState<GuidedPreviewPage> with TickerProviderStateMixin {
  GuidedDraft? _draft;
  bool _loaded = false;
  bool _grading = false;
  bool _gradeFailed = false;
  bool _moreDetails = false;
  bool _editing = false;
  final _text = TextEditingController();
  late final _glow = AnimationController(vsync: this, duration: const Duration(seconds: 4));

  bool get _dirty => _editing && _text.text != (_draft?.essay?.essay ?? '');

  @override
  void initState() {
    super.initState();
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted) return;
      _text.text = d?.essay?.essay ?? '';
      setState(() {
        _draft = d;
        _loaded = true;
      });
      _gradeOnce();
      if (widget.resume && (d?.step.index ?? 0) >= GuidedStep.humanizer.index) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _toHumanizer();
        });
      }
    });
  }

  Future<void> _toHumanizer() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => GuidedHumanizerPage(resume: widget.resume),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: SlideTransition(position: Tween(begin: const Offset(.06, 0), end: Offset.zero).animate(t), child: child),
          );
        },
      ),
    );
    // Back from step 7: the humanized text is the essay now.
    final d = await ref.read(draftStoreProvider).load();
    if (!mounted || d == null) return;
    _text.text = d.essay?.essay ?? '';
    setState(() => _draft = d);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _glow.stop();
    } else if (!_glow.isAnimating) {
      _glow.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    _glow.dispose();
    _text.dispose();
    super.dispose();
  }

  /// Graded once per essay, like the web; a grade already made is kept.
  Future<void> _gradeOnce() async {
    final d = _draft;
    final essay = d?.essay?.essay.trim() ?? '';
    if (d == null || d.rubric.isEmpty || essay.isEmpty || d.grade != null || _grading) return;
    setState(() {
      _grading = true;
      _gradeFailed = false;
    });
    try {
      final g = await ref.read(guidedApiProvider).grade(essay, d.rubric);
      if (!mounted) return;
      final saved = (_draft ?? d).copyWith(grade: g);
      await ref.read(draftStoreProvider).save(saved);
      if (!mounted) return;
      HapticFeedback.lightImpact();
      setState(() => _draft = saved);
    } on GuidedApiException {
      if (mounted) setState(() => _gradeFailed = true);
    } finally {
      if (mounted) setState(() => _grading = false);
    }
  }

  Future<void> _toggleEdit() async {
    if (!_editing) {
      HapticFeedback.selectionClick();
      setState(() => _editing = true);
      return;
    }
    await _saveEdit();
  }

  Future<void> _saveEdit() async {
    final d = _draft;
    final essay = d?.essay;
    if (d == null || essay == null) return;
    // New text: the Editor lays it out afresh (its document follows the essay).
    final saved = d.copyWith(essay: essay.withText(_text.text), clearDocument: true);
    await ref.read(draftStoreProvider).save(saved);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    FocusScope.of(context).unfocus();
    setState(() {
      _draft = saved;
      _editing = false;
    });
  }

  Future<void> _leave() async {
    final keep = await ggConfirm(
      context,
      title: 'Save your changes?',
      body: "You've edited the essay text.",
      yes: 'Save changes',
      no: 'Discard',
      icon: Icons.edit_note_rounded,
    );
    if (!mounted) return;
    if (keep) {
      await _saveEdit();
    } else {
      _text.text = _draft?.essay?.essay ?? '';
      setState(() => _editing = false);
    }
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _continue() async {
    if (_dirty) await _saveEdit();
    final d = _draft;
    if (d == null || !mounted) return;
    final saved = d.copyWith(step: d.step.index > GuidedStep.humanizer.index ? d.step : GuidedStep.humanizer);
    await ref.read(draftStoreProvider).save(saved);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() => _draft = saved);
    await _toHumanizer();
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _leave();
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
                child: Column(
                  children: [
                    GgTopBar(account: account, hasMenu: host.menu != null, title: 'Preview', step: 6),
                    Expanded(
                      child: !_loaded
                          ? const Center(child: CircularProgressIndicator())
                          : _draft?.essay == null
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(24),
                                    child: GgNotice(text: 'There is no essay to preview yet. Go back and generate it first.'),
                                  ),
                                )
                              : ListView(
                                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                                  children: [
                                    _details(context),
                                    _rubric(context),
                                    _essay(context),
                                    _references(context),
                                  ],
                                ),
                    ),
                    _bottom(context),
                  ],
                ),
              ),
            ),
          );
        }),
      ),
    );
  }

  // ── Details ────────────────────────────────────────────────────────────

  Widget _details(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final d = _draft!;
    final c = d.config ?? const GuidedConfig();
    final f = d.format ?? const GuidedFormat();
    final paragraphs = d.chosen.length;
    final refs = sourcesForWriting(c).length;
    _Tile tile(IconData icon, String label, String value, {bool wide = false}) => _Tile(icon: icon, label: label, value: value, wide: wide);
    final main = [
      tile(Icons.description_outlined, 'Essay title', _or(f.finalEssayTitle, _or(d.analysis?.essayTopic ?? '', 'Untitled')), wide: true),
      tile(Icons.format_quote_rounded, 'Citation format', c.citationStyle),
      tile(Icons.record_voice_over_outlined, 'Writing tone', c.tone),
      tile(Icons.title_rounded, 'Word count', ggThousands(c.wordCount)),
      tile(Icons.view_headline_rounded, 'Paragraph count', '$paragraphs'),
      tile(Icons.link_rounded, 'References count', '$refs'),
      tile(Icons.person_outline_rounded, 'Author', 'Lucas'),
    ];
    final more = [
      // Lucas writes with Imperfect Mode only from a writing sample's
      // profile, which this app doesn't take yet.
      tile(Icons.gesture_rounded, 'Imperfect mode', 'Disabled'),
      tile(Icons.format_list_bulleted_rounded, 'Outlines used', '$paragraphs'),
      tile(Icons.account_balance_outlined, 'Institution', _or(f.institutionName, '-')),
      tile(Icons.school_outlined, 'Instructor', _or(f.instructorName, '-')),
      tile(Icons.calendar_today_outlined, 'Date', _or(f.essayDate, '-')),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 12, 4, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Essay details', style: theme.textTheme.headlineSmall),
              const SizedBox(height: 2),
              Text('An overview of your academic paper', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ),
        ),
        _TileGrid(tiles: main),
        AnimatedSize(
          duration: ggSizeMotion(context, const Duration(milliseconds: 320)),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _moreDetails ? Padding(padding: const EdgeInsets.only(top: 8), child: _TileGrid(tiles: more)) : const SizedBox(width: double.infinity),
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerLeft,
          child: GgPill(
            icon: _moreDetails ? Icons.expand_less_rounded : Icons.expand_more_rounded,
            label: _moreDetails ? 'Fewer details' : '${more.length} more details',
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _moreDetails = !_moreDetails);
            },
          ),
        ),
      ],
    );
  }

  // ── Rubric ─────────────────────────────────────────────────────────────

  Widget _rubric(BuildContext context) {
    final d = _draft!;
    if (d.rubric.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final grade = d.grade;
    final Widget child;
    if (_grading) {
      child = Container(
        key: const ValueKey('grading'),
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(26)),
        child: Row(
          children: [
            const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2.4)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Grading your essay…', style: theme.textTheme.titleSmall),
                  Text('Evaluating against rubric criteria', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ],
        ),
      );
    } else if (grade != null) {
      child = _GradePanel(key: const ValueKey('grade'), grade: grade);
    } else if (_gradeFailed) {
      child = Row(
        key: const ValueKey('failed'),
        children: [
          Expanded(child: GgNotice(text: "Your essay couldn't be graded just now.")),
          GgPill(icon: Icons.refresh_rounded, label: 'Grade again', tonal: true, onTap: _gradeOnce),
        ],
      );
    } else {
      child = const SizedBox.shrink(key: ValueKey('none'));
    }
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: AnimatedSwitcher(duration: ggMotion(context, const Duration(milliseconds: 320)), child: child),
    );
  }

  // ── Essay ──────────────────────────────────────────────────────────────

  Widget _essay(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = _draft!.config ?? const GuidedConfig();
    final words = c.specifyKeywords ? keywordList(c.keywords) : const <String>[];
    final body = theme.textTheme.bodyLarge?.copyWith(height: 1.8);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GgSection(
          title: 'Essay content',
          trailing: _EditPill(editing: _editing, onTap: _toggleEdit),
        ),
        AnimatedContainer(
          duration: ggMotion(context, const Duration(milliseconds: 240)),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: scheme.surfaceContainerLow,
            borderRadius: BorderRadius.circular(26),
            border: Border.all(color: _editing ? const Color(0xFF22C55E).withValues(alpha: .5) : Colors.transparent, width: 1.4),
          ),
          child: AnimatedSwitcher(
            duration: ggMotion(context, const Duration(milliseconds: 220)),
            child: _editing
                ? TextField(
                    key: const ValueKey('edit'),
                    controller: _text,
                    maxLines: null,
                    minLines: 12,
                    style: body,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration.collapsed(hintText: 'Your essay'),
                  )
                : AnimatedBuilder(
                    key: const ValueKey('read'),
                    animation: _glow,
                    builder: (_, _) => SelectableText.rich(
                      TextSpan(children: _highlight(_text.text, words, _glow.value)),
                      style: body,
                    ),
                  ),
          ),
        ),
      ],
    );
  }

  /// The web's keyword highlighter: each keyword in yellow, glowing.
  List<InlineSpan> _highlight(String text, List<String> keywords, double t) {
    if (text.isEmpty) return const [TextSpan(text: 'No content generated.')];
    if (keywords.isEmpty) return [TextSpan(text: text)];
    final pattern = RegExp(keywords.map(RegExp.escape).join('|'), caseSensitive: false);
    final glow = TextStyle(
      color: const Color(0xFFFDE047),
      fontWeight: FontWeight.w700,
      fontVariations: const [FontVariation('wght', 700)],
      shadows: [
        Shadow(color: const Color(0xFFFDE047).withValues(alpha: .5 + .3 * t), blurRadius: 4 + 6 * t),
        Shadow(color: const Color(0xFFFDE047).withValues(alpha: .3 + .2 * t), blurRadius: 12 + 8 * t),
      ],
    );
    final spans = <InlineSpan>[];
    var at = 0;
    for (final m in pattern.allMatches(text)) {
      if (m.start > at) spans.add(TextSpan(text: text.substring(at, m.start)));
      spans.add(TextSpan(text: m[0], style: glow));
      at = m.end;
    }
    if (at < text.length) spans.add(TextSpan(text: text.substring(at)));
    return spans;
  }

  // ── References ─────────────────────────────────────────────────────────

  Widget _references(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final d = _draft!;
    final bib = d.essay?.bibliography.trim() ?? '';
    final sources = sourcesForWriting(d.config ?? const GuidedConfig());
    final cached = _or(d.format?.essayDate ?? '', 'Today');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GgSection(title: 'References'),
        if (bib.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(22)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Formatted bibliography', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.only(left: 12),
                  decoration: BoxDecoration(border: Border(left: BorderSide(color: GgTokens.red.withValues(alpha: .6), width: 2))),
                  child: SelectableText(bib, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
                ),
              ],
            ),
          ),
        for (final (i, s) in sources.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: _ReferenceCard(index: i + 1, source: s, cached: cached),
          ),
        if (sources.isEmpty)
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(22)),
            child: Text(
              'No references attached to this essay.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
      ],
    );
  }

  Widget _bottom(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)))),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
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
                  label: 'Continue to Humanizer',
                  icon: Icons.arrow_forward_rounded,
                  muted: _draft?.essay == null,
                  onPressed: _draft?.essay == null ? () => HapticFeedback.heavyImpact() : _continue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

String _or(String v, String fallback) => v.trim().isEmpty ? fallback : v.trim();

class _Tile extends StatelessWidget {
  const _Tile({required this.icon, required this.label, required this.value, this.wide = false});
  final IconData icon;
  final String label, value;
  final bool wide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      container: true,
      label: '$label: $value',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 11),
        decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(18)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 15, color: scheme.onSurfaceVariant),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(value, maxLines: wide ? 2 : 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
          ],
        ),
      ),
    );
  }
}

/// Two columns; a wide tile takes a row of its own.
class _TileGrid extends StatelessWidget {
  const _TileGrid({required this.tiles});
  final List<_Tile> tiles;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    final pending = <_Tile>[];
    void flush() {
      if (pending.isEmpty) return;
      rows.add(Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: pending[0]),
          const SizedBox(width: 8),
          Expanded(child: pending.length > 1 ? pending[1] : const SizedBox.shrink()),
        ],
      ));
      pending.clear();
    }

    for (final t in tiles) {
      if (t.wide) {
        flush();
        rows.add(t);
      } else {
        pending.add(t);
        if (pending.length == 2) flush();
      }
    }
    flush();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (i, r) in rows.indexed) Padding(padding: EdgeInsets.only(top: i == 0 ? 0 : 8), child: r),
      ],
    );
  }
}

class _EditPill extends StatelessWidget {
  const _EditPill({required this.editing, required this.onTap});
  final bool editing;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bg = editing ? const Color(0xFF22C55E).withValues(alpha: .2) : const Color(0xFFEAB308);
    final fg = editing ? const Color(0xFF4ADE80) : const Color(0xFF1C1400);
    final label = editing ? 'Save changes' : 'Edit text';
    return Semantics(
      container: true,
      button: true,
      label: label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 220)),
        height: 36,
        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(99),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(editing ? Icons.check_rounded : Icons.edit_outlined, size: 17, color: fg),
                  const SizedBox(width: 6),
                  Text(label, style: theme.textTheme.labelLarge?.copyWith(color: fg)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The web's rubric panel: the overall score counted up, each criterion's
/// bar filling in.
class _GradePanel extends StatelessWidget {
  const _GradePanel({super.key, required this.grade});
  final RubricGrade grade;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pct = grade.overallPercentage;
    final color = scoreColor(pct);
    final slow = ggMotion(context, const Duration(milliseconds: 1000));
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(color: scheme.surfaceContainerLowest, borderRadius: BorderRadius.circular(26)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(height: 3, color: color),
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(Icons.fact_check_outlined, size: 15, color: scheme.onSurfaceVariant),
                          const SizedBox(width: 6),
                          Text('Rubric evaluation', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(grade.summary, style: theme.textTheme.bodyMedium?.copyWith(height: 1.6)),
                      const SizedBox(height: 6),
                      Text(
                        '${grade.criteria.length} criteria · Auto-graded',
                        style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    TweenAnimationBuilder<int>(
                      tween: IntTween(begin: 0, end: pct),
                      duration: slow,
                      curve: Curves.easeOutCubic,
                      builder: (_, v, _) => Text.rich(
                        TextSpan(children: [
                          TextSpan(text: '$v'),
                          TextSpan(text: '%', style: theme.textTheme.titleLarge?.copyWith(color: color)),
                        ]),
                        style: theme.textTheme.displaySmall?.copyWith(color: color, height: 1),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 2),
                      decoration: BoxDecoration(color: color.withValues(alpha: .12), borderRadius: BorderRadius.circular(8)),
                      child: Text(letterGrade(pct), style: theme.textTheme.labelLarge?.copyWith(color: color)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          for (final (i, c) in grade.criteria.indexed) _CriterionRow(index: i, criterion: c, duration: slow),
          const SizedBox(height: 6),
        ],
      ),
    );
  }
}

class _CriterionRow extends StatelessWidget {
  const _CriterionRow({required this.index, required this.criterion, required this.duration});
  final int index;
  final CriterionGrade criterion;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final pct = criterion.percent;
    final color = scoreColor(pct);
    String n(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .35)))),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 22,
                child: Text((index + 1).toString().padLeft(2, '0'), style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline)),
              ),
              Expanded(child: Text(criterion.name, style: theme.textTheme.titleSmall)),
              const SizedBox(width: 8),
              SizedBox(
                width: 56,
                height: 4,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: Stack(
                    children: [
                      Positioned.fill(child: ColoredBox(color: scheme.surfaceContainerHighest)),
                      TweenAnimationBuilder<double>(
                        tween: Tween(begin: 0, end: (pct / 100).clamp(0, 1)),
                        duration: duration,
                        curve: const Cubic(.4, 0, .2, 1),
                        builder: (_, v, _) => FractionallySizedBox(widthFactor: v, child: ColoredBox(color: color)),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(color: color.withValues(alpha: .1), borderRadius: BorderRadius.circular(6)),
                child: Text('${n(criterion.score)}/${n(criterion.max)}', style: theme.textTheme.labelMedium?.copyWith(color: color)),
              ),
            ],
          ),
          if (criterion.feedback.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(left: 22, top: 6),
              child: Text(
                criterion.feedback,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant, fontStyle: FontStyle.italic, height: 1.5),
              ),
            ),
        ],
      ),
    );
  }
}

class _ReferenceCard extends StatelessWidget {
  const _ReferenceCard({required this.index, required this.source, required this.cached});
  final int index;
  final GuidedSource source;
  final String cached;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = source;
    final field = s.kind == 'fieldwork' ? s.fieldworkMeta : null;
    final title = s.title ?? (field?['title'] as String?) ?? 'Unknown Document';
    final hasLink = s.url.startsWith('http');
    return Material(
      color: scheme.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(20),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          HapticFeedback.selectionClick();
          showSourceDetails(context, s);
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('[$index]', style: theme.textTheme.titleSmall?.copyWith(color: scheme.outline)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 2),
                    Text(
                      field != null ? 'Fieldwork · ${fieldworkTypeOf(field['researchType'] as String?).label}' : 'Authors: ${s.author ?? 'Unknown'}',
                      style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                    if (s.publisher != null) Text(s.publisher!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    if (hasLink)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Semantics(
                          link: true,
                          label: 'Open ${s.url}',
                          excludeSemantics: true,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(6),
                            onTap: () {
                              HapticFeedback.selectionClick();
                              openSourceLink(context, s.url);
                            },
                            child: Row(
                              children: [
                                const Icon(Icons.open_in_new_rounded, size: 14, color: GgTokens.red),
                                const SizedBox(width: 4),
                                Expanded(
                                  child: Text(
                                    s.url,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelMedium?.copyWith(color: GgTokens.red),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    const SizedBox(height: 6),
                    Text('Cached: $cached', style: theme.textTheme.labelSmall?.copyWith(color: scheme.outline)),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
