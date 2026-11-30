import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../chat/chat_models.dart';
import '../motion.dart';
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
                            ? Center(
                                key: const ValueKey('loading'),
                                child: SizedBox.square(
                                  dimension: 20,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: c.muted),
                                ),
                              )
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

  /// Things a student asks here, each one a module's job.
  static const _ideas = ['Quiz me on my notes', "Plan today's study", 'Start a slide deck'];

  static const _days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  static const _months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];

  /// "Tuesday, 1 December": the day is the title, not a greeting.
  static String _today(DateTime d) => '${_days[d.weekday - 1]}, ${d.day} ${_months[d.month - 1]}';

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    final services = ShellScope.of(context);
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 24),
          child: ShellColumn(
            child: Padding(
              // A little above the middle: the optical centre.
              padding: const EdgeInsets.only(bottom: 40),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Reveal(
                    child: Text(
                      _today(DateTime.now()),
                      style: TextStyle(color: c.text, fontSize: 24, fontWeight: FontWeight.w500, height: 1.2),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Reveal(
                    delay: const Duration(milliseconds: 60),
                    child: Text(
                      'Ask about your notes, studios and classes',
                      style: TextStyle(color: c.muted, fontSize: 13, height: 1.4),
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (services.homeCard != null) ...[
                    Reveal(delay: const Duration(milliseconds: 120), child: services.homeCard!(context)),
                    const SizedBox(height: 16),
                  ],
                  Reveal(
                    delay: const Duration(milliseconds: 180),
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [for (final idea in _ideas) _Idea(text: idea, onTap: () => onAsk(idea))],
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

/// A suggestion: a quiet pill, sent as it is.
class _Idea extends StatelessWidget {
  const _Idea({required this.text, required this.onTap});

  final String text;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    return Material(
      color: c.surface,
      shape: StadiumBorder(side: BorderSide(color: c.text.withValues(alpha: .08))),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Text(text, style: TextStyle(color: c.text, fontSize: 13, height: 1.4)),
        ),
      ),
    );
  }
}
