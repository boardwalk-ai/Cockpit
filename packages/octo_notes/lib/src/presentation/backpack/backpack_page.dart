import 'dart:math' as math;

import 'package:cockpit_module/cockpit_module.dart' show HostMenuButton;
import 'package:cockpit_ui/cockpit_ui.dart' show OctoMotion, OctoRed;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../application/backpack.dart';
import '../../application/session_providers.dart';
import '../../data/api/notes_api_client.dart';
import '../../theme/octo_notes_theme.dart';

part 'backpack_calendar.dart';
part 'backpack_sheets.dart';
part 'backpack_subject_page.dart';

const _red = OctoRed.fill;
const _gold = Color(0xFFE8B84B);
const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

/// A subject's colour as a soft container and the ink that reads on it.
(Color, Color) _tones(BuildContext context, Color c) {
  final dark = Theme.of(context).brightness == Brightness.dark;
  final base = Theme.of(context).colorScheme.surfaceContainerLow;
  return (
    Color.alphaBlend(c.withValues(alpha: dark ? .24 : .14), base),
    dark ? Color.lerp(c, Colors.white, .55)! : Color.lerp(c, Colors.black, .42)!,
  );
}

void _say(BuildContext context, String m) => ScaffoldMessenger.maybeOf(context)
  ?..hideCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(m)));

String _problem(Object e) => e is NotesApiException ? e.message : 'Something went wrong. Try again.';

/// Organize → Backpack (phone): subjects on the top half, the timetable and
/// assignments on the bottom half. + Subject adds one.
class BackpackPage extends ConsumerStatefulWidget {
  const BackpackPage({super.key});

  @override
  ConsumerState<BackpackPage> createState() => _BackpackPageState();
}

class _BackpackPageState extends ConsumerState<BackpackPage> {
  late int _day = DateTime.now().weekday;

  Future<void> _addSubject() async {
    final made = await showSubjectSheet(context);
    if (made == true) ref.invalidate(backpackProvider);
  }

  @override
  Widget build(BuildContext context) {
    return OctoNotesTheme.wrap(
      context: context,
      child: Builder(builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final data = ref.watch(backpackProvider);
        return Scaffold(
          backgroundColor: scheme.surface,
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Rise(
                    index: 0,
                    child: Row(
                      children: [
                        // The app's sidebar; on its own, back.
                        HostMenuButton(
                          tonal: true,
                          fallback: IconButton.filledTonal(
                            tooltip: 'Back',
                            onPressed: () => context.canPop() ? context.pop() : context.go('/'),
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Organize', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                              Text('Study Planner & Time Table',
                                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w600, letterSpacing: -.6)),
                            ],
                          ),
                        ),
                        if (data.valueOrNull != null)
                          _MorphPill(
                            onPressed: _addSubject,
                            icon: Icons.add_rounded,
                            label: 'Subject',
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: data.when(
                      loading: () => const Center(child: CircularProgressIndicator()),
                      error: (e, _) => _Message(
                        icon: Icons.cloud_off_rounded,
                        title: "Couldn't open your Study Planner & Time Table",
                        body: _problem(e),
                        action: ('Try again', () => ref.invalidate(backpackProvider)),
                      ),
                      data: (home) {
                        if (home == null) {
                          return const _Message(
                            icon: Icons.lock_outline_rounded,
                            title: 'Sign in to use your Study Planner & Time Table',
                            body: 'Your subjects, files and time table are kept with your account.',
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: home.subjects.isEmpty
                                  ? _EmptyBackpack(onAdd: _addSubject)
                                  : _SubjectGrid(subjects: home.subjects),
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: _Rise(
                                index: 4,
                                child: _Today(
                                  home: home,
                                  day: _day,
                                  onDay: (d) => setState(() => _day = d),
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                        );
                      },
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
}

/// Rises into place a moment after the one before it.
class _Rise extends StatelessWidget {
  const _Rise({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 650 + 90 * index),
        curve: Interval((index * .1).clamp(0, .6), 1, curve: Curves.easeOutCubic),
        builder: (_, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, (1 - t) * 18), child: child),
        ),
        child: child,
      );
}

/// A filled pill that morphs to a rounder square while pressed (M3 Expressive).
class _MorphPill extends StatefulWidget {
  const _MorphPill({required this.onPressed, required this.label, this.icon, this.tonal = false, this.expand = false});
  final VoidCallback? onPressed;
  final String label;
  final IconData? icon;
  final bool tonal;
  final bool expand;

  @override
  State<_MorphPill> createState() => _MorphPillState();
}

class _MorphPillState extends State<_MorphPill> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final off = widget.onPressed == null;
    final bg = off
        ? scheme.surfaceContainerHighest
        : widget.tonal
            ? Color.alphaBlend(_red.withValues(alpha: .16), scheme.surfaceContainerLow)
            : _red;
    final fg = off
        ? scheme.onSurfaceVariant
        : widget.tonal
            ? (theme.brightness == Brightness.dark ? const Color(0xFFFFB3B0) : const Color(0xFF8E0C18))
            : Colors.white;
    return Semantics(
      button: true,
      label: widget.label,
      excludeSemantics: true,
      child: GestureDetector(
        onTapDown: off ? null : (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: off
            ? null
            : () {
                HapticFeedback.selectionClick();
                widget.onPressed!();
              },
        child: AnimatedScale(
          scale: _down ? .95 : 1,
          duration: const Duration(milliseconds: 260),
          curve: Curves.easeOutBack,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 320),
            curve: Curves.easeOutBack,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(_down ? 14 : 99)),
            child: Row(
              mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (widget.icon != null) ...[Icon(widget.icon, size: 18, color: fg), const SizedBox(width: 6)],
                Text(widget.label, style: theme.textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.title, required this.body, this.action});
  final IconData icon;
  final String title;
  final String body;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 40, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: 12),
            Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            Text(body,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            if (action != null) ...[
              const SizedBox(height: 16),
              _MorphPill(onPressed: action!.$2, label: action!.$1, tonal: true),
            ],
          ],
        ),
      ),
    );
  }
}

/// No subjects yet: a backpack that breathes, and the way in.
class _EmptyBackpack extends StatefulWidget {
  const _EmptyBackpack({required this.onAdd});
  final VoidCallback onAdd;

  @override
  State<_EmptyBackpack> createState() => _EmptyBackpackState();
}

class _EmptyBackpackState extends State<_EmptyBackpack> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..repeat(reverse: true);

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Rise(
      index: 1,
      child: Container(
        decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(28)),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AnimatedBuilder(
                animation: _c,
                builder: (_, child) => Transform.translate(
                  offset: Offset(0, -6 * Curves.easeInOut.transform(_c.value)),
                  child: child,
                ),
                child: Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: Color.alphaBlend(_gold.withValues(alpha: .18), scheme.surfaceContainerLow),
                    borderRadius: BorderRadius.circular(26),
                  ),
                  child: const Icon(Icons.backpack_outlined, size: 38, color: _gold),
                ),
              ),
              const SizedBox(height: 14),
              Text('Your Study Planner & Time Table is empty', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
              const SizedBox(height: 4),
              Text('Add a subject, then its chapters and files.',
                  style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
              const SizedBox(height: 16),
              _MorphPill(onPressed: widget.onAdd, icon: Icons.add_rounded, label: 'Add subject'),
            ],
          ),
        ),
      ),
    );
  }
}

class _SubjectGrid extends StatelessWidget {
  const _SubjectGrid({required this.subjects});
  final List<BackpackSubject> subjects;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Rise(
          index: 1,
          child: Text('Subjects · ${subjects.length}',
              style: theme.textTheme.titleSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: GridView.builder(
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 1.75,
            ),
            itemCount: subjects.length,
            itemBuilder: (_, i) => _Rise(index: 2 + i.clamp(0, 6), child: _SubjectCard(subject: subjects[i])),
          ),
        ),
      ],
    );
  }
}

class _SubjectCard extends StatefulWidget {
  const _SubjectCard({required this.subject});
  final BackpackSubject subject;

  @override
  State<_SubjectCard> createState() => _SubjectCardState();
}

class _SubjectCardState extends State<_SubjectCard> {
  bool _down = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = widget.subject;
    final (bg, ink) = _tones(context, s.color);
    final detail = s.chapters == 0
        ? 'No chapters yet'
        : '${s.chapters} ${s.chapters == 1 ? 'chapter' : 'chapters'} · ${s.files} ${s.files == 1 ? 'file' : 'files'}';
    return Semantics(
      button: true,
      label: s.name,
      child: GestureDetector(
        onTapDown: (_) => setState(() => _down = true),
        onTapCancel: () => setState(() => _down = false),
        onTapUp: (_) => setState(() => _down = false),
        onTap: () {
          HapticFeedback.selectionClick();
          context.push('/backpack/subject/${s.id}');
        },
        child: AnimatedScale(
          scale: _down ? .96 : 1,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutBack,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 360),
            curve: Curves.easeOutBack,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(_down ? 32 : 24)),
            child: Stack(
              children: [
                Positioned(
                  right: -26,
                  top: -26,
                  child: Container(
                    width: 64,
                    height: 64,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: s.color.withValues(alpha: .22)),
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(s.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(color: ink, fontWeight: FontWeight.w600)),
                    Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: ink)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The calendar half: the week's days, the picked day's classes, what's due.
class _Today extends ConsumerWidget {
  const _Today({required this.home, required this.day, required this.onDay});
  final BackpackHome home;
  final int day;
  final ValueChanged<int> onDay;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final now = DateTime.now();
    final monday = DateTime(now.year, now.month, now.day).subtract(Duration(days: now.weekday - 1));
    final date = monday.add(Duration(days: day - 1));
    final classes = home.classesOn(day);
    final due = home.dueOn(date);
    final isToday = day == now.weekday;
    return Container(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(28)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              // The day's title opens its hours; the icon opens the month.
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(12),
                    onTap: () => showBackpackCalendar(context, home, day: date),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(isToday ? 'Today' : _days[day - 1],
                              style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                          Icon(Icons.chevron_right_rounded, size: 20, color: scheme.onSurfaceVariant),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Calendar',
                onPressed: () => showBackpackCalendar(context, home),
                icon: const Icon(Icons.calendar_view_month_rounded),
              ),
              OutlinedButton.icon(
                onPressed: home.subjects.isEmpty
                    ? () => _say(context, 'Add a subject first.')
                    : () async {
                        if (await showTimetableSheet(context, home) == true) ref.invalidate(backpackProvider);
                      },
                icon: const Icon(Icons.calendar_month_outlined, size: 18),
                label: const Text('Time Table'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var d = 1; d <= 7; d++)
                Expanded(
                  child: _DayDot(
                    label: _days[d - 1].substring(0, 1),
                    date: monday.add(Duration(days: d - 1)).day,
                    picked: d == day,
                    today: d == now.weekday,
                    busy: home.classesOn(d).isNotEmpty,
                    onTap: () => onDay(d),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: AnimatedSwitcher(
              duration: const Duration(milliseconds: 380),
              switchInCurve: Curves.easeOutCubic,
              transitionBuilder: (child, a) => FadeTransition(
                opacity: a,
                child: SlideTransition(
                  position: Tween(begin: const Offset(0, .06), end: Offset.zero).animate(a),
                  child: child,
                ),
              ),
              child: ListView(
                key: ValueKey(day),
                padding: EdgeInsets.zero,
                children: [
                  if (classes.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(home.classes.isEmpty ? 'No classes on your time table yet.' : 'No classes this day.',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                    ),
                  for (final c in classes) _ClassRow(klass: c, subject: home.subject(c.subjectId), day: day),
                ],
              ),
            ),
          ),
          _DueRow(home: home, due: due, date: date),
        ],
      ),
    );
  }
}

class _DayDot extends StatelessWidget {
  const _DayDot({required this.label, required this.date, required this.picked, required this.today, required this.busy, required this.onTap});
  final String label;
  final int date;
  final bool picked, today, busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fg = picked ? scheme.surface : (today ? _red : scheme.onSurfaceVariant);
    return Semantics(
      button: true,
      selected: picked,
      label: '$label $date',
      excludeSemantics: true,
      child: GestureDetector(
        onTap: () {
          HapticFeedback.selectionClick();
          onTap();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 360),
          curve: Curves.easeOutBack,
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 6),
          decoration: BoxDecoration(
            color: picked ? scheme.onSurface : Colors.transparent,
            borderRadius: BorderRadius.circular(picked ? 16 : 12),
          ),
          child: Column(
            children: [
              Text(label, style: theme.textTheme.labelSmall?.copyWith(color: fg)),
              Text('$date', style: theme.textTheme.labelLarge?.copyWith(color: fg, fontWeight: FontWeight.w700)),
              const SizedBox(height: 2),
              AnimatedOpacity(
                opacity: busy ? 1 : 0,
                duration: const Duration(milliseconds: 300),
                child: Container(width: 4, height: 4, decoration: BoxDecoration(shape: BoxShape.circle, color: picked ? scheme.surface : _red)),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ClassRow extends StatelessWidget {
  const _ClassRow({required this.klass, required this.subject, required this.day});
  final BackpackClass klass;
  final BackpackSubject? subject;
  final int day;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final now = DateTime.now();
    final mins = now.hour * 60 + now.minute;
    final past = day == now.weekday && klass.endMin <= mins;
    final on = day == now.weekday && klass.startMin <= mins && mins < klass.endMin;
    return AnimatedOpacity(
      opacity: past ? .45 : 1,
      duration: const Duration(milliseconds: 300),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            SizedBox(
              width: 70,
              child: Text(clockOf(klass.startMin),
                  style: theme.textTheme.labelMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
            Container(
              width: 4,
              height: 24,
              decoration: BoxDecoration(color: subject?.color ?? _red, borderRadius: BorderRadius.circular(4)),
            ),
            const SizedBox(width: 10),
            Expanded(child: Text(subject?.name ?? 'Class', style: theme.textTheme.bodyMedium)),
            if (on)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(color: _red, borderRadius: BorderRadius.circular(99)),
                child: Text('Now', style: theme.textTheme.labelSmall?.copyWith(color: Colors.white)),
              ),
          ],
        ),
      ),
    );
  }
}

class _DueRow extends ConsumerWidget {
  const _DueRow({required this.home, required this.due, required this.date});
  final BackpackHome home;
  final List<BackpackAssignment> due;
  final DateTime date;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ink = theme.brightness == Brightness.dark ? const Color(0xFFF4D58A) : const Color(0xFF6B4A0A);
    final n = due.length;
    final open = home.assignments.length;
    return Material(
      color: Color.alphaBlend(_gold.withValues(alpha: .18), scheme.surfaceContainerLow),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        borderRadius: BorderRadius.circular(20),
        onTap: open == 0
            ? null
            : () async {
                if (await showAssignmentsSheet(context, home) == true) ref.invalidate(backpackProvider);
              },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 8, 8, 8),
          child: Row(
            children: [
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: n.toDouble()),
                duration: const Duration(milliseconds: 900),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => Text('${v.round()}',
                    style: theme.textTheme.titleLarge?.copyWith(color: ink, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  n == 1 ? 'assignment due this day' : 'assignments due this day',
                  style: theme.textTheme.bodyMedium?.copyWith(color: ink),
                ),
              ),
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(backgroundColor: _gold, foregroundColor: const Color(0xFF2A2010)),
                onPressed: home.subjects.isEmpty
                    ? () => _say(context, 'Add a subject first.')
                    : () async {
                        if (await showAssignmentSheet(context, home, day: date) == true) ref.invalidate(backpackProvider);
                      },
                icon: const Icon(Icons.add_rounded, size: 18),
                label: const Text('Add'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
