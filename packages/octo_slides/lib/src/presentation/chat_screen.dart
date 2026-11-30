import 'package:flutter/material.dart';

import '../application/chat_controller.dart';
import '../data/models.dart';
import '../data/octo_slides_repository.dart';
import '../guided/slides_chrome.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'attach_sheet.dart';
import 'composer.dart';
import 'empty_state.dart';
import 'entries.dart';
import 'motion.dart';

/// What the host does with a finished file (save it, share it). Null: the
/// screen says the file is not available yet.
typedef DeckFileAction = Future<void> Function(BuildContext context, DeckFile file, {required bool share});

/// The designer chat. With no [deckId] it opens empty, ready for a new deck.
class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key, required this.repository, this.deckId, this.onOpenDecks, this.onOpenDeck, this.onFile, this.onGuided});

  final OctoSlidesRepository repository;
  final String? deckId;
  final VoidCallback? onOpenDecks;
  final ValueChanged<String>? onOpenDeck;
  final DeckFileAction? onFile;

  /// Opens guided slides (plan, script, then the deck); null hides it.
  final VoidCallback? onGuided;

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}

class _ChatScreenState extends State<ChatScreen> {
  late final _chat = ChatController(widget.repository, deckId: widget.deckId);
  final _text = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  var _attachments = <Attachment>[];
  DeckSummary? _inProgress;
  var _count = 0;

  @override
  void initState() {
    super.initState();
    _chat.addListener(_changed);
    if (widget.deckId == null) _loadInProgress();
  }

  Future<void> _loadInProgress() async {
    try {
      final decks = await widget.repository.decks();
      final busy = decks.where((d) => d.status == DeckStatus.designing || d.status == DeckStatus.waiting).firstOrNull;
      if (mounted) setState(() => _inProgress = busy);
    } catch (_) {
      // the card is a shortcut; without it the screen still works
    }
  }

  void _changed() {
    setState(() {});
    if (_chat.entries.length != _count) {
      _count = _chat.entries.length;
      _follow();
    } else {
      _follow(onlyIfNear: true);
    }
  }

  /// Keeps the newest message in view, smoothly.
  void _follow({bool onlyIfNear = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final p = _scroll.position;
      if (onlyIfNear && p.maxScrollExtent - p.pixels > 160) return;
      final reduced = MediaQuery.maybeDisableAnimationsOf(context) == true;
      if (reduced) {
        _scroll.jumpTo(p.maxScrollExtent);
      } else {
        _scroll.animateTo(p.maxScrollExtent, duration: OsMotion.long2, curve: OsMotion.emphasizedDecelerate);
      }
    });
  }

  @override
  void dispose() {
    _chat.removeListener(_changed);
    _chat.dispose();
    _text.dispose();
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _text.text;
    final files = _attachments;
    if (text.trim().isEmpty && files.isEmpty) return;
    _text.clear();
    setState(() => _attachments = []);
    await _chat.send(text.trim().isEmpty ? 'Make a deck from ${files.first.name}' : text, attachments: files);
  }

  Future<void> _attach() async {
    _focus.unfocus();
    final picked = await showAttachSheet(context);
    if (picked.isNotEmpty) setState(() => _attachments = [..._attachments, ...picked]);
  }

  void _starter(Starter s) {
    _text.text = s.text;
    _text.selection = TextSelection.collapsed(offset: s.text.length);
    _focus.requestFocus();
  }

  Future<void> _file({required bool share}) async {
    final id = _chat.deckId;
    if (id == null) return;
    final messenger = ScaffoldMessenger.of(context);
    final action = widget.onFile;
    if (action == null) {
      messenger.showSnackBar(const SnackBar(content: Text('The file arrives once OctoSlides is connected to its server.')));
      return;
    }
    try {
      final file = await widget.repository.file(id);
      if (!mounted) return;
      await action(context, file, share: share);
    } catch (_) {
      OsHaptics.error();
      messenger.showSnackBar(const SnackBar(content: Text('Could not get the file. Check your connection and try again.')));
    }
  }

  String get _hint {
    if (_chat.openQuestion != null) return 'Your answer';
    if (_chat.isEmpty) return 'Describe your deck';
    if (_chat.running) return 'Add to the request';
    return 'Ask for a change';
  }

  Widget _entry(ChatEntry e, int index) {
    final last = index == _chat.entries.length - 1;
    final child = switch (e) {
      UserEntry() => UserBubble(text: e.text, attachments: e.attachments),
      DesignerEntry() => DesignerMessage(text: e.text),
      QuestionEntry() => QuestionCard(entry: e, onAnswer: (a) => _chat.answer(e, a), locked: _chat.openQuestion != e),
      WorkEntry() => WorkCard(entry: e, theme: _chat.theme, onToggle: () => _chat.toggleWork(e)),
      FileEntry() => FileCard(
          entry: e,
          title: _chat.title,
          theme: _chat.theme,
          celebrate: e.animate && last,
          onDownload: () => _file(share: false),
          onShare: () => _file(share: true),
        ),
      NoticeEntry() => NoticeLine(entry: e),
    };
    return Padding(
      key: ValueKey(e.key),
      padding: const EdgeInsets.only(bottom: 16),
      child: Enter(animate: e.animate, scale: e is FileEntry ? 0.94 : 1, child: child),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final empty = _chat.isEmpty;
    final ready = !_chat.running && _chat.fileVersion != null;
    final status = _chat.openQuestion != null
        ? 'Waiting for your answer'
        : _chat.running
            ? 'Designing…'
            : ready
                ? '${_chat.slideCount} slides · ready'
                : null;

    final chrome = SlidesChromeScope.of(context);
    // Slides' own screen (a new deck) opens the app's menu; a deck goes back
    final root = widget.deckId == null;
    return Scaffold(
      drawer: chrome.menu?.call(context),
      onDrawerChanged: (open) {
        if (open) OsHaptics.select();
      },
      appBar: AppBar(
        leading: root ? (chromeMenu(context) ?? const BackButton()) : const BackButton(),
        titleSpacing: 0,
        title: AnimatedSwitcher(
          duration: OsMotion.of(context, OsMotion.medium4),
          layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
          transitionBuilder: fadeThrough,
          child: Column(
            key: ValueKey('${_chat.title}|$status'),
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_chat.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium),
              if (status != null) Text(status, style: t.bodySmall?.copyWith(color: _chat.running ? c.primary : c.onSurfaceVariant)),
            ],
          ),
        ),
        actions: [
          // A deck has back on the left; the app's menu is here.
          if (!root) ?chromeMenu(context),
          if (widget.onOpenDecks != null)
            IconButton(
              tooltip: 'Your decks',
              onPressed: () {
                OsHaptics.select();
                widget.onOpenDecks!();
              },
              icon: const Icon(Icons.history_rounded),
            ),
          ...chromeActions(context),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Column(children: [
          Expanded(
            child: AnimatedSwitcher(
              duration: OsMotion.of(context, OsMotion.long2),
              switchInCurve: OsMotion.emphasizedDecelerate,
              switchOutCurve: OsMotion.emphasizedAccelerate,
              child: empty
                  ? EmptyState(
                      key: const ValueKey('empty'),
                      onStarter: _starter,
                      inProgress: _inProgress,
                      onOpen: widget.onOpenDeck == null ? null : (d) => widget.onOpenDeck!(d.id),
                      onGuided: widget.onGuided,
                    )
                  : ListView.builder(
                      key: const ValueKey('chat'),
                      controller: _scroll,
                      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
                      itemCount: _chat.entries.length,
                      itemBuilder: (_, i) => _entry(_chat.entries[i], i),
                    ),
            ),
          ),
          AnimatedSize(
            duration: OsMotion.of(context, OsMotion.medium4),
            curve: OsMotion.emphasized,
            child: ready && _text.text.isEmpty && _attachments.isEmpty
                ? SizedBox(
                    height: 44,
                    child: ListView(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        for (final (i, s) in const ['Fewer words', 'Add speaker notes', 'More pictures', 'Make it more formal'].indexed)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Enter(
                              delay: Duration(milliseconds: 40 * i),
                              rise: 6,
                              child: ActionChip(
                                label: Text(s),
                                onPressed: () {
                                  OsHaptics.select();
                                  _chat.send(s);
                                },
                              ),
                            ),
                          ),
                      ],
                    ),
                  )
                : const SizedBox(width: double.infinity),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
            child: Composer(
              controller: _text,
              focusNode: _focus,
              hint: _hint,
              running: _chat.running && _chat.openQuestion == null,
              attachments: _attachments,
              onRemove: (a) => setState(() => _attachments = _attachments.where((x) => x != a).toList()),
              onSend: _send,
              onStop: _chat.stop,
              onAttach: _attach,
            ),
          ),
        ]),
      ),
    );
  }
}
