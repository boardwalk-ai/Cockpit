import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'entries.dart';

/// The message box: add files, type, send; Stop while the designer works.
class Composer extends StatefulWidget {
  const Composer({
    super.key,
    required this.controller,
    required this.hint,
    required this.running,
    required this.onSend,
    required this.onStop,
    required this.onAttach,
    this.attachments = const [],
    this.onRemove,
    this.focusNode,
  });

  final TextEditingController controller;
  final String hint;
  final bool running;
  final VoidCallback onSend;
  final VoidCallback onStop;
  final VoidCallback onAttach;
  final List<Attachment> attachments;
  final ValueChanged<Attachment>? onRemove;
  final FocusNode? focusNode;

  @override
  State<Composer> createState() => _ComposerState();
}

class _ComposerState extends State<Composer> {
  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
  }

  @override
  void didUpdateWidget(Composer old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_changed);
      widget.controller.addListener(_changed);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  void _changed() => setState(() {});

  bool get _canSend => widget.controller.text.trim().isNotEmpty || widget.attachments.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final dur = OsMotion.of(context, OsMotion.medium2);
    final action = _canSend
        ? IconButton.filled(
            key: const ValueKey('send'),
            tooltip: 'Send',
            onPressed: () {
              OsHaptics.send();
              widget.onSend();
            },
            icon: const Icon(Icons.arrow_upward_rounded),
          )
        : widget.running
            ? IconButton.outlined(
                key: const ValueKey('stop'),
                tooltip: 'Stop',
                onPressed: () {
                  OsHaptics.select();
                  widget.onStop();
                },
                icon: const Icon(Icons.stop_rounded),
              )
            : IconButton.filled(key: const ValueKey('idle'), tooltip: 'Send', onPressed: null, icon: const Icon(Icons.arrow_upward_rounded));

    return Container(
      decoration: BoxDecoration(color: c.surfaceContainerHigh, borderRadius: BorderRadius.circular(OsShape.xl)),
      padding: const EdgeInsets.fromLTRB(6, 6, 6, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: dur,
            curve: OsMotion.emphasized,
            alignment: Alignment.bottomLeft,
            child: widget.attachments.isEmpty
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(8, 4, 8, 6),
                    child: Wrap(spacing: 6, runSpacing: 6, children: [
                      for (final a in widget.attachments)
                        InputChip(
                          avatar: Icon(attachmentIcon(a.kind), size: 18),
                          label: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 160), child: Text(a.name, overflow: TextOverflow.ellipsis)),
                          onDeleted: widget.onRemove == null ? null : () => widget.onRemove!(a),
                        ),
                    ]),
                  ),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              IconButton(tooltip: 'Add a file', onPressed: widget.onAttach, icon: const Icon(Icons.add_rounded)),
              Expanded(
                child: TextField(
                  controller: widget.controller,
                  focusNode: widget.focusNode,
                  minLines: 1,
                  maxLines: 5,
                  textCapitalization: TextCapitalization.sentences,
                  style: t.bodyLarge,
                  decoration: InputDecoration(
                    hintText: widget.hint,
                    hintStyle: t.bodyLarge?.copyWith(color: c.onSurfaceVariant),
                    border: InputBorder.none,
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 12),
                  ),
                ),
              ),
              AnimatedSwitcher(
                duration: dur,
                transitionBuilder: (child, a) => ScaleTransition(
                  scale: CurvedAnimation(parent: a, curve: OsMotion.pop),
                  child: RotationTransition(turns: Tween(begin: -0.1, end: 0.0).animate(a), child: child),
                ),
                child: action,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
