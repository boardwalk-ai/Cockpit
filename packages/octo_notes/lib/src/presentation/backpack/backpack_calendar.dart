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

  /// + Subject, from the month or a day: the same sheet as the planner's.
  Future<void> _addSubject() async {
    HapticFeedback.mediumImpact();
    if (await showSubjectSheet(context) == true) {
      HapticFeedback.lightImpact();
      ref.invalidate(backpackProvider);
    }
  }

  void _closeDay() {
    final day = _day;
    if (day == null) return;
    HapticFeedback.lightImpact();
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
                        onAddSubject: _addSubject,
                      )
                    : _DayView(
                        key: const ValueKey('day'),
                        home: home,
                        day: day,
                        hour: _hour,
                        onHour: (h) => setState(() => _hour = h),
                        onDay: (d) => setState(() => _day = d),
                        onBack: _closeDay,
                        onAddSubject: _addSubject,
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
  const _MonthView({
    super.key,
    required this.home,
    required this.month,
    required this.onMonth,
    required this.onDay,
    required this.onAddSubject,
  });
  final BackpackHome home;
  final DateTime month;
  final ValueChanged<DateTime> onMonth;
  final void Function(DateTime day, Alignment from) onDay;
  final VoidCallback onAddSubject;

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
    return Stack(
      children: [
        Padding(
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
                  const HostMenuButton(),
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
        ),
        Positioned(
          right: 16,
          bottom: 16,
          child: _PopIn(child: _AddSubjectButton(onPressed: widget.onAddSubject, large: true)),
        ),
      ],
    );
  }
}

/// + Subject: the planner's red action, on the calendar too.
class _AddSubjectButton extends StatelessWidget {
  const _AddSubjectButton({required this.onPressed, this.large = false});
  final VoidCallback onPressed;
  final bool large;

  @override
  Widget build(BuildContext context) {
    if (large) {
      return FloatingActionButton.extended(
        heroTag: null,
        tooltip: 'Add a subject',
        backgroundColor: _red,
        foregroundColor: Colors.white,
        onPressed: onPressed,
        icon: const Icon(Icons.add_rounded),
        label: const Text('Subject'),
      );
    }
    return FilledButton.icon(
      style: FilledButton.styleFrom(
        backgroundColor: _red,
        foregroundColor: Colors.white,
        visualDensity: VisualDensity.compact,
      ),
      onPressed: onPressed,
      icon: const Icon(Icons.add_rounded, size: 18),
      label: const Text('Subject'),
    );
  }
}

/// Grows in when it first appears (the shared curve, no overshoot).
class _PopIn extends StatelessWidget {
  const _PopIn({required this.child, this.delay = 120});
  final Widget child;
  final int delay;

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: Duration(milliseconds: 420 + delay),
      curve: Interval(delay / (420 + delay), 1, curve: OctoMotion.ease),
      builder: (_, t, c) => Opacity(
        opacity: t.clamp(0, 1),
        child: Transform.scale(scale: .6 + .4 * t, child: c),
      ),
      child: child,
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
    required this.onAddSubject,
  });
  final BackpackHome home;
  final DateTime day;
  final double hour;
  final ValueChanged<double> onHour;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onBack;
  final VoidCallback onAddSubject;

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

  /// Moves the (hidden) hours pager, which reports the day back up, so
  /// portrait and landscape always show the same day.
  void _goTo(DateTime d) {
    if (_pages.hasClients) {
      _pages.jumpToPage(_pageOf(d));
    } else {
      widget.onDay(d);
    }
  }

  @override
  Widget build(BuildContext context) {
    final landscape = MediaQuery.orientationOf(context) == Orientation.landscape;
    final phone = MediaQuery.sizeOf(context).shortestSide < 600;
    return Stack(
      // Offstage sizes itself to nothing, so the stack takes the full page.
      fit: StackFit.expand,
      children: [
        // Kept laid out while sideways so the pager keeps its place.
        Offstage(offstage: landscape, child: _portrait(context)),
        if (!landscape && phone)
          const Positioned(left: 0, right: 0, bottom: 14, child: Center(child: _RotateHint())),
        if (landscape)
          Positioned.fill(
            child: _DayTable(
              home: widget.home,
              day: widget.day,
              onDay: _goTo,
              onBack: widget.onBack,
              onAddSubject: widget.onAddSubject,
            ),
          ),
      ],
    );
  }

  Widget _portrait(BuildContext context) {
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
              const HostMenuButton(),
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
              _AddSubjectButton(onPressed: widget.onAddSubject),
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

/// Portrait's quiet invitation: a phone that tips onto its side and back.
/// It never blocks anything; turning the phone opens the timetable.
class _RotateHint extends StatefulWidget {
  const _RotateHint();

  @override
  State<_RotateHint> createState() => _RotateHintState();
}

class _RotateHintState extends State<_RotateHint> with SingleTickerProviderStateMixin {
  late final _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600));
  late final _tilt = TweenSequence<double>([
    TweenSequenceItem(tween: ConstantTween(0), weight: 20),
    TweenSequenceItem(
        tween: Tween(begin: 0.0, end: -math.pi / 2).chain(CurveTween(curve: Curves.easeInOutCubic)), weight: 35),
    TweenSequenceItem(tween: ConstantTween(-math.pi / 2), weight: 25),
    TweenSequenceItem(
        tween: Tween(begin: -math.pi / 2, end: 0.0).chain(CurveTween(curve: Curves.easeInOutCubic)), weight: 20),
  ]).animate(_spin);

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return IgnorePointer(
      child: _PopIn(
        delay: 600,
        child: Semantics(
          label: 'Turn your phone sideways to see the day as a time table',
          child: Material(
            color: scheme.surfaceContainerHighest,
            shape: const StadiumBorder(),
            elevation: 2,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 7, 14, 7),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AnimatedBuilder(
                    animation: _tilt,
                    builder: (_, child) => Transform.rotate(angle: _tilt.value, child: child),
                    child: Icon(Icons.stay_current_portrait_rounded, size: 18, color: scheme.onSurface),
                  ),
                  const SizedBox(width: 8),
                  Text('Turn for the time table',
                      style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Landscape: the one day as a timetable. Hours run down the side, each
/// class is a block in its subject's colour, clashing classes sit side by
/// side and empty hours read Free. Back returns to the month.
class _DayTable extends StatefulWidget {
  const _DayTable({
    required this.home,
    required this.day,
    required this.onDay,
    required this.onBack,
    required this.onAddSubject,
  });
  final BackpackHome home;
  final DateTime day;
  final ValueChanged<DateTime> onDay;
  final VoidCallback onBack;
  final VoidCallback onAddSubject;

  @override
  State<_DayTable> createState() => _DayTableState();
}

class _DayTableState extends State<_DayTable> {
  static const _gutter = 74.0;

  @override
  void initState() {
    super.initState();
    // The phone just turned: a firm tap to say the view changed with it.
    HapticFeedback.mediumImpact();
  }

  void _step(int by) {
    HapticFeedback.selectionClick();
    final d = widget.day;
    widget.onDay(DateTime(d.year, d.month, d.day + by));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final home = widget.home;
    final day = widget.day;
    final now = DateTime.now();
    final isToday = _sameDay(day, now);
    final nowMin = now.hour * 60 + now.minute;
    final classes = home.classesOn(day.weekday);
    final due = home.dueOn(day);
    final lanes = _HoursState._lanes(classes);
    final subjects = <BackpackSubject>[
      for (final id in {for (final k in classes) k.subjectId})
        if (home.subject(id) case final s?) s,
    ];
    // School hours, stretched to fit the day's first and last class.
    final first = classes.isEmpty ? 8 : math.min(8, classes.map((k) => k.startMin).reduce(math.min) ~/ 60);
    final last = classes.isEmpty ? 16 : math.max(16, (classes.map((k) => k.endMin).reduce(math.max) / 60).ceil());
    final hours = last - first;
    final ink = scheme.onSurfaceVariant;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton.filledTonal(
                tooltip: 'Back to ${_months[day.month - 1]}',
                onPressed: widget.onBack,
                icon: const Icon(Icons.arrow_back_rounded),
              ),
              const HostMenuButton(),
              const SizedBox(width: 10),
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 240),
                transitionBuilder: (c, a) => FadeTransition(
                  opacity: a,
                  child: SlideTransition(
                      position: Tween(begin: const Offset(0, .3), end: Offset.zero).animate(a), child: c),
                ),
                child: Row(
                  key: ValueKey(day),
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    Text(_weekdays[day.weekday - 1],
                        style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.3)),
                    const SizedBox(width: 8),
                    Text('${day.day} ${_months[day.month - 1]}',
                        style: theme.textTheme.bodyMedium?.copyWith(color: ink)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                  tooltip: 'Previous day', onPressed: () => _step(-1), icon: const Icon(Icons.chevron_left_rounded)),
              IconButton(tooltip: 'Next day', onPressed: () => _step(1), icon: const Icon(Icons.chevron_right_rounded)),
              const SizedBox(width: 6),
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  reverse: true,
                  child: Row(
                    children: [
                      for (final s in subjects)
                        Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: Builder(builder: (context) {
                            final (bg, fg) = _tones(context, s.color);
                            return Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(99)),
                              child: Text(s.name, style: theme.textTheme.labelMedium?.copyWith(color: fg)),
                            );
                          }),
                        ),
                    ],
                  ),
                ),
              ),
              if (!isToday) TextButton(onPressed: () => widget.onDay(_dateOnly(now)), child: const Text('Today')),
              const SizedBox(width: 6),
              _AddSubjectButton(onPressed: widget.onAddSubject),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: LayoutBuilder(builder: (context, box) {
              final row = math.max(38.0, box.maxHeight / hours);
              final width = box.maxWidth - _gutter;
              final still = MediaQuery.disableAnimationsOf(context);
              bool busy(int h) => classes.any((k) => k.startMin < (h + 1) * 60 && k.endMin > h * 60);
              var shown = 0;
              Widget enter(Widget child) {
                final i = shown++;
                if (still) return child;
                return TweenAnimationBuilder<double>(
                  key: ValueKey('$day-$i'),
                  tween: Tween(begin: 0, end: 1),
                  duration: Duration(milliseconds: 260 + 45 * i),
                  curve: Interval((45 * i) / (260 + 45 * i), 1, curve: Curves.easeOutCubic),
                  builder: (_, t, c) => Opacity(
                    opacity: t,
                    child: Transform.translate(offset: Offset(0, 10 * (1 - t)), child: c),
                  ),
                  child: child,
                );
              }

              return SingleChildScrollView(
                child: SizedBox(
                  height: row * hours,
                  child: Stack(
                    children: [
                      for (var i = 0; i < hours; i++) ...[
                        Positioned(
                          top: i * row,
                          height: row,
                          left: 0,
                          width: _gutter - 12,
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: Text(
                              clockOf((first + i) * 60).replaceAll(':00', ''),
                              maxLines: 1,
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w600,
                                color: isToday && nowMin ~/ 60 == first + i ? _red : scheme.onSurface,
                              ),
                            ),
                          ),
                        ),
                        if (!busy(first + i))
                          Positioned(
                            top: i * row + 2,
                            height: row - 4,
                            left: _gutter,
                            right: 0,
                            child: enter(Container(
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerLow,
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text('Free',
                                  style: theme.textTheme.labelMedium?.copyWith(color: ink.withValues(alpha: .6))),
                            )),
                          ),
                      ],
                      for (final (k, lane, of) in lanes)
                        Positioned(
                          top: (k.startMin - first * 60) / 60 * row + 2,
                          height: math.max((k.endMin - k.startMin) / 60 * row - 4, 24),
                          left: _gutter + width * lane / of,
                          width: width / of - (lane < of - 1 ? 4 : 0),
                          child: enter(_TableCell(
                            klass: k,
                            subject: home.subject(k.subjectId),
                            due: [
                              for (final a in due)
                                if (a.subjectId == k.subjectId) a
                            ],
                            now: isToday && k.startMin <= nowMin && nowMin < k.endMin,
                            past: isToday && k.endMin <= nowMin,
                          )),
                        ),
                    ],
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }
}

class _TableCell extends StatelessWidget {
  const _TableCell({
    required this.klass,
    required this.subject,
    required this.due,
    required this.now,
    required this.past,
  });
  final BackpackClass klass;
  final BackpackSubject? subject;
  final List<BackpackAssignment> due;
  final bool now, past;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = subject?.color ?? _red;
    final (bg, ink) = _tones(context, color);
    final name = subject?.name ?? 'Class';
    return Semantics(
      label: '$name, ${clockOf(klass.startMin)} to ${clockOf(klass.endMin)}'
          '${now ? ', now' : ''}${due.isEmpty ? '' : ', ${due.length} due'}',
      excludeSemantics: true,
      child: AnimatedOpacity(
        opacity: past ? .5 : 1,
        duration: const Duration(milliseconds: 300),
        child: Container(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(12),
            border: now ? Border.all(color: _red, width: 2) : Border(left: BorderSide(color: color, width: 4)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          child: Center(
            child: SingleChildScrollView(
              physics: const NeverScrollableScrollPhysics(),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleSmall?.copyWith(color: ink, fontWeight: FontWeight.w600)),
                  Text('${clockOf(klass.startMin)} – ${clockOf(klass.endMin)}',
                      maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: ink)),
                  for (final a in due.take(2))
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: _gold, borderRadius: BorderRadius.circular(99)),
                        child: Text(
                          'Due · ${a.description.isEmpty ? name : a.description}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: const Color(0xFF2A2010), fontWeight: FontWeight.w600),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
