import 'package:flutter/material.dart';

import '../chat/chat_controller.dart';
import '../chat/main_chat.dart';
import '../motion.dart';
import '../shell_theme.dart';
import '../widgets.dart';

/// The open conversation. Follows the reply as it streams.
class ShellMessageList extends StatefulWidget {
  const ShellMessageList({super.key, required this.conversation});

  final ChatController conversation;

  @override
  State<ShellMessageList> createState() => _ShellMessageListState();
}

class _ShellMessageListState extends State<ShellMessageList> {
  final _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.conversation.addListener(_follow);
    _follow();
  }

  @override
  void didUpdateWidget(ShellMessageList old) {
    super.didUpdateWidget(old);
    if (old.conversation != widget.conversation) {
      old.conversation.removeListener(_follow);
      widget.conversation.addListener(_follow);
    }
  }

  @override
  void dispose() {
    widget.conversation.removeListener(_follow);
    _scroll.dispose();
    super.dispose();
  }

  void _follow() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  @override
  Widget build(BuildContext context) {
    final conversation = widget.conversation;
    final streaming = conversation.streaming;
    final failure = conversation.failure;
    final c = ShellColors.of(context);
    return ListView(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        for (final (i, message) in conversation.messages.indexed)
          ShellColumn(
            key: ValueKey(i),
            // A finished reply was already streamed in; only the user's
            // own messages fly in.
            child: message.role == ChatRole.user
                ? Reveal(
                    offset: const Offset(0.08, 0.3),
                    child: _Bubble(message),
                  )
                : _Bubble(message),
          ),
        if (streaming != null)
          ShellColumn(
            child: streaming.isEmpty
                ? const _Thinking()
                : _Bubble(ChatMessage(ChatRole.assistant, streaming)),
          ),
        if (failure != null)
          ShellColumn(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                failure.message,
                style: TextStyle(color: c.accent, fontSize: 12),
              ),
            ),
          ),
      ],
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble(this.message);

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    final text = TextStyle(color: c.text, fontSize: 13, height: 1.55);
    if (message.role == ChatRole.assistant) {
      // A soft panel keeps the answer readable over a doodle background.
      return Container(
        margin: const EdgeInsets.symmetric(vertical: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: c.background.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(18),
        ),
        child: SelectableText(message.text, style: text),
      );
    }
    final image = message.image;
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (image != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: Image.memory(image.bytes, width: 180, height: 180, fit: BoxFit.cover, semanticLabel: 'Your photo'),
                ),
              ),
            Container(
              margin: const EdgeInsets.symmetric(vertical: 8),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: c.raised,
                borderRadius: BorderRadius.circular(20),
              ),
              child: SelectableText(message.text, style: text),
            ),
          ],
        ),
      ),
    );
  }
}

class _Thinking extends StatelessWidget {
  const _Thinking();

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Align(
        alignment: Alignment.centerLeft,
        child: BouncingDots(color: c.accent),
      ),
    );
  }
}
