import 'package:flutter/material.dart';

import '../chat/chat_models.dart';
import '../motion.dart';
import '../shell_scope.dart';
import '../shell_theme.dart';

/// The blue of the Live button (talking with Octopilot).
const liveBlue = Color(0xFF2F6FEB);

/// The chat's input, ChatGPT style: the message on top; underneath, a photo,
/// web search (for this message only), the model and its thinking level,
/// dictation, and Live (the blue button) or Send.
class ChatInputBar extends StatefulWidget {
  const ChatInputBar({
    super.key,
    required this.replying,
    required this.onSend,
    required this.onStop,
    required this.onLive,
    this.focusNode,
  });

  final bool replying;
  final void Function(String text, ChatAsk ask) onSend;
  final VoidCallback onStop;

  /// Talk with Octopilot (the sphere).
  final VoidCallback onLive;
  final FocusNode? focusNode;

  @override
  State<ChatInputBar> createState() => _ChatInputBarState();
}

class _ChatInputBarState extends State<ChatInputBar> {
  final _text = TextEditingController();
  ChatImage? _image;
  bool _dictating = false;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  bool get _hasText => _text.text.trim().isNotEmpty;

  void _send() {
    final services = ShellScope.of(context);
    final text = _text.text.trim();
    if (widget.replying || (text.isEmpty && _image == null)) return;
    Haptics.tap();
    widget.onSend(
      text.isEmpty ? 'What is in this picture?' : text,
      ChatAsk(
        model: services.chatModel.value,
        effort: services.chatEffort.value,
        web: services.chatWeb.value,
        image: _image,
      ),
    );
    _text.clear();
    setState(() => _image = null);
    // Web search is for the message it was turned on for.
    services.chatWeb.value = false;
  }

  Future<void> _pick() async {
    final pick = ShellScope.of(context).pickImage;
    if (pick == null) return;
    final image = await pick(context);
    if (image != null && mounted) setState(() => _image = image);
  }

  Future<void> _dictate() async {
    final voice = ShellScope.of(context).voice;
    if (_dictating) {
      voice.finishListening();
      return;
    }
    Haptics.tap();
    setState(() => _dictating = true);
    final before = _text.text;
    String join(String said) => before.trim().isEmpty ? said : '${before.trimRight()} $said';
    try {
      final said = await voice.listen(
        onPartial: (p) {
          if (mounted) _text.text = join(p);
        },
        onLevel: (_) {},
      );
      if (mounted && said != null && said.trim().isNotEmpty) _text.text = join(said.trim());
    } on Object {
      // The microphone wasn't available; the text stays as it was.
    } finally {
      if (mounted) setState(() => _dictating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    final c = ShellColors.of(context);
    final focused = widget.focusNode?.hasFocus ?? false;
    final canSend = _hasText || _image != null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      child: AnimatedContainer(
        duration: motion(context, const Duration(milliseconds: 260)),
        padding: const EdgeInsets.fromLTRB(8, 6, 8, 8),
        decoration: BoxDecoration(
          color: c.surface.withValues(alpha: 0.95),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(color: focused ? c.accent.withValues(alpha: 0.5) : c.border),
          boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.14), blurRadius: 24, offset: const Offset(0, 8))],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AnimatedSize(
              duration: motion(context, const Duration(milliseconds: 300)),
              curve: kShellEase,
              alignment: Alignment.topLeft,
              child: _image == null
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(6, 2, 6, 4),
                      child: Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: Image.memory(_image!.bytes, width: 56, height: 56, fit: BoxFit.cover),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: 'Remove photo',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => setState(() => _image = null),
                            icon: Icon(Icons.close_rounded, color: c.muted, size: 18),
                          ),
                        ],
                      ),
                    ),
            ),
            Focus(
              onFocusChange: (_) => setState(() {}),
              child: TextField(
                controller: _text,
                focusNode: widget.focusNode,
                minLines: 1,
                maxLines: 6,
                textInputAction: TextInputAction.newline,
                style: TextStyle(color: c.text, fontSize: 14, height: 1.4),
                cursorColor: c.accent,
                decoration: InputDecoration(
                  hintText: _dictating ? 'Listening…' : 'Ask anything',
                  hintStyle: TextStyle(color: c.hint),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.fromLTRB(8, 8, 8, 10),
                ),
              ),
            ),
            Row(
              children: [
                if (services.pickImage != null)
                  _Round(icon: Icons.add_rounded, tooltip: 'Add a photo', onTap: _pick, color: c.raised, iconColor: c.text),
                const SizedBox(width: 6),
                ValueListenableBuilder(
                  valueListenable: services.chatWeb,
                  builder: (context, web, _) => Semantics(
                    button: true,
                    toggled: web,
                    label: 'Search the web',
                    excludeSemantics: true,
                    child: Tooltip(
                      message: web ? 'Web search on for this message' : 'Search the web',
                      child: Pressable(
                        scale: .92,
                        onTap: () {
                          Haptics.tap();
                          services.chatWeb.value = !web;
                        },
                        child: AnimatedContainer(
                          duration: motion(context, const Duration(milliseconds: 250)),
                          height: 34,
                          padding: EdgeInsets.symmetric(horizontal: web ? 10 : 8),
                          decoration: BoxDecoration(
                            color: web ? liveBlue.withValues(alpha: .18) : Colors.transparent,
                            borderRadius: BorderRadius.circular(99),
                            border: Border.all(color: web ? liveBlue.withValues(alpha: .6) : c.border),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.public_rounded, size: 17, color: web ? const Color(0xFF7FA8FF) : c.muted),
                              if (web) ...[
                                const SizedBox(width: 4),
                                const Text('Web', style: TextStyle(color: Color(0xFF7FA8FF), fontSize: 12, fontWeight: FontWeight.w600)),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                const Spacer(),
                const _ModelButton(),
                _Round(
                  icon: _dictating ? Icons.stop_rounded : Icons.mic_none_rounded,
                  tooltip: _dictating ? 'Stop dictating' : 'Dictate',
                  onTap: _dictate,
                  color: _dictating ? c.accent.withValues(alpha: .2) : Colors.transparent,
                  iconColor: _dictating ? c.accent : c.text,
                ),
                const SizedBox(width: 4),
                AnimatedSwitcher(
                  duration: motion(context, const Duration(milliseconds: 240)),
                  transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                  child: widget.replying
                      ? _Round(
                          key: const ValueKey('stop'),
                          icon: Icons.stop_rounded,
                          tooltip: 'Stop',
                          onTap: widget.onStop,
                          color: c.text,
                          iconColor: c.background,
                          size: 40,
                        )
                      : canSend
                          ? _Round(
                              key: const ValueKey('send'),
                              icon: Icons.arrow_upward_rounded,
                              tooltip: 'Send',
                              onTap: _send,
                              color: c.accent,
                              iconColor: c.onAccent,
                              size: 40,
                            )
                          : _Round(
                              key: const ValueKey('live'),
                              icon: Icons.graphic_eq_rounded,
                              tooltip: 'Talk live',
                              onTap: () {
                                Haptics.tap();
                                widget.onLive();
                              },
                              color: liveBlue,
                              iconColor: Colors.white,
                              size: 40,
                            ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Round extends StatelessWidget {
  const _Round({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    required this.color,
    required this.iconColor,
    this.size = 34,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final Color color;
  final Color iconColor;
  final double size;

  @override
  Widget build(BuildContext context) => Tooltip(
        message: tooltip,
        child: Semantics(
          button: true,
          label: tooltip,
          excludeSemantics: true,
          child: Pressable(
            scale: .88,
            onTap: onTap,
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
              child: Icon(icon, color: iconColor, size: size * .52),
            ),
          ),
        ),
      );
}

/// "GPT-6 Luna  High": opens the model sheet.
class _ModelButton extends StatelessWidget {
  const _ModelButton();

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    final c = ShellColors.of(context);
    return ListenableBuilder(
      listenable: Listenable.merge([services.chatModel, services.chatEffort]),
      builder: (context, _) {
        final m = chatModelById(services.chatModel.value);
        return Semantics(
          button: true,
          label: 'Model: ${m.name}${m.thinks ? ', ${effortLabel(services.chatEffort.value)} thinking' : ''}',
          excludeSemantics: true,
          child: Pressable(
            scale: .94,
            onTap: () => showModelSheet(context),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 120),
                    child: Text(
                      m.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: c.text, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (m.thinks) ...[
                    const SizedBox(width: 5),
                    Text(effortLabel(services.chatEffort.value), style: TextStyle(color: c.hint, fontSize: 13)),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

/// The models, family by family, and the thinking level.
Future<void> showModelSheet(BuildContext context) {
  final c = ShellColors.of(context);
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: c.surface,
    showDragHandle: true,
    builder: (context) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: .8,
      maxChildSize: .95,
      builder: (context, scroll) => _ModelSheet(scroll: scroll),
    ),
  );
}

class _ModelSheet extends StatelessWidget {
  const _ModelSheet({required this.scroll});
  final ScrollController scroll;

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    final c = ShellColors.of(context);
    final families = <String>[];
    for (final m in chatModels) {
      if (!families.contains(m.family)) families.add(m.family);
    }
    return ListenableBuilder(
      listenable: Listenable.merge([services.chatModel, services.chatEffort]),
      builder: (context, _) {
        final current = chatModelById(services.chatModel.value);
        return ListView(
          controller: scroll,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          children: [
            Row(
              children: [
                Expanded(child: Text('Model', style: TextStyle(color: c.text, fontSize: 18, fontWeight: FontWeight.w600))),
                Icon(Icons.visibility_outlined, size: 15, color: c.muted),
                const SizedBox(width: 4),
                Text('All read photos', style: TextStyle(color: c.muted, fontSize: 11.5)),
              ],
            ),
            if (current.thinks) ...[
              const SizedBox(height: 14),
              Text('THINKING', style: TextStyle(color: c.muted, fontSize: 11, letterSpacing: 1)),
              const SizedBox(height: 6),
              SegmentedButton<String>(
                showSelectedIcon: false,
                segments: [for (final e in chatEfforts) ButtonSegment(value: e, label: Text(effortLabel(e)))],
                selected: {services.chatEffort.value},
                onSelectionChanged: (s) => services.setChatPref('effort', s.first),
              ),
            ],
            for (final f in families) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 16, 4, 4),
                child: Text(f.toUpperCase(), style: TextStyle(color: c.muted, fontSize: 11, letterSpacing: 1)),
              ),
              for (final m in chatModels.where((m) => m.family == f))
                _ModelRow(
                  model: m,
                  selected: m.id == current.id,
                  onTap: () {
                    Haptics.tap();
                    services.setChatPref('model', m.id);
                    Future<void>.delayed(const Duration(milliseconds: 220), () {
                      if (context.mounted) Navigator.of(context).maybePop();
                    });
                  },
                ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 14, 4, 0),
              child: Text('● to ●●●● : how much each model costs to run, from least to most.',
                  style: TextStyle(color: c.hint, fontSize: 11)),
            ),
          ],
        );
      },
    );
  }
}

class _ModelRow extends StatelessWidget {
  const _ModelRow({required this.model, required this.selected, required this.onTap});
  final ChatModelInfo model;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    final mark = chatFamilyColors[model.family] ?? c.raised;
    return Semantics(
      button: true,
      selected: selected,
      label: model.name,
      excludeSemantics: true,
      child: Pressable(
        scale: .98,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? liveBlue.withValues(alpha: .16) : Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            children: [
              Container(
                width: 30,
                height: 30,
                alignment: Alignment.center,
                decoration: BoxDecoration(color: mark, borderRadius: BorderRadius.circular(9)),
                child: Text(model.family[0], style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700)),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(model.name, style: TextStyle(color: c.text, fontSize: 14)),
                    Text(model.blurb, style: TextStyle(color: c.muted, fontSize: 11.5)),
                  ],
                ),
              ),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: '●' * model.tier, style: TextStyle(color: c.muted)),
                  TextSpan(text: '●' * (4 - model.tier), style: TextStyle(color: c.muted.withValues(alpha: .25))),
                ]),
                style: const TextStyle(fontSize: 10),
              ),
              const SizedBox(width: 8),
              AnimatedOpacity(
                opacity: selected ? 1 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Icons.check_rounded, color: Color(0xFF7FA8FF), size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
