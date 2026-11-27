import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'draft_store.dart';
import 'generation_models.dart';
import 'generation_page.dart';
import 'host.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

const formatMonths = [
  'January', 'February', 'March', 'April', 'May', 'June', //
  'July', 'August', 'September', 'October', 'November', 'December',
];

/// The web's `parseEssayDate`: "November 22 2026" (or anything Date can
/// read) into month, day and year, today when there's nothing.
({String month, String day, String year}) parseEssayDate(String? source, {DateTime? now}) {
  final today = now ?? DateTime.now();
  final fallback = (month: formatMonths[today.month - 1], day: '${today.day}', year: '${today.year}');
  final value = source?.trim() ?? '';
  if (value.isEmpty) return fallback;
  final iso = DateTime.tryParse(value);
  if (iso != null) return (month: formatMonths[iso.month - 1], day: '${iso.day}', year: '${iso.year}');
  final tokens = value.replaceAll(',', ' ').split(RegExp(r'\s+')).where((t) => t.isNotEmpty).toList();
  if (tokens.length >= 3) {
    String digits(String t) => t.replaceAll(RegExp(r'[^\d]'), '');
    final d = digits(tokens[1]), y = digits(tokens[2]);
    return (month: tokens[0], day: d.isEmpty ? fallback.day : d, year: y.isEmpty ? fallback.year : y);
  }
  return fallback;
}

/// Days in [month] (a name) of [year]; 31 when either can't be read.
int daysInMonth(String month, String year) {
  final m = formatMonths.indexWhere((n) => n.toLowerCase() == month.trim().toLowerCase());
  final y = int.tryParse(year);
  if (m < 0 || y == null) return 31;
  return DateTime(y, m + 2, 0).day;
}

/// The edition the web names next to the style.
String formatEdition(String style) => switch (style) {
      'APA' => 'APA 7th edition',
      'MLA' => 'MLA 9th edition',
      'None' => 'No citation style',
      _ => style,
    };

/// Step 4: Format, the web's title page details: title, names, course,
/// APA's institution, MLA's subject code, and the submission date.
class GuidedFormatPage extends ConsumerStatefulWidget {
  const GuidedFormatPage({super.key, this.today, this.resume = false});

  /// Opened from Continue: go on to Generation when the draft is already there.
  final bool resume;

  /// For tests; the real today otherwise.
  final DateTime? today;

  @override
  ConsumerState<GuidedFormatPage> createState() => _GuidedFormatPageState();
}

class _GuidedFormatPageState extends ConsumerState<GuidedFormatPage> with SingleTickerProviderStateMixin {
  GuidedDraft? _draft;
  bool _loaded = false;
  bool _saving = false;
  String? _notice;

  final _title = TextEditingController();
  final _student = TextEditingController();
  final _instructor = TextEditingController();
  final _institution = TextEditingController();
  final _course = TextEditingController();
  final _subject = TextEditingController();
  String _month = '', _day = '', _year = '';

  /// Shown after a Continue that was missing something; cleared on edit.
  final _errors = <String, String>{};
  final _keys = {for (final k in ['title', 'student', 'course']) k: GlobalKey()};

  late final _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 900));

  DateTime get _now => widget.today ?? DateTime.now();
  String get _style => _draft?.config?.citationStyle ?? 'APA';
  int? get _words => _draft?.config?.wordCount;

  @override
  void initState() {
    super.initState();
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted) return;
      final f = d?.format ?? const GuidedFormat();
      final account = ref.read(guidedHostProvider).account.value;
      _title.text = f.finalEssayTitle.isNotEmpty ? f.finalEssayTitle : (d?.analysis?.essayTopic.trim() ?? '');
      _student.text = f.studentName.isNotEmpty ? f.studentName : (account?.name.trim() ?? '');
      _instructor.text = f.instructorName;
      _institution.text = f.institutionName;
      _course.text = f.courseInfo;
      _subject.text = f.subjectCode;
      final date = parseEssayDate(f.essayDate, now: _now);
      setState(() {
        _draft = d;
        _month = date.month;
        _day = date.day;
        _year = date.year;
        _loaded = true;
      });
      if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
        _intro.value = 1;
      } else {
        _intro.forward();
      }
      if (widget.resume && (d?.step.index ?? 0) >= GuidedStep.generation.index) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _toGeneration();
        });
      }
    });
  }

  Future<void> _toGeneration() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 520),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => GuidedGenerationPage(resume: widget.resume),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: ScaleTransition(scale: Tween(begin: .96, end: 1.0).animate(t), child: child),
          );
        },
      ),
    );
    // Back from step 5: its saves stay; reload so they aren't overwritten.
    final d = await ref.read(draftStoreProvider).load();
    if (mounted && d != null) {
      setState(() => _draft = d);
    }
  }

  @override
  void dispose() {
    _intro.dispose();
    for (final c in [_title, _student, _instructor, _institution, _course, _subject]) {
      c.dispose();
    }
    super.dispose();
  }

  GuidedFormat get _format => GuidedFormat(
        finalEssayTitle: _title.text.trim(),
        studentName: _student.text.trim(),
        instructorName: _instructor.text.trim(),
        institutionName: _institution.text.trim(),
        courseInfo: _course.text.trim(),
        subjectCode: _subject.text.trim(),
        essayDate: '${_month.trim().isEmpty ? parseEssayDate(null, now: _now).month : _month.trim()} $_day $_year',
      );

  /// Every edit is kept, like the steps before.
  void _persist({String? field}) {
    setState(() {
      if (field != null) _errors.remove(field);
      _notice = null;
    });
    final d = _draft;
    if (d == null) return;
    _draft = d.copyWith(format: _format);
    ref.read(draftStoreProvider).save(_draft!);
  }

  // ── Date ───────────────────────────────────────────────────────────────

  void _setDate({String? month, String? day, String? year}) {
    _month = month ?? _month;
    _year = year ?? _year;
    _day = day ?? _day;
    // February 30th isn't a day: keep it inside the month.
    final max = daysInMonth(_month, _year);
    final d = int.tryParse(_day);
    if (d != null && d > max) _day = '$max';
    if (d != null && d < 1) _day = '1';
    _persist();
  }

  void _useToday() {
    HapticFeedback.lightImpact();
    final t = parseEssayDate(null, now: _now);
    _setDate(month: t.month, day: t.day, year: t.year);
  }

  Future<void> _pick(String which) async {
    HapticFeedback.selectionClick();
    final thisYear = _now.year;
    final (title, options, current, columns, typeHint, maxLength) = switch (which) {
      'Month' => ('Month', formatMonths, _month, 3, null, 0),
      'Day' => ('Day', [for (var i = 1; i <= daysInMonth(_month, _year); i++) '$i'], _day, 7, 'Type a day', 2),
      _ => ('Year', [for (var i = 0; i < 12; i++) '${thisYear - 4 + i}'], _year, 4, 'Type a year', 4),
    };
    final picked = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => Theme(
        // The page's theme lives below this State's context.
        data: ggTheme(Theme.of(context).brightness),
        child: _PickSheet(title: title, options: options, current: current, columns: columns, typeHint: typeHint, maxLength: maxLength),
      ),
    );
    if (picked == null || !mounted) return;
    HapticFeedback.selectionClick();
    switch (which) {
      case 'Month':
        _setDate(month: picked);
      case 'Day':
        _setDate(day: picked);
      default:
        _setDate(year: picked);
    }
  }

  // ── Continue ───────────────────────────────────────────────────────────

  Future<void> _continue() async {
    if (_saving || _draft == null) return;
    final missing = <String, String>{
      if (_title.text.trim().isEmpty) 'title': 'Add your essay title',
      if (_student.text.trim().isEmpty) 'student': 'Add your name',
      if (_course.text.trim().isEmpty) 'course': 'Add your course to continue',
    };
    if (missing.isNotEmpty) {
      HapticFeedback.heavyImpact();
      setState(() {
        _errors
          ..clear()
          ..addAll(missing);
        _notice = 'A few details are missing for the title page.';
      });
      final first = _keys[missing.keys.first]?.currentContext;
      if (first != null) {
        await Scrollable.ensureVisible(first, duration: ggMotion(context, const Duration(milliseconds: 380)), curve: Curves.easeOutCubic, alignment: .2);
      }
      return;
    }
    setState(() => _saving = true);
    final d = _draft!.copyWith(
      format: _format,
      step: _draft!.step.index > GuidedStep.generation.index ? _draft!.step : GuidedStep.generation,
    );
    await ref.read(draftStoreProvider).save(d);
    if (!mounted) return;
    HapticFeedback.mediumImpact();
    setState(() {
      _draft = d;
      _saving = false;
      _notice = null;
    });
    await _toGeneration();
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return Theme(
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
                  GgTopBar(account: account, hasMenu: host.menu != null, title: 'Format', step: 4),
                  Expanded(
                    child: !_loaded
                        ? const Center(child: CircularProgressIndicator())
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                            children: _staggered(_fields(context)),
                          ),
                  ),
                  _bottom(context, account),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  /// Each block rises in a beat after the one above it.
  List<Widget> _staggered(List<Widget> children) => [
        for (final (i, child) in children.indexed)
          AnimatedBuilder(
            animation: _intro,
            child: child,
            builder: (_, child) {
              final start = math.min(i * .07, .6);
              final t = Curves.easeOutCubic.transform(((_intro.value - start) / .4).clamp(0.0, 1.0));
              return Opacity(opacity: t, child: Transform.translate(offset: Offset(0, 16 * (1 - t)), child: child));
            },
          ),
      ];

  List<Widget> _fields(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = _style;
    final words = _words;
    return [
      Padding(
        padding: const EdgeInsets.fromLTRB(4, 12, 4, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Format your essay', style: theme.textTheme.headlineSmall),
            const SizedBox(height: 4),
            Text('Set up the details for your title page and header', style: theme.textTheme.bodyLarge?.copyWith(color: GgTokens.red)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                GgTag(icon: Icons.format_quote_rounded, label: formatEdition(style)),
                if (words != null) GgTag(icon: Icons.short_text_rounded, label: '${ggThousands(words)} words'),
              ],
            ),
          ],
        ),
      ),
      GgSection(
        title: style == 'None' ? 'Title page information' : '$style format information',
        caption: style == 'None' ? 'These go on your title page.' : 'These details are needed for proper $style formatting.',
      ),
      _field('title', _title, 'Essay title', 'Your essay title', Icons.title_rounded, required: true),
      _field('student', _student, 'Student name', 'Your full name', Icons.person_outline_rounded, required: true),
      _field('instructor', _instructor, 'Instructor name', "Your instructor's name", Icons.groups_outlined),
      if (style == 'APA') _field('institution', _institution, 'Institution', 'Your institution name', Icons.account_balance_outlined),
      _field('course', _course, 'Course information', 'Course name and number', Icons.menu_book_outlined, required: true),
      if (style == 'MLA') _field('subject', _subject, 'Subject code', 'ENG101', Icons.code_rounded),
      _dateCard(context, scheme),
    ];
  }

  Widget _field(String key, TextEditingController c, String label, String hint, IconData icon, {bool required = false}) => Padding(
        key: _keys[key],
        padding: const EdgeInsets.only(bottom: 14),
        child: GgField(
          controller: c,
          label: required ? '$label *' : label,
          hint: hint,
          prefixIcon: icon,
          error: _errors[key],
          textInputAction: TextInputAction.next,
          onChanged: (_) => _persist(field: key),
        ),
      );

  Widget _dateCard(BuildContext context, ColorScheme scheme) {
    final theme = Theme.of(context);
    final preview = '${_month.isEmpty ? 'Month' : _month} ${_day.isEmpty ? 'DD' : _day}, ${_year.isEmpty ? 'YYYY' : _year}';
    final today = parseEssayDate(null, now: _now);
    final isToday = today.month == _month && today.day == _day && today.year == _year;
    Widget picker(String which, String value, int flex) => Expanded(
          flex: flex,
          child: Semantics(
            button: true,
            label: '$which, $value',
            excludeSemantics: true,
            child: Material(
              color: scheme.surfaceContainerHigh,
              shape: const StadiumBorder(),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => _pick(which),
                child: SizedBox(
                  height: 44,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14, right: 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: AnimatedSwitcher(
                            duration: ggMotion(context, const Duration(milliseconds: 220)),
                            transitionBuilder: (child, a) => FadeTransition(
                              opacity: a,
                              child: SlideTransition(position: Tween(begin: const Offset(0, .3), end: Offset.zero).animate(a), child: child),
                            ),
                            layoutBuilder: (current, previous) => Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                            child: Text(value, key: ValueKey(value), maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge),
                          ),
                        ),
                        Icon(Icons.expand_more_rounded, size: 20, color: scheme.onSurfaceVariant),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
    return Container(
      margin: const EdgeInsets.only(top: 4),
      padding: const EdgeInsets.fromLTRB(16, 14, 14, 16),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(28)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.calendar_month_outlined, color: scheme.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Submission date', style: theme.textTheme.titleSmall),
                    Text('Pick or type the month, day, and year.', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                  ],
                ),
              ),
              AnimatedOpacity(
                opacity: isToday ? .5 : 1,
                duration: ggMotion(context, const Duration(milliseconds: 200)),
                child: GgPill(icon: Icons.today_rounded, label: 'Use today', tonal: true, selected: isToday, onTap: _useToday),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              picker('Month', _month.isEmpty ? 'Month' : _month, 14),
              const SizedBox(width: 8),
              picker('Day', _day.isEmpty ? 'DD' : _day, 8),
              const SizedBox(width: 8),
              picker('Year', _year.isEmpty ? 'YYYY' : _year, 10),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Text('Shows as ', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              AnimatedSwitcher(
                duration: ggMotion(context, const Duration(milliseconds: 220)),
                child: Text(preview, key: ValueKey(preview), style: theme.textTheme.labelMedium),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _bottom(BuildContext context, GuidedAccount? account) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = _words;
    final have = account?.credits;
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)))),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 220)),
            curve: Curves.easeOutCubic,
            child: _notice != null
                ? Padding(padding: const EdgeInsets.only(bottom: 8), child: GgNotice(text: _notice!))
                : const SizedBox(width: double.infinity),
          ),
          if (words != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Costs ~${ggThousands(octoCharge(wordsGenerated: words))} OctoCredits'
                '${have == null ? '' : ' · ${ggThousands(have)} in your balance'}',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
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
              const SizedBox(width: 10),
              Expanded(
                child: GgPrimaryButton(
                  label: 'Generate essay',
                  icon: Icons.auto_awesome_rounded,
                  busy: _saving,
                  onPressed: _continue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// A grid of choices in a sheet; day and year can also be typed.
class _PickSheet extends StatefulWidget {
  const _PickSheet({
    required this.title,
    required this.options,
    required this.current,
    required this.columns,
    required this.typeHint,
    required this.maxLength,
  });

  final String title;
  final List<String> options;
  final String current;
  final int columns;
  final String? typeHint;
  final int maxLength;

  @override
  State<_PickSheet> createState() => _PickSheetState();
}

class _PickSheetState extends State<_PickSheet> {
  final _typed = TextEditingController();

  @override
  void dispose() {
    _typed.dispose();
    super.dispose();
  }

  void _submitTyped() {
    final v = _typed.text.replaceAll(RegExp(r'[^\d]'), '');
    if (v.isEmpty) return;
    Navigator.pop(context, v);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(widget.title, style: theme.textTheme.titleLarge),
            const SizedBox(height: 14),
            if (widget.typeHint != null) ...[
              GgField(
                controller: _typed,
                label: widget.typeHint!,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _submitTyped(),
                suffix: IconButton(tooltip: 'Use it', onPressed: _submitTyped, icon: const Icon(Icons.check_rounded)),
              ),
              const SizedBox(height: 14),
            ],
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: widget.columns,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: widget.columns >= 7 ? 1 : (widget.columns == 3 ? 2.6 : 2.2),
              children: [
                for (final o in widget.options)
                  _Choice(
                    label: o,
                    selected: o.toLowerCase() == widget.current.trim().toLowerCase(),
                    onTap: () => Navigator.pop(context, o),
                    scheme: scheme,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({required this.label, required this.selected, required this.onTap, required this.scheme});
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final fg = selected ? Colors.white : scheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 200)),
        decoration: BoxDecoration(color: selected ? GgTokens.red : scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(99)),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(99),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Center(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: fg)),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
