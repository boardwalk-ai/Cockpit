import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:octo_notes/octo_notes.dart';
import 'package:octopilot_shell/octopilot_shell.dart';

/// Home's "today" card, from the Study Planner: today's classes (the one on
/// now marked with the red dot) and what's due. On a day without classes it
/// shows what comes next instead. Nothing when signed out, loading, or there
/// is nothing ahead at all.
class TodayCard extends ConsumerWidget {
  const TodayCard({super.key, required this.onOpen});

  /// Opens the Study Planner.
  final VoidCallback onOpen;

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(backpackProvider).value;
    if (home == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final nowMin = now.hour * 60 + now.minute;
    final classes = home.classesOn(now.weekday);
    final due = home.dueOn(now);
    Color colorOf(String subjectId) => home.subject(subjectId)?.color ?? ShellColors.of(context).muted;
    String nameOf(String subjectId) => home.subject(subjectId)?.name ?? 'Class';

    final rows = <Widget>[];
    final String title;
    String? summary;
    if (classes.isNotEmpty || due.isNotEmpty) {
      title = 'Today';
      summary = [
        if (classes.isNotEmpty) '${classes.length} ${classes.length == 1 ? 'class' : 'classes'}',
        if (due.isNotEmpty) '${due.length} due',
      ].join(' · ');
      for (final k in classes.take(3)) {
        final on = k.startMin <= nowMin && nowMin < k.endMin;
        rows.add(
          _Row(
            dot: colorOf(k.subjectId),
            title: nameOf(k.subjectId),
            trailing: on ? 'Now' : clockOf(k.startMin),
            now: on,
            past: k.endMin <= nowMin,
          ),
        );
      }
      for (final a in due.take(2)) {
        rows.add(
          _Row(
            dot: colorOf(a.subjectId),
            title: a.description.isEmpty ? '${nameOf(a.subjectId)} assignment' : a.description,
            trailing: 'Due ${clockOf(a.dueAt.hour * 60 + a.dueAt.minute)}',
          ),
        );
      }
    } else {
      // A day off: the next class, and the next thing due.
      title = 'No classes today';
      for (var d = 1; d <= 7; d++) {
        final day = today.add(Duration(days: d));
        final next = home.classesOn(day.weekday);
        if (next.isEmpty) continue;
        final k = next.first;
        rows.add(
          _Row(
            label: d == 1 ? 'Tomorrow' : _days[day.weekday - 1],
            dot: colorOf(k.subjectId),
            title: nameOf(k.subjectId),
            trailing: clockOf(k.startMin),
          ),
        );
        break;
      }
      final ahead = [
        for (final a in home.assignments)
          if (a.dueAt.isAfter(now)) a,
      ]..sort((a, b) => a.dueAt.compareTo(b.dueAt));
      if (ahead.isNotEmpty) {
        final a = ahead.first;
        final day = DateTime(a.dueAt.year, a.dueAt.month, a.dueAt.day);
        final inDays = day.difference(today).inDays;
        rows.add(
          _Row(
            label: inDays == 1 ? 'Tomorrow' : _days[a.dueAt.weekday - 1],
            dot: colorOf(a.subjectId),
            title: a.description.isEmpty ? '${nameOf(a.subjectId)} assignment' : a.description,
            trailing: 'Due',
          ),
        );
      }
      if (rows.isEmpty) return const SizedBox.shrink();
    }

    final c = ShellColors.of(context);
    return Material(
      color: c.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: c.text.withValues(alpha: .08)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          // Rows carry their own 8 inside, so the one on now can show its surface.
          padding: const EdgeInsets.fromLTRB(8, 12, 8, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  children: [
                    Text(
                      title,
                      style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w500),
                    ),
                    if (summary != null) ...[
                      const SizedBox(width: 8),
                      Text(
                        summary,
                        style: TextStyle(
                          color: c.muted,
                          fontSize: 12,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                    const Spacer(),
                    Icon(Icons.chevron_right_rounded, size: 20, color: c.muted),
                  ],
                ),
              ),
              const SizedBox(height: 4),
              ...rows,
            ],
          ),
        ),
      ),
    );
  }
}

/// One line: a subject dot, what it is, and when. The class on now sits on
/// a surface step with the red now dot.
class _Row extends StatelessWidget {
  const _Row({
    required this.dot,
    required this.title,
    required this.trailing,
    this.label,
    this.now = false,
    this.past = false,
  });

  final Color dot;
  final String title;
  final String trailing;

  /// When, on a day off ("Tomorrow", "Wed").
  final String? label;
  final bool now, past;

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    const figures = [FontFeature.tabularFigures()];
    return Container(
      height: 28,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: now ? BoxDecoration(color: c.raised, borderRadius: BorderRadius.circular(8)) : null,
      child: Row(
        children: [
          if (label != null)
            SizedBox(
              width: 72,
              child: Text(label!, style: TextStyle(color: c.muted, fontSize: 13)),
            ),
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: past ? c.muted : c.text, fontSize: 13),
            ),
          ),
          if (now) ...[
            Container(
              width: 6,
              height: 6,
              decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Text(
            trailing,
            style: TextStyle(color: now ? c.text : c.muted, fontSize: 12, fontFeatures: figures),
          ),
        ],
      ),
    );
  }
}
