import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:octo_notes/octo_notes.dart';
import 'package:octopilot_shell/octopilot_shell.dart';

/// Home's "today" card: today's classes and what's due, from the Backpack.
/// Shows nothing when signed out, still loading, or the day is empty.
class TodayCard extends ConsumerWidget {
  const TodayCard({super.key, required this.onOpen});

  /// Opens the Backpack.
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final home = ref.watch(backpackProvider).value;
    if (home == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final classes = home.classesOn(now.weekday);
    final due = home.dueOn(now);
    if (classes.isEmpty && due.isEmpty) return const SizedBox.shrink();
    final c = ShellColors.of(context);

    Widget row(Color dot, String title, String trailing) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dot, shape: BoxShape.circle),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: c.text, fontSize: 13.5),
            ),
          ),
          Text(trailing, style: TextStyle(color: c.muted, fontSize: 12)),
        ],
      ),
    );

    return Material(
      color: c.surface.withValues(alpha: .88),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(color: c.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.backpack_outlined, size: 18, color: c.accent),
                  const SizedBox(width: 8),
                  Text(
                    'Today',
                    style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Icon(Icons.chevron_right_rounded, size: 20, color: c.muted),
                ],
              ),
              const SizedBox(height: 6),
              for (final k in classes.take(3))
                row(
                  home.subject(k.subjectId)?.color ?? c.accent,
                  home.subject(k.subjectId)?.name ?? 'Class',
                  clockOf(k.startMin),
                ),
              for (final a in due.take(3))
                row(
                  home.subject(a.subjectId)?.color ?? c.accent,
                  a.description.isEmpty ? 'Assignment' : a.description,
                  'Due ${clockOf(a.dueAt.hour * 60 + a.dueAt.minute)}',
                ),
            ],
          ),
        ),
      ),
    );
  }
}
