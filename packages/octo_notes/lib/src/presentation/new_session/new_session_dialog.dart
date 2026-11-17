import 'package:flutter/material.dart';

import '../../theme/octo_notes_theme.dart';
import 'pc_new_session.dart';

/// New session on a computer: [PcNewSession] as a centred dialog.
/// [phone]: start with my phone as the recorder. [courseId] picks the course.
Future<void> showNewSessionDialog(BuildContext context, {bool phone = false, String? courseId}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close',
    barrierColor: Colors.black.withValues(alpha: 0.55),
    transitionDuration: const Duration(milliseconds: 520),
    // Rises and settles, slowly.
    transitionBuilder: (_, a, _, child) {
      final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: t,
        child: SlideTransition(
          position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(t),
          child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(t), child: child),
        ),
      );
    },
    pageBuilder: (dialogContext, _, _) => OctoNotesTheme.wrap(
      context: context,
      child: _NewSessionDialog(phone: phone, courseId: courseId),
    ),
  );
}

class _NewSessionDialog extends StatefulWidget {
  const _NewSessionDialog({required this.phone, this.courseId});
  final bool phone;
  final String? courseId;

  @override
  State<_NewSessionDialog> createState() => _NewSessionDialogState();
}

class _NewSessionDialogState extends State<_NewSessionDialog> {
  final _scroll = ScrollController();

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: 880, maxHeight: size.height * 0.9 < 820 ? size.height * 0.9 : 820),
          child: Material(
            type: MaterialType.transparency,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                boxShadow: const [BoxShadow(color: Color(0x66000000), blurRadius: 60, offset: Offset(0, 24))],
              ),
              child: PcNewSession(scroll: _scroll, courseId: widget.courseId, phone: widget.phone),
            ),
          ),
        ),
      ),
    );
  }
}
