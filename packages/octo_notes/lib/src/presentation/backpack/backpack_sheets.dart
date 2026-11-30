part of 'backpack_page.dart';

/// An M3 bottom sheet in the app's theme, with the handle and room for the keyboard.
Future<T?> _sheet<T>(BuildContext context, Widget Function(BuildContext) build) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetContext) => OctoNotesTheme.wrap(
      context: context,
      child: Builder(
        builder: (c) => Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(c).bottom),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: build(c),
          ),
        ),
      ),
    ),
  );
}

Widget _sheetTitle(BuildContext context, String t) => Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Text(t, style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
    );

/// Cancel and the filled action, side by side.
Widget _sheetActions(BuildContext context, {required String label, required VoidCallback? onPressed, bool busy = false}) {
  return Padding(
    padding: const EdgeInsets.only(top: 18),
    child: Row(
      children: [
        Expanded(
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _MorphPill(onPressed: busy ? null : onPressed, label: busy ? 'Saving…' : label, expand: true),
        ),
      ],
    ),
  );
}

String? _clean(String v) => v.trim().isEmpty ? null : v.trim();

// ── Subject ──────────────────────────────────────────────────────────────────

/// New subject: name, instructor (optional), and its class time if the student
/// wants it on the timetable. True when one was made.
Future<bool?> showSubjectSheet(BuildContext context) => _sheet<bool>(context, (_) => const _SubjectForm());

class _SubjectForm extends ConsumerStatefulWidget {
  const _SubjectForm();

  @override
  ConsumerState<_SubjectForm> createState() => _SubjectFormState();
}

class _SubjectFormState extends ConsumerState<_SubjectForm> {
  final _name = TextEditingController();
  final _teacher = TextEditingController();
  bool _withClass = false;
  final _class = _ClassDraft();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _teacher.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _clean(_name.text);
    if (name == null) {
      setState(() => _error = 'Give the subject a name');
      return;
    }
    final classError = _withClass ? _class.problem : null;
    if (classError != null) {
      setState(() => _error = classError);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await ref.read(octoNotesApiProvider)!.createSubject(
            name,
            instructor: _clean(_teacher.text),
            classTime: _withClass ? _class.json : null,
          );
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _problem(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sheetTitle(context, 'New subject'),
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Subject name', hintText: 'Mathematics'),
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _teacher,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(labelText: 'Instructor (optional)', hintText: 'Mr. Smith'),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Add class time'),
          subtitle: const Text('Puts it on your time table'),
          value: _withClass,
          onChanged: (v) => setState(() {
            _withClass = v;
            _error = null;
          }),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 380),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _withClass ? _ClassFields(draft: _class, onChanged: () => setState(() => _error = null)) : const SizedBox(width: double.infinity),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ),
        _sheetActions(context, label: 'Save', onPressed: _save, busy: _busy),
      ],
    );
  }
}

/// A weekly class being filled in.
class _ClassDraft {
  final days = <int>{};
  TimeOfDay? start;
  TimeOfDay? end;

  int? get _s => start == null ? null : start!.hour * 60 + start!.minute;
  int? get _e => end == null ? null : end!.hour * 60 + end!.minute;

  String? get problem {
    if (days.isEmpty) return 'Pick the days of the class';
    if (_s == null || _e == null) return 'Set when the class starts and ends';
    if (_e! <= _s!) return 'The class has to end after it starts';
    return null;
  }

  Map<String, dynamic> get json => {'days': (days.toList()..sort()), 'startMin': _s, 'endMin': _e};
}

class _ClassFields extends StatelessWidget {
  const _ClassFields({required this.draft, required this.onChanged});
  final _ClassDraft draft;
  final VoidCallback onChanged;

  Future<void> _pick(BuildContext context, bool start) async {
    final t = await showTimePicker(
      context: context,
      initialTime: (start ? draft.start : draft.end) ?? TimeOfDay(hour: start ? 9 : 10, minute: 0),
    );
    if (t == null) return;
    if (start) {
      draft.start = t;
    } else {
      draft.end = t;
    }
    onChanged();
  }

  @override
  Widget build(BuildContext context) {
    String show(TimeOfDay? t) => t == null ? 'Set' : clockOf(t.hour * 60 + t.minute);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (var d = 1; d <= 7; d++)
              FilterChip(
                label: Text(_days[d - 1]),
                selected: draft.days.contains(d),
                showCheckmark: false,
                onSelected: (on) {
                  on ? draft.days.add(d) : draft.days.remove(d);
                  onChanged();
                },
              ),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(context, true),
                icon: const Icon(Icons.schedule_rounded, size: 18),
                label: Text('Starts · ${show(draft.start)}'),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _pick(context, false),
                icon: const Icon(Icons.schedule_rounded, size: 18),
                label: Text('Ends · ${show(draft.end)}'),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

// ── Timetable ────────────────────────────────────────────────────────────────

/// The whole week's classes, by day, with + Class time. True when it changed.
Future<bool?> showTimetableSheet(BuildContext context, BackpackHome home) =>
    _sheet<bool>(context, (_) => _Timetable(home: home));

class _Timetable extends ConsumerStatefulWidget {
  const _Timetable({required this.home});
  final BackpackHome home;

  @override
  ConsumerState<_Timetable> createState() => _TimetableState();
}

class _TimetableState extends ConsumerState<_Timetable> {
  late List<BackpackClass> _classes = [...widget.home.classes];
  bool _changed = false;
  bool _adding = false;
  String? _subject;
  final _draft = _ClassDraft();
  bool _busy = false;
  String? _error;

  Future<void> _add() async {
    final problem = _subject == null ? 'Pick a subject' : _draft.problem;
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() => _busy = true);
    try {
      final j = _draft.json;
      final made = await ref.read(octoNotesApiProvider)!.createClass(
            _subject!,
            (j['days'] as List).cast<int>(),
            j['startMin'] as int,
            j['endMin'] as int,
          );
      setState(() {
        _classes = [..._classes, BackpackClass.fromJson(made)];
        _changed = true;
        _adding = false;
        _busy = false;
        _error = null;
        _draft.days.clear();
        _draft.start = _draft.end = null;
      });
    } on Object catch (e) {
      setState(() {
        _busy = false;
        _error = _problem(e);
      });
    }
  }

  Future<void> _remove(BackpackClass c) async {
    try {
      await ref.read(octoNotesApiProvider)!.deleteClass(c.id);
      setState(() {
        _classes = [..._classes.where((x) => x.id != c.id)];
        _changed = true;
      });
    } on Object catch (e) {
      if (mounted) _say(context, _problem(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_changed);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetTitle(context, 'Time Table'),
          if (_classes.isEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text('No classes yet. Add the times your subjects meet.',
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ),
          for (var d = 1; d <= 7; d++)
            if (_classes.any((c) => c.days.contains(d))) ...[
              Padding(
                padding: const EdgeInsets.only(top: 8, bottom: 4),
                child: Text(_days[d - 1], style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
              ),
              for (final c in (_classes.where((c) => c.days.contains(d)).toList()..sort((a, b) => a.startMin.compareTo(b.startMin))))
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(radius: 6, backgroundColor: widget.home.subject(c.subjectId)?.color ?? _red),
                  title: Text(widget.home.subject(c.subjectId)?.name ?? 'Class'),
                  subtitle: Text('${clockOf(c.startMin)} – ${clockOf(c.endMin)}'),
                  trailing: IconButton(
                    tooltip: 'Remove this class time',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => _remove(c),
                  ),
                ),
            ],
          const SizedBox(height: 8),
          AnimatedSize(
            duration: const Duration(milliseconds: 380),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: !_adding
                ? Align(
                    alignment: Alignment.centerLeft,
                    child: _MorphPill(onPressed: () => setState(() => _adding = true), icon: Icons.add_rounded, label: 'Class time', tonal: true),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text('Subject', style: theme.textTheme.labelLarge),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final s in widget.home.subjects)
                            ChoiceChip(
                              label: Text(s.name),
                              selected: _subject == s.id,
                              onSelected: (_) => setState(() {
                                _subject = s.id;
                                _error = null;
                              }),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      _ClassFields(draft: _draft, onChanged: () => setState(() => _error = null)),
                      if (_error != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.error)),
                        ),
                      _sheetActions(context, label: 'Add', onPressed: _add, busy: _busy),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

// ── Assignments ──────────────────────────────────────────────────────────────

/// New assignment: subject, what to do, and when it's due. True when made.
Future<bool?> showAssignmentSheet(BuildContext context, BackpackHome home, {DateTime? day}) =>
    _sheet<bool>(context, (_) => _AssignmentForm(home: home, day: day));

class _AssignmentForm extends ConsumerStatefulWidget {
  const _AssignmentForm({required this.home, this.day});
  final BackpackHome home;
  final DateTime? day;

  @override
  ConsumerState<_AssignmentForm> createState() => _AssignmentFormState();
}

class _AssignmentFormState extends ConsumerState<_AssignmentForm> {
  final _what = TextEditingController();
  String? _subject;
  late DateTime _date = widget.day ?? DateTime.now();
  TimeOfDay _time = const TimeOfDay(hour: 23, minute: 59);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _what.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final what = _clean(_what.text);
    final problem = _subject == null ? 'Pick a subject' : (what == null ? 'Say what the assignment is' : null);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() => _busy = true);
    try {
      final due = DateTime(_date.year, _date.month, _date.day, _time.hour, _time.minute);
      await ref.read(octoNotesApiProvider)!.createAssignment(_subject!, what!, due);
      if (mounted) Navigator.of(context).pop(true);
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _problem(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sheetTitle(context, 'New assignment'),
        Text('Subject', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final s in widget.home.subjects)
              ChoiceChip(
                label: Text(s.name),
                selected: _subject == s.id,
                onSelected: (_) => setState(() {
                  _subject = s.id;
                  _error = null;
                }),
              ),
          ],
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _what,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'What to do', hintText: 'Complete the algebra worksheet'),
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 12),
        Text('Deadline', style: theme.textTheme.labelLarge),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final now = DateTime.now();
                  final d = await showDatePicker(
                    context: context,
                    initialDate: _date,
                    firstDate: DateTime(now.year - 1),
                    lastDate: DateTime(now.year + 3),
                  );
                  if (d != null) setState(() => _date = d);
                },
                icon: const Icon(Icons.event_rounded, size: 18),
                label: Text(loc.formatMediumDate(_date)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () async {
                  final t = await showTimePicker(context: context, initialTime: _time);
                  if (t != null) setState(() => _time = t);
                },
                icon: const Icon(Icons.schedule_rounded, size: 18),
                label: Text(clockOf(_time.hour * 60 + _time.minute)),
              ),
            ),
          ],
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ),
        _sheetActions(context, label: 'Save', onPressed: _save, busy: _busy),
      ],
    );
  }
}

/// Every open assignment, soonest first; tick one off. True when it changed.
Future<bool?> showAssignmentsSheet(BuildContext context, BackpackHome home) =>
    _sheet<bool>(context, (_) => _Assignments(home: home));

class _Assignments extends ConsumerStatefulWidget {
  const _Assignments({required this.home});
  final BackpackHome home;

  @override
  ConsumerState<_Assignments> createState() => _AssignmentsState();
}

class _AssignmentsState extends ConsumerState<_Assignments> {
  final _done = <String>{};

  Future<void> _toggle(BackpackAssignment a) async {
    final done = !_done.contains(a.id);
    setState(() => done ? _done.add(a.id) : _done.remove(a.id));
    try {
      await ref.read(octoNotesApiProvider)!.setAssignmentDone(a.id, done);
    } on Object catch (e) {
      if (!mounted) return;
      setState(() => done ? _done.remove(a.id) : _done.add(a.id));
      _say(context, _problem(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final loc = MaterialLocalizations.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) Navigator.of(context).pop(_done.isNotEmpty);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetTitle(context, 'Assignments'),
          for (final a in widget.home.assignments)
            AnimatedOpacity(
              opacity: _done.contains(a.id) ? .45 : 1,
              duration: const Duration(milliseconds: 300),
              child: CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _done.contains(a.id),
                onChanged: (_) => _toggle(a),
                title: Text(a.description,
                    style: _done.contains(a.id) ? const TextStyle(decoration: TextDecoration.lineThrough) : null),
                subtitle: Text(
                  '${widget.home.subject(a.subjectId)?.name ?? 'Subject'} · '
                  '${loc.formatMediumDate(a.dueAt)}, ${clockOf(a.dueAt.hour * 60 + a.dueAt.minute)}',
                  style: theme.textTheme.bodySmall,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Chapters ─────────────────────────────────────────────────────────────────

/// A chapter's name and description: a new one, or [chapter] to rename.
/// Returns the saved chapter.
Future<BackpackChapter?> showChapterSheet(BuildContext context, String subjectId, {BackpackChapter? chapter}) =>
    _sheet<BackpackChapter>(context, (_) => _ChapterForm(subjectId: subjectId, chapter: chapter));

class _ChapterForm extends ConsumerStatefulWidget {
  const _ChapterForm({required this.subjectId, this.chapter});
  final String subjectId;
  final BackpackChapter? chapter;

  @override
  ConsumerState<_ChapterForm> createState() => _ChapterFormState();
}

class _ChapterFormState extends ConsumerState<_ChapterForm> {
  late final _name = TextEditingController(text: widget.chapter?.name);
  late final _about = TextEditingController(text: widget.chapter?.description);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _clean(_name.text);
    if (name == null) {
      setState(() => _error = 'Give the chapter a name');
      return;
    }
    setState(() => _busy = true);
    final api = ref.read(octoNotesApiProvider)!;
    try {
      final j = widget.chapter == null
          ? await api.createChapter(widget.subjectId, name, description: _clean(_about.text))
          : await api.updateChapter(widget.chapter!.id, name: name, description: _about.text.trim());
      if (mounted) Navigator.of(context).pop(BackpackChapter.fromJson(j));
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = _problem(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sheetTitle(context, widget.chapter == null ? 'New chapter' : 'Edit chapter'),
        TextField(
          controller: _name,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(labelText: 'Chapter name', hintText: 'Algebra'),
          onChanged: (_) => setState(() => _error = null),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _about,
          minLines: 2,
          maxLines: 4,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Description (optional)',
            hintText: 'Expressions, equations and functions',
          ),
        ),
        if (_error != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_error!, style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.error)),
          ),
        _sheetActions(context, label: 'Save', onPressed: _save, busy: _busy),
      ],
    );
  }
}

/// "Which chapter?": pick one for [title] (a file being added or moved).
Future<String?> showChapterPick(BuildContext context,
        {required String title, required String subtitle, required List<BackpackChapter> chapters, String? current, String action = 'Save'}) =>
    _sheet<String>(context, (_) => _ChapterPick(title: title, subtitle: subtitle, chapters: chapters, current: current, action: action));

class _ChapterPick extends StatefulWidget {
  const _ChapterPick({required this.title, required this.subtitle, required this.chapters, this.current, required this.action});
  final String title;
  final String subtitle;
  final List<BackpackChapter> chapters;
  final String? current;
  final String action;

  @override
  State<_ChapterPick> createState() => _ChapterPickState();
}

class _ChapterPickState extends State<_ChapterPick> {
  late String _picked = widget.current ?? widget.chapters.first.id;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.title, style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(widget.subtitle,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        for (final (i, c) in widget.chapters.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeOutCubic,
              decoration: BoxDecoration(
                color: c.id == _picked ? Color.alphaBlend(_red.withValues(alpha: .14), scheme.surfaceContainerLow) : Colors.transparent,
                borderRadius: BorderRadius.circular(99),
                border: Border.all(color: c.id == _picked ? _red : scheme.outlineVariant),
              ),
              child: ListTile(
                shape: const StadiumBorder(),
                leading: Icon(c.id == _picked ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                    color: c.id == _picked ? _red : scheme.onSurfaceVariant),
                title: Text('Chapter ${i + 1} · ${c.name}'),
                onTap: () => setState(() => _picked = c.id),
              ),
            ),
          ),
        _sheetActions(context, label: widget.action, onPressed: () => Navigator.of(context).pop(_picked)),
      ],
    );
  }
}

/// "Delete this?" with what goes with it. True to go ahead.
Future<bool> confirmDelete(BuildContext context, {required String title, required String body, required String action}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Theme.of(c).colorScheme.error),
          onPressed: () => Navigator.pop(c, true),
          child: Text(action),
        ),
      ],
    ),
  );
  return ok == true;
}
