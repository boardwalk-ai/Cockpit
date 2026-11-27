import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../chat/chat_models.dart';
import '../motion.dart';
import '../shell_models.dart';
import '../shell_scope.dart';
import '../shell_theme.dart';
import '../widgets.dart';
import 'chat_background.dart';
import 'chat_input.dart';
import 'message_list.dart';
import 'shell_drawer.dart';

/// Home: the main chat, ChatGPT style. The modules and the chat history are
/// in the drawer; the input is always there; Live (the blue button) opens
/// voice mode with the sphere. A new chat shows today's plan from Organize.
class ShellHomePage extends StatefulWidget {
  const ShellHomePage({super.key});

  @override
  State<ShellHomePage> createState() => _ShellHomePageState();
}

class _ShellHomePageState extends State<ShellHomePage> {
  final _focus = FocusNode();
  final _touch = BackdropTouch();

  @override
  void dispose() {
    _focus.dispose();
    _touch.dispose();
    super.dispose();
  }

  Future<void> _live() async {
    final typing = await context.push<bool>('/voice');
    if (!mounted || typing != true) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _focus.requestFocus());
  }

  /// "Open OctoNotes" opens it; anything else goes to the chat.
  Future<void> _send(String text, ChatAsk ask) async {
    final services = ShellScope.of(context);
    final opened = ask.image != null
        ? null
        : await services.openPlace(context, text, leave: () => _focus.unfocus());
    if (!mounted) return;
    if (opened == null) {
      services.conversation.send(text, ask: ask);
    } else if (opened.startsWith("I couldn't")) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        SnackBar(behavior: SnackBarBehavior.floating, content: Text(opened)),
      );
    }
  }

  /// A suggestion sent as it is: the chosen model, no web, no photo.
  static ChatAsk _askNow(ShellServices s) => ChatAsk(model: s.chatModel.value, effort: s.chatEffort.value);

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    final conversation = services.conversation;
    final c = ShellColors.of(context);

    return Scaffold(
      drawer: const ShellDrawer(),
      body: BackdropListener(
        touch: _touch,
        child: ChatBackdrop(
          touch: _touch,
          child: SafeArea(
            child: ListenableBuilder(
              listenable: conversation,
              builder: (context, _) {
                final empty = conversation.isEmpty && conversation.failure == null;
                return Column(
                  children: [
                    ShellTopBar(
                      title: 'Octopilot',
                      leading: Builder(
                        builder: (context) => ShellIconButton(
                          icon: Icons.menu_rounded,
                          tooltip: 'Menu',
                          onPressed: () => Scaffold.of(context).openDrawer(),
                        ),
                      ),
                      trailing: AnimatedSwitcher(
                        duration: motion(context, const Duration(milliseconds: 300)),
                        transitionBuilder: (child, a) => ScaleTransition(scale: a, child: child),
                        child: empty
                            ? const _AccountButton(key: ValueKey('account'))
                            : ShellIconButton(
                                key: const ValueKey('new'),
                                icon: Icons.edit_square,
                                tooltip: 'New chat',
                                onPressed: conversation.newChat,
                              ),
                      ),
                    ),
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: motion(context, const Duration(milliseconds: 450)),
                        switchInCurve: kShellEase,
                        switchOutCurve: Curves.easeIn,
                        transitionBuilder: (child, a) => FadeTransition(
                          opacity: a,
                          child: ScaleTransition(scale: Tween(begin: 0.97, end: 1.0).animate(a), child: child),
                        ),
                        child: conversation.loading
                            ? Center(key: const ValueKey('loading'), child: BouncingDots(color: c.accent))
                            : empty
                                ? _Welcome(key: const ValueKey('welcome'), onAsk: (t) => _send(t, _askNow(services)))
                                : ShellMessageList(
                                    key: ValueKey(conversation.threadId ?? 'new'),
                                    conversation: conversation,
                                  ),
                      ),
                    ),
                    ShellColumn(
                      child: ChatInputBar(
                        focusNode: _focus,
                        replying: conversation.replying,
                        onSend: _send,
                        onStop: conversation.stop,
                        onLive: _live,
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class _AccountButton extends StatelessWidget {
  const _AccountButton({super.key});

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    return ValueListenableBuilder(
      valueListenable: services.account,
      builder: (context, account, _) => IconButton(
        tooltip: 'Settings',
        onPressed: () => context.push('/settings'),
        icon: ShellAvatar(account: account),
      ),
    );
  }
}

class _Welcome extends StatelessWidget {
  const _Welcome({super.key, required this.onAsk});

  final ValueChanged<String> onAsk;

  static const _ideas = ['Plan my afternoon', 'Quiz me on my notes', 'Explain a topic simply'];

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    final services = ShellScope.of(context);
    final account = services.account;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 24),
          child: ShellColumn(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Reveal(
                  child: ValueListenableBuilder(
                    valueListenable: account,
                    builder: (context, account, _) => Text(
                      _greeting(account),
                      style: TextStyle(color: c.muted, fontSize: 13, fontWeight: FontWeight.w500),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                Reveal(
                  delay: const Duration(milliseconds: 90),
                  child: ShimmerText(
                    'What will you do today?',
                    style: TextStyle(color: c.text, fontSize: 25, fontWeight: FontWeight.w700, height: 1.2, letterSpacing: -0.4),
                  ),
                ),
                if (services.homeCard != null) ...[
                  const SizedBox(height: 18),
                  Reveal(delay: const Duration(milliseconds: 180), child: services.homeCard!(context)),
                ],
                const SizedBox(height: 14),
                Reveal(
                  delay: const Duration(milliseconds: 260),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final idea in _ideas)
                        Pressable(
                          scale: .95,
                          onTap: () => onAsk(idea),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                            decoration: BoxDecoration(
                              color: c.surface.withValues(alpha: .85),
                              borderRadius: BorderRadius.circular(99),
                              border: Border.all(color: c.border),
                            ),
                            child: Text(idea, style: TextStyle(color: c.text, fontSize: 12.5)),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  static String _greeting(ShellAccount? account) {
    final hour = DateTime.now().hour;
    final part = hour < 12
        ? 'Good morning'
        : hour < 18
        ? 'Good afternoon'
        : 'Good evening';
    final first = account?.name.trim().split(RegExp(r'\s+')).first;
    return first == null || first.isEmpty ? part : '$part, $first';
  }
}

/// Text with a slow band of light sweeping across it.
class ShimmerText extends StatefulWidget {
  const ShimmerText(this.text, {super.key, required this.style});

  final String text;
  final TextStyle style;

  @override
  State<ShimmerText> createState() => _ShimmerTextState();
}

class _ShimmerTextState extends State<ShimmerText>
    with SingleTickerProviderStateMixin {
  late final _c = AnimationController(
    vsync: this,
    duration: motion(context, const Duration(milliseconds: 3600)),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    final text = Text(
      widget.text,
      textAlign: TextAlign.center,
      style: widget.style,
    );
    if (reduceMotion(context)) return text;
    return AnimatedBuilder(
      animation: _c,
      builder: (context, child) {
        final x = -1.5 + _c.value * 4;
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (rect) => LinearGradient(
            begin: Alignment(x - 1, -0.3),
            end: Alignment(x + 1, 0.3),
            colors: [c.text, c.accent, const Color(0xFFFF8A5B), c.text],
            stops: const [0.3, 0.48, 0.55, 0.7],
          ).createShader(rect),
          child: child,
        );
      },
      child: text,
    );
  }
}
