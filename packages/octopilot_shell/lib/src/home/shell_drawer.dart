import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../chat/main_chat.dart';
import '../shell_scope.dart';
import '../shell_theme.dart';
import '../widgets.dart';

/// The menu: every module, one item each, then the main chat's history
/// (module chats are not here).
class ShellDrawer extends StatefulWidget {
  const ShellDrawer({super.key});

  @override
  State<ShellDrawer> createState() => _ShellDrawerState();
}

class _ShellDrawerState extends State<ShellDrawer> {
  var _query = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ShellScope.of(context).chat.refresh();
    });
  }

  @override
  Widget build(BuildContext context) {
    final services = ShellScope.of(context);
    final conversation = services.conversation;
    final c = ShellColors.of(context);

    void close() => Navigator.of(context).pop();

    // Opened over a module (Guided Generation has this menu too): a chat
    // shows on Home, so go there.
    void toChat() {
      close();
      final router = GoRouter.maybeOf(context);
      if (router != null && router.routerDelegate.currentConfiguration.uri.path != '/') router.go('/');
    }

    final current = services.currentModule.value;
    return Drawer(
      backgroundColor: c.surface,
      width: 300,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.horizontal(right: Radius.circular(24)),
      ),
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Everything starts on one line, 20 from the edge: the list's 8
            // plus each row's 12.
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 8, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Octopilot',
                      style: TextStyle(color: c.text, fontSize: 18, fontWeight: FontWeight.w500),
                    ),
                  ),
                  IconButton(
                    tooltip: 'New chat',
                    icon: Icon(Icons.edit_outlined, size: 20, color: c.text),
                    onPressed: () {
                      conversation.newChat();
                      toChat();
                    },
                  ),
                ],
              ),
            ),
            Expanded(
              child: ValueListenableBuilder(
                valueListenable: services.chat.threads,
                builder: (context, threads, _) {
                  final q = _query.toLowerCase();
                  final shown = [
                    for (final t in threads)
                      if (q.isEmpty || t.title.toLowerCase().contains(q)) t,
                  ];
                  final modules = [
                    for (final m in services.modules)
                      if (m.path != null) m,
                  ];
                  return ListenableBuilder(
                    listenable: conversation,
                    builder: (context, _) => ListView(
                      padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                      children: [
                        for (final m in modules)
                          _NavRow(
                            key: ValueKey('module-${m.id}'),
                            icon: m.icon,
                            label: m.title,
                            selected: current == m.id,
                            onTap: () {
                              close();
                              services.openModule(context, m);
                            },
                          ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 24, 12, 8),
                          child: Text(
                            'History',
                            style: TextStyle(color: c.muted, fontSize: 12, fontWeight: FontWeight.w500),
                          ),
                        ),
                        TextField(
                            onChanged: (q) => setState(() => _query = q.trim()),
                            style: TextStyle(color: c.text, fontSize: 13),
                            cursorColor: c.accent,
                            decoration: InputDecoration(
                              isDense: true,
                              // 36 tall: 13px text and 8 above and below.
                              contentPadding: const EdgeInsets.symmetric(vertical: 10),
                              hintText: 'Search chats',
                              hintStyle: TextStyle(color: c.hint, fontSize: 13),
                              prefixIcon: Icon(Icons.search_rounded, size: 18, color: c.hint),
                              prefixIconConstraints: const BoxConstraints(minWidth: 40),
                              filled: true,
                              fillColor: c.raised,
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide.none,
                              ),
                            ),
                          ),
                        const SizedBox(height: 8),
                        if (shown.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                            child: Text(
                              threads.isEmpty ? 'Your chats show up here' : 'No chats match "$_query"',
                              style: TextStyle(color: c.hint, fontSize: 13),
                            ),
                          ),
                        for (final thread in shown)
                          _ThreadTile(
                            key: ValueKey(thread.id),
                            thread: thread,
                            selected: thread.id == conversation.threadId,
                            onOpen: () {
                              conversation.open(thread.id);
                              toChat();
                            },
                          ),
                      ],
                    ),
                  );
                },
              ),
            ),
            Divider(height: 1, color: c.text.withValues(alpha: .08)),
            ValueListenableBuilder(
              valueListenable: services.account,
              builder: (context, account, _) => InkWell(
                onTap: () {
                  close();
                  context.push('/settings');
                },
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Row(
                    children: [
                      ShellAvatar(account: account, size: 36),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              account?.name ?? 'Account',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: c.text, fontSize: 14, fontWeight: FontWeight.w500),
                            ),
                            if (account?.credits != null)
                              Text(
                                '${formatCredits(account!.credits!)} OctoCredits',
                                style: TextStyle(
                                  color: c.muted,
                                  fontSize: 12,
                                  fontFeatures: const [FontFeature.tabularFigures()],
                                ),
                              ),
                          ],
                        ),
                      ),
                      Icon(Icons.settings_outlined, size: 20, color: c.muted, semanticLabel: 'Settings'),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A module in the menu: one height, one icon column, one label line. The
/// module on screen sits on a surface step (no accent: the menu stays quiet).
class _NavRow extends StatelessWidget {
  const _NavRow({super.key, required this.icon, required this.label, required this.selected, required this.onTap});

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? c.raised : Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: selected ? BorderSide(color: c.text.withValues(alpha: .08)) : BorderSide.none,
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Semantics(
            selected: selected,
            button: true,
            child: SizedBox(
              height: 40,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Row(
                  children: [
                    SizedBox(width: 20, child: Icon(icon, size: 20, color: selected ? c.text : c.muted)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: c.text,
                          fontSize: 14,
                          fontWeight: selected ? FontWeight.w500 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ThreadTile extends StatelessWidget {
  const _ThreadTile({
    super.key,
    required this.thread,
    required this.selected,
    required this.onOpen,
  });

  final ChatThread thread;
  final bool selected;
  final VoidCallback onOpen;

  Future<void> _menu(BuildContext context) async {
    final services = ShellScope.of(context);
    final c = ShellColors.of(context);
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: c.surface,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(Icons.drive_file_rename_outline, color: c.text),
              title: Text('Rename', style: TextStyle(color: c.text)),
              onTap: () => Navigator.pop(context, 'rename'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline, color: c.accent),
              title: Text('Delete', style: TextStyle(color: c.accent)),
              onTap: () => Navigator.pop(context, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!context.mounted) return;
    switch (action) {
      case 'rename':
        final title = await _askTitle(context, thread.title);
        if (title != null && title.isNotEmpty) {
          await services.chat.rename(thread.id, title);
        }
      case 'delete':
        if (await _confirmDelete(context)) {
          if (services.conversation.threadId == thread.id) {
            services.conversation.newChat();
          }
          await services.chat.delete(thread.id);
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? c.raised : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onOpen,
          onLongPress: () => _menu(context),
          child: SizedBox(
            height: 36,
            child: Row(
              children: [
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    thread.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: selected ? c.text : c.muted, fontSize: 13),
                  ),
                ),
                IconButton(
                  tooltip: 'Chat options',
                  visualDensity: VisualDensity.compact,
                  icon: Icon(Icons.more_horiz_rounded, size: 18, color: c.hint),
                  onPressed: () => _menu(context),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Future<String?> _askTitle(BuildContext context, String current) =>
    showDialog<String>(
      context: context,
      builder: (context) => _RenameDialog(current: current),
    );

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.current});

  final String current;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final _text = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = ShellColors.of(context);
    return AlertDialog(
      backgroundColor: c.surface,
      title: Text('Rename chat', style: TextStyle(color: c.text)),
      content: TextField(
        controller: _text,
        autofocus: true,
        style: TextStyle(color: c.text),
        cursorColor: c.accent,
        onSubmitted: (v) => Navigator.pop(context, v.trim()),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text('Cancel', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, _text.text.trim()),
          child: Text('Save', style: TextStyle(color: c.accent)),
        ),
      ],
    );
  }
}

Future<bool> _confirmDelete(BuildContext context) async {
  final c = ShellColors.of(context);
  final yes = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      backgroundColor: c.surface,
      title: Text('Delete chat?', style: TextStyle(color: c.text)),
      content: Text(
        "This chat is deleted for good. You can't undo this.",
        style: TextStyle(color: c.muted),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: c.muted)),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text('Delete', style: TextStyle(color: c.accent)),
        ),
      ],
    ),
  );
  return yes ?? false;
}
