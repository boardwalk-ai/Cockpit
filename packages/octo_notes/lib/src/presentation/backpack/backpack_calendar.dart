part of 'backpack_page.dart';

const _months = [
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];
const _weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];

DateTime _dateOnly(DateTime d) => DateTime(d.year, d.month, d.day);
bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Opens the calendar: the month, or straight into [day]'s hours.
Future<void> showBackpackCalendar(BuildContext context, BackpackHome home, {DateTime? day}) =>
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => _BackpackCalendarPage(home: home, day: day),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: ScaleTransition(scale: Tween(begin: .94, end: 1.0).animate(t), child: child),
          );
        },
      ),
    );

/// The Backpack calendar, iOS style: a month of days; tap one and it zooms
/// into that day's hours. Pinch the hours to zoom, swipe for the next day.
/// Classes repeat every week; assignments sit at their due time.
class _BackpackCalendarPage extends ConsumerStatefulWidget {
  const _BackpackCalendarPage({required this.home, this.day});
  final BackpackHome home;
  final DateTime? day;

  @override
  ConsumerState<_BackpackCalendarPage> createState() => _BackpackCalendarPageState();
}

class _BackpackCalendarPageState extends ConsumerState<_BackpackCalendarPage> {
  late DateTime _month = DateTime((widget.day ?? DateTime.now()).year, (widget.day ?? DateTime.now()).month);
  late DateTime? _day = widget.day == null ? null : _dateOnly(widget.day!);

  /// Where the day grows from: the tapped cell.
  Alignment _from = Alignment.center;

  /// Pixels per hour; pinching changes it.
  double _hour = 64;

  void _openDay(DateTime day, Alignment from) {
    HapticFeedback.selectionClick();
    setState(() {
      _from = from;
      _day = day;
    });
  }

  void _closeDay() {
    final day = _day;
    if (day == null) return;
    setState(() {
      _month = DateTime(day.year, day.month);
      _day = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final home = ref.watch(backpackProvider).valueOrNull ?? widget.home;
    final day = _day;
    return OctoNotesTheme.wrap(
      context: context,
      child: Builder(builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return PopScope(
          canPop: day == null,
          onPopInvokedWithResult: (popped, _) {
            if (!popped) _closeDay();
          },
          child: Scaffold(
            backgroundColor: scheme.surface,
            body: SafeArea(
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 420),
                switchInCurve: Curves.easeOutCubic,
                switchOutCurve: Curves.easeInCubic,
                transitionBuilder: (child, a) {
                  // The day zooms out of its cell; the month zooms back in.
                  final isDay = child.key is ValueKey<String> && (child.key! as ValueKey<String>).value == 'day';
                  return FadeTransition(
                    opacity: a,
                    child: ScaleTransition(
                      alignment: _from,
                      scale: Tween(begin: isDay ? .3 : 1.12, end: 1.0).animate(a),
                      child: child,
                    ),
                  );
                },
                child: day == null
                    ? _MonthView(
                        key: const ValueKey('month'),
                        home: home,
                        month: _month,
                        onMonth: (m) => _month = m,
                        onDay: _openDay,
                      )
                    : _DayView(
                        key: const ValueKey('day'),
                        home: home,
                        day: day,
                        hour: _hour,
                        onHour: (h) => setState(() => _hour = h),
                        onDay: (d) => setState(() => _day = d),
                        onBack: _closeDay,
                      ),
              ),
            ),
          ),
        );
      }),
    );
  }
}

class _MonthView extends StatefulWidget {
  const _MonthView({super.key, required this.home, required this.month, required this.onMonth, required this.onDay});
  final BackpackHome home;
  final DateTime month;
  final ValueChanged<DateTime> onMonth;
  final void Function(DateTime day, Alignment from) onDay;

  @override
  State<_MonthView> createState() => _MonthViewState();
}

class _MonthViewState extends State<_MonthView> {
  static const _base = 1200;
  late final DateTime _origin = widget.month;
  late final _pages = PageController(initialPage: _base);
  late DateTime _shown = widget.month;

  DateTime _monthAt(int page) => DateTime(_origin.year, _origin.month + page - _base);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  void _go(int by) => _pages.animateToPage(
        (_pages.page ?? _base).round() + by,
        duration: const Duration(milliseconds: 380),
        curve: Curves.easeOutCubic,
      );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now();
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Back',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 260),
                  child: Column(
                    key: ValueKey(_shown),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${_shown.year}', style: theme.textTheme.labelMedium?.copyWith(color: _red)),
                      Text(_months[_shown.month - 1],
                          style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.6)),
                    ],
                  ),
                ),
              ),
              if (_shown.year != now.year || _shown.month != now.month)
                TextButton(
                  onPressed: () => _pages.animateToPage(
                    _base + (now.year - _origin.year) * 12 + now.month - _origin.month,
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                  ),
                  child: const Text('Today'),
                ),
              IconButton(tooltip: 'Previous month', onPressed: () => _go(-1), icon: const Icon(Icons.chevron_left_rounded)),
              IconButton(tooltip: 'Next month', onPressed: () => _go(1), icon: const Icon(Icons.chevron_right_rounded)),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              for (final d in _days)
                Expanded(
                  child: Center(
                    child: Text(d.substring(0, 1),
                        style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Divider(height: 1, color: scheme.outlineVariant),
          Expanded(
            child: PageView.builder(
              controller: _pages,
              onPageChanged: (p) {
                HapticFeedback.selectionClick();
                setState(() => _shown = _monthAt(p));
                widget.onMonth(_shown);
              },
              itemBuilder: (context, p) => _MonthGrid(home: widget.home, month: _monthAt(p), onDay: widget.onDay),
            ),
          ),
        ],
      ),
    );
  }
}

class _MonthGrid extends StatelessWidget {
  const _MonthGrid({required this.home, required this.month, required this.onDay});
  final BackpackHome home;
  final DateTime month;
  final void Function(DateTime day, Alignment from) onDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = _dateOnly(DateTime.now());
    final first = DateTime(month.year, month.month);
    final start = first.subtract(Duration(days: first.weekday - 1));
    const rows = 6;
    return Column(
      children: [
        for (var r = 0; r < rows; r++)
          Expanded(
            child: Row(
              children: [
                for (var c = 0; c < 7; c++)
                  Expanded(
                    child: Builder(builder: (context) {
                      final date = DateTime(start.year, start.month, start.day + r * 7 + c);
                      final inMonth = date.month == month.month;
                      final isToday = _sameDay(date, today);
                      final classes = home.classesOn(date.weekday);
                      final due = home.dueOn(date);
                      final dots = <Color>[
                        for (final k in classes.take(3)) home.subject(k.subjectId)?.color ?? _red,
                        if (due.isNotEmpty) _gold,
                      ];
                      return Semantics(
                        button: true,
                        label: '${_weekdays[date.weekday - 1]} ${date.day} ${_months[date.month - 1]}'
                            '${classes.isEmpty ? '' : ', ${classes.length} classes'}'
                            '${due.isEmpty ? '' : ', ${due.length} due'}',
                        excludeSemantics: true,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(16),
                          onTap: () => onDay(
                            date,
                            Alignment(-1 + (c + .5) * 2 / 7, -1 + (r + .5) * 2 / rows),
                          ),
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border(bottom: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5))),
                            ),
                            padding: const EdgeInsets.only(top: 6),
                            child: Column(
                              children: [
                                Container(
                                  width: 30,
                                  height: 30,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(shape: BoxShape.circle, color: isToday ? _red : null),
                                  child: Text(
                                    '${date.day}',
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                                      color: isToday
                                          ? Colors.white
                                          : inMonth
                                              ? scheme.onSurface
                                              : scheme.onSurfaceVariant.withValues(alpha: .4),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Opacity(
                                  opacity: inMonth ? 1 : .35,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      for (final d in dots)
                                        Container(
                                          width: 5,
                                          height: 5,
                                          margin: const EdgeInsets.symmetric(horizontal: 1.5),
                                          decoration: BoxDecoration(shape: BoxShape.circle, color: d),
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
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

class _DayView extends ConsumerStatefulWidget {
  const _DayView({
    super.key,
    required this.home,
    required this.day,
    required this.hour,
    required this.onHour,
    required this.onDay,
    required this.onBack,
  });
  final BackpackHome home;
  final DateTime day;
  final double hour;
  final ValueChanged<double> onHour;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onBack;

  @override
  ConsumerState<_DayView> createState() => _DayViewState();
}

class _DayViewState extends ConsumerState<_DayView> {
  static const _base = 100000;
  late final DateTime _origin = widget.day;
  late final _pages = PageController(initialPage: _base);

  DateTime _dayAt(int page) => DateTime(_origin.year, _origin.month, _origin.day + page - _base);
  /// In UTC, so a clock change doesn't make a day 23 hours long.
  int _pageOf(DateTime d) =>
      _base + DateTime.utc(d.year, d.month, d.day).difference(DateTime.utc(_origin.year, _origin.month, _origin.day)).inDays;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final day = widget.day;
    final today = _dateOnly(DateTime.now());
    final monday = day.subtract(Duration(days: day.weekday - 1));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 12, 0),
          child: Row(
            children: [
              TextButton.icon(
                onPressed: widget.onBack,
                icon: const Icon(Icons.chevron_left_rounded, color: _red),
                label: Text(_months[day.month - 1], style: const TextStyle(color: _red)),
              ),
              const Spacer(),
              if (!_sameDay(day, today))
                TextButton(
                  onPressed: () => _pages.animateToPage(
                    _pageOf(today),
                    duration: const Duration(milliseconds: 420),
                    curve: Curves.easeOutCubic,
                  ),
                  child: const Text('Today'),
                ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: const Color(0xFF2A2010)),
                onPressed: widget.home.subjects.isEmpty
                    ? () => _say(context, 'Add a subject first.')
                    : () async {
                        if (await showAssignmentSheet(context, widget.home, day: day) == true) {
                          ref.invalidate(backpackProvider);
                        }
                      },
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Assignment'),
              ),
            ],
          ),
        ),
        // The week around the day; tap to jump.
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Row(
            children: [
              for (var d = 0; d < 7; d++)
                Expanded(
                  child: Builder(builder: (context) {
                    final date = DateTime(monday.year, monday.month, monday.day + d);
                    return _DayDot(
                      label: _days[d].substring(0, 1),
                      date: date.day,
                      picked: _sameDay(date, day),
                      today: _sameDay(date, today),
                      busy: widget.home.classesOn(date.weekday).isNotEmpty || widget.home.dueOn(date).isNotEmpty,
                      onTap: () => _pages.animateToPage(
                        _pageOf(date),
                        duration: const Duration(milliseconds: 380),
                        curve: Curves.easeOutCubic,
                      ),
                    );
                  }),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 2, 20, 8),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 240),
            child: Text(
              '${_weekdays[day.weekday - 1]}, ${day.day} ${_months[day.month - 1]} ${day.year}',
              key: ValueKey(day),
              textAlign: TextAlign.center,
              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
            ),
          ),
        ),
        Divider(height: 1, color: scheme.outlineVariant),
        Expanded(
          child: PageView.builder(
            controller: _pages,
            onPageChanged: (p) {
              HapticFeedback.selectionClick();
              widget.onDay(_dayAt(p));
            },
            itemBuilder: (context, p) => _Hours(
              home: widget.home,
              day: _dayAt(p),
              hour: widget.hour,
              onHour: widget.onHour,
            ),
          ),
        ),
      ],
    );
  }
}

/// One day's 24 hours. Two fingers pinch the hours taller or shorter.
class _Hours extends ConsumerStatefulWidget {
  const _Hours({required this.home, required this.day, required this.hour, required this.onHour});
  final BackpackHome home;
  final DateTime day;
  final double hour;
  final ValueChanged<double> onHour;

  @override
  ConsumerState<_Hours> createState() => _HoursState();
}

class _HoursState extends ConsumerState<_Hours> {
  static const _gutter = 58.0;
  static const _minHour = 36.0, _maxHour = 180.0;

  late final ScrollController _scroll;
  final _pointers = <int, Offset>{};
  double? _pinchFrom, _hourFrom, _anchorMin;

  @override
  void initState() {
    super.initState();
    // Open at the first class (or now, today), an hour before.
    final now = DateTime.now();
    final classes = widget.home.classesOn(widget.day.weekday);
    final focusMin = _sameDay(widget.day, now)
        ? now.hour * 60 + now.minute
        : classes.isNotEmpty
            ? classes.first.startMin
            : 8 * 60;
    _scroll = ScrollController(initialScrollOffset: math.max(0, (focusMin - 60) / 60 * widget.hour));
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  double get _spread {
    final p = _pointers.values.toList();
    return (p[0] - p[1]).distance;
  }

  void _down(PointerDownEvent e) {
    _pointers[e.pointer] = e.localPosition;
    if (_pointers.length == 2) {
      final mid = (_pointers.values.first.dy + _pointers.values.last.dy) / 2;
      _pinchFrom = _spread;
      _hourFrom = widget.hour;
      // The minute under the fingers stays under them.
      _anchorMin = (_scroll.offset + mid) / widget.hour * 60;
      setState(() {});
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.localPosition;
    final from = _pinchFrom, hourFrom = _hourFrom, anchor = _anchorMin;
    if (_pointers.length != 2 || from == null || hourFrom == null || anchor == null || from < 1) return;
    final hour = (hourFrom * _spread / from).clamp(_minHour, _maxHour);
    final mid = (_pointers.values.first.dy + _pointers.values.last.dy) / 2;
    widget.onHour(hour);
    if (_scroll.hasClients) {
      final to = anchor / 60 * hour - mid;
      _scroll.jumpTo(to.clamp(0, math.max(0, 24 * hour - _scroll.position.viewportDimension)));
    }
  }

  void _up(PointerEvent e) {
    _pointers.remove(e.pointer);
    if (_pointers.length < 2 && _pinchFrom != null) {
      _pinchFrom = _hourFrom = _anchorMin = null;
      HapticFeedback.selectionClick();
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final h = widget.hour;
    final day = widget.day;
    final now = DateTime.now();
    final isToday = _sameDay(day, now);
    final nowMin = now.hour * 60 + now.minute;
    final classes = widget.home.classesOn(day.weekday);
    final due = widget.home.dueOn(day);
    final lanes = _lanes(classes);
    final pinching = _pinchFrom != null;

    return Listener(
      onPointerDown: _down,
      onPointerMove: _move,
      onPointerUp: _up,
      onPointerCancel: _up,
      child: SingleChildScrollView(
        controller: _scroll,
        physics: pinching ? const NeverScrollableScrollPhysics() : null,
        child: SizedBox(
          height: 24 * h + 16,
          child: LayoutBuilder(builder: (context, box) {
            final width = box.maxWidth - _gutter - 10;
            return Stack(
              clipBehavior: Clip.none,
              children: [
                // Hour lines and labels; half hours appear when zoomed in.
                for (var i = 0; i <= 24; i++) ...[
                  Positioned(
                    top: 8 + i * h - 7,
                    left: 8,
                    width: _gutter - 14,
                    child: Text(
                      i == 0 || i == 24 ? '12 AM' : clockOf(i * 60).replaceAll(':00', ''),
                      textAlign: TextAlign.right,
                      style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ),
                  Positioned(
                    top: 8 + i * h,
                    left: _gutter,
                    right: 0,
                    child: Container(height: 1, color: scheme.outlineVariant.withValues(alpha: .6)),
                  ),
                  if (h >= 110 && i < 24)
                    Positioned(
                      top: 8 + i * h + h / 2,
                      left: _gutter,
                      right: 0,
                      child: Container(height: 1, color: scheme.outlineVariant.withValues(alpha: .25)),
                    ),
                ],
                for (final (k, lane, of) in lanes)
                  Positioned(
                    top: 8 + k.startMin / 60 * h + 1,
                    height: math.max((k.endMin - k.startMin) / 60 * h - 2, 20),
                    left: _gutter + 4 + width * lane / of,
                    width: width / of - 4,
                    child: _ClassBlock(
                      klass: k,
                      subject: widget.home.subject(k.subjectId),
                      past: isToday && k.endMin <= nowMin,
                      tall: (k.endMin - k.startMin) / 60 * h >= 44,
                    ),
                  ),
                for (final a in due)
                  Positioned(
                    top: 8 + (a.dueAt.hour * 60 + a.dueAt.minute) / 60 * h - 12,
                    right: 6,
                    child: _DueChip(
                      assignment: a,
                      subject: widget.home.subject(a.subjectId),
                      onTap: () async {
                        if (await showAssignmentsSheet(context, widget.home) == true) ref.invalidate(backpackProvider);
                      },
                    ),
                  ),
                if (isToday) ...[
                  Positioned(
                    top: 8 + nowMin / 60 * h - .75,
                    left: _gutter - 4,
                    right: 0,
                    child: Container(height: 1.5, color: _red),
                  ),
                  Positioned(
                    top: 8 + nowMin / 60 * h - 5,
                    left: _gutter - 9,
                    child: Container(
                      width: 10,
                      height: 10,
                      decoration: const BoxDecoration(color: _red, shape: BoxShape.circle),
                    ),
                  ),
                ],
              ],
            );
          }),
        ),
      ),
    );
  }

  /// Side by side when classes overlap: each class, its lane, and how many
  /// lanes its group of overlapping classes uses.
  static List<(BackpackClass, int, int)> _lanes(List<BackpackClass> classes) {
    final out = <(BackpackClass, int, int)>[];
    var group = <(BackpackClass, int)>[];
    var groupEnd = -1;
    void flush() {
      final n = group.isEmpty ? 1 : group.map((g) => g.$2).reduce(math.max) + 1;
      for (final (k, lane) in group) {
        out.add((k, lane, n));
      }
      group = [];
    }

    for (final k in classes) {
      if (k.startMin >= groupEnd) {
        flush();
        groupEnd = -1;
      }
      final busy = {for (final (g, lane) in group) if (g.endMin > k.startMin) lane};
      var lane = 0;
      while (busy.contains(lane)) {
        lane++;
      }
      group.add((k, lane));
      groupEnd = math.max(groupEnd, k.endMin);
    }
    flush();
    return out;
  }
}

class _ClassBlock extends StatelessWidget {
  const _ClassBlock({required this.klass, required this.subject, required this.past, required this.tall});
  final BackpackClass klass;
  final BackpackSubject? subject;
  final bool past, tall;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = subject?.color ?? _red;
    final (bg, ink) = _tones(context, color);
    return AnimatedOpacity(
      opacity: past ? .5 : 1,
      duration: const Duration(milliseconds: 300),
      child: Container(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
          border: Border(left: BorderSide(color: color, width: 4)),
        ),
        padding: const EdgeInsets.fromLTRB(8, 3, 6, 3),
        child: tall
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(subject?.name ?? 'Class',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelLarge?.copyWith(color: ink, fontWeight: FontWeight.w600)),
                  Text('${clockOf(klass.startMin)} – ${clockOf(klass.endMin)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: ink)),
                ],
              )
            : Text('${subject?.name ?? 'Class'}  ${clockOf(klass.startMin)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.labelSmall?.copyWith(color: ink, fontWeight: FontWeight.w600)),
      ),
    );
  }
}

class _DueChip extends StatelessWidget {
  const _DueChip({required this.assignment, required this.subject, required this.onTap});
  final BackpackAssignment assignment;
  final BackpackSubject? subject;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final text = assignment.description.isEmpty ? (subject?.name ?? 'Assignment') : assignment.description;
    return Material(
      color: _gold,
      shape: const StadiumBorder(),
      elevation: 1,
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onTap,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 200),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.flag_rounded, size: 14, color: Color(0xFF2A2010)),
                const SizedBox(width: 4),
                Flexible(
                  child: Text('Due · $text',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF2A2010), fontWeight: FontWeight.w600)),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
