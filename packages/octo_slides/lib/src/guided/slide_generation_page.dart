import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/octo_slides_repository.dart';
import '../data/slide_themes.dart';
import '../presentation/chat_screen.dart' show DeckFileAction;
import '../presentation/motion.dart';
import '../presentation/slide_preview.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'guided_slides_controller.dart';
import 'guided_slides_models.dart';
import 'guided_widgets.dart';

/// What the designer is doing, from the tool it is using.
const _stages = [
  (icon: Icons.checklist_rounded, text: 'Following your slide plan'),
  (icon: Icons.image_search_rounded, text: 'Finding pictures'),
  (icon: Icons.construction_rounded, text: 'Building the slides'),
  (icon: Icons.fact_check_outlined, text: 'Checking each slide'),
  (icon: Icons.animation_rounded, text: 'Adding your transitions and scripts'),
];

int? _stageOf(String tool) => switch (tool) {
      'outline_deck' || 'list_my_documents' || 'read_document' || 'search_document' || 'remember' => 0,
      'search_images' || 'fetch_image' || 'generate_image' => 1,
      'write_file' || 'edit_file' || 'run_script' || 'validate_deck' || 'read_file' || 'list_files' => 2,
      'render_slides' || 'critique_slides' || 'deck_text' => 3,
      'refresh_deck' || 'finish' => 4,
      _ => null,
    };

enum _Phase { starting, making, done, failed }

/// Step 4: OctoSlides makes the deck from the approved plan. It keeps going
/// on the server if the app closes; coming back follows it again.
class SlideGenerationPage extends StatefulWidget {
  const SlideGenerationPage({super.key, required this.controller, required this.repository, required this.onClose, this.onOpenDeck, this.onFile});

  final GuidedSlidesController controller;
  final OctoSlidesRepository repository;
  final VoidCallback onClose;
  final ValueChanged<String>? onOpenDeck;
  final DeckFileAction? onFile;

  @override
  State<SlideGenerationPage> createState() => _SlideGenerationPageState();
}

class _SlideGenerationPageState extends State<SlideGenerationPage> {
  GuidedSlidesController get _c => widget.controller;
  OctoSlidesRepository get _repo => widget.repository;

  var _phase = _Phase.starting;
  late var _titles = [for (final s in _c.draft.shown) s.title];
  final _rendered = <int>{};
  var _version = 0;
  var _stage = 0;
  String? _error;
  String? _question;
  AskUser? _pending;
  StreamSubscription<RunEvent>? _sub;
  final _images = <int, Uint8List>{};
  var _page = 0;
  var _file = false;

  /// The designer stopped or failed (not just the connection).
  var _ended = false;

  @override
  void initState() {
    super.initState();
    _begin();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    var id = _c.draft.deckId;
    if (id == null) {
      try {
        id = await _repo.start(deckRequest(_c.draft), const []);
      } on Object catch (e) {
        _fail(e is Exception ? _clean(e) : 'Couldn\'t start the deck. Try again.');
        return;
      }
      if (!mounted) return;
      _c.madeDeck(id);
    }
    _follow(id);
  }

  String _clean(Object e) {
    final s = e.toString();
    final i = s.indexOf(': ');
    return s.startsWith('OctoSlides API') && i > 0 ? s.substring(i + 2) : s;
  }

  void _follow(String id) {
    _sub?.cancel();
    setState(() {
      _phase = _Phase.making;
      _error = null;
    });
    _sub = _repo.events(id).listen(_on, onError: (Object e) => _fail(_clean(e)));
  }

  void _fail(String message) {
    if (!mounted) return;
    OsHaptics.error();
    setState(() {
      _phase = _Phase.failed;
      _error = message;
    });
  }

  void _on(RunEvent e) {
    if (!mounted) return;
    switch (e) {
      case OutlineEvent(:final titles) when titles.isNotEmpty:
        setState(() => _titles = titles);
      case ToolStarted(:final name):
        final s = _stageOf(name);
        if (s != null && s > _stage) setState(() => _stage = s);
      case SlidesRendered(:final slides, :final version):
        final fresh = slides.where((n) => !_rendered.contains(n)).length;
        setState(() {
          if (version != _version) _images.clear();
          _version = version;
          _rendered
            ..clear()
            ..addAll(slides);
          if (_stage < 3) _stage = 3;
        });
        if (fresh > 0) OsHaptics.tick();
        for (final n in slides) {
          _load(n);
        }
      case DeckReady():
        setState(() => _stage = 4);
      case AskUser():
        // The plan already says how many slides and which theme; answer for
        // the user if the designer asks anyway (it can be asked again on a
        // replay, so wait to see that it is still open).
        _pending = e;
        Future<void>.delayed(const Duration(milliseconds: 400), () => _answer(e));
      case Answered():
        _pending = null;
        if (_question != null) setState(() => _question = null);
      case Completed():
        _pending = null;
        if (_phase != _Phase.done) {
          OsHaptics.success();
          setState(() {
            _phase = _Phase.done;
            _stage = 4;
            _question = null;
          });
        }
      case RunFailed(:final message):
        _ended = true;
        _fail(message.isEmpty ? 'The designer stopped before the deck was finished.' : message);
      case Stopped(:final message):
        _ended = true;
        _fail(message.isEmpty ? 'The deck was stopped.' : message);
      default:
        break;
    }
  }

  Future<void> _answer(AskUser q) async {
    if (!mounted || !identical(_pending, q)) return;
    final id = _c.draft.deckId;
    if (id == null) return;
    final reply = switch (q.kind) {
      QuestionKind.slideCount => '${_c.draft.shown.length} slides',
      QuestionKind.colorTheme => _c.draft.theme,
      QuestionKind.other => null,
    };
    if (reply == null) {
      setState(() => _question = q.question);
      return;
    }
    try {
      await _repo.answer(id, reply);
    } on Object {
      // answered elsewhere meanwhile; the stream tells
    }
  }

  Future<void> _load(int n) async {
    final id = _c.draft.deckId;
    if (id == null || _images.containsKey(n)) return;
    final png = await _repo.slideImage(id, n);
    if (png != null && mounted) setState(() => _images[n] = png);
  }

  void _leave() {
    if (_phase == _Phase.making) {
      ScaffoldMessenger.maybeOf(context)?.showSnackBar(
        const SnackBar(content: Text('Your slides keep going. Find them in Your decks.')),
      );
    }
    widget.onClose();
  }

  Future<void> _save({required bool share}) async {
    final id = _c.draft.deckId;
    final act = widget.onFile;
    if (id == null || act == null || _file) return;
    setState(() => _file = true);
    try {
      final f = await _repo.file(id);
      if (mounted) await act(context, f, share: share);
    } on Object catch (e) {
      if (mounted) guidedError(context, _clean(e));
    } finally {
      if (mounted) setState(() => _file = false);
    }
  }

  void _retry() {
    final id = _c.draft.deckId;
    setState(() {
      _phase = _Phase.starting;
      _error = null;
    });
    if (id != null && !_ended) {
      // the connection dropped: the deck carried on, follow it again
      _follow(id);
      return;
    }
    // the deck stopped: make it again from the plan
    _c.edit(_c.draft.copyWith(clearDeck: true));
    setState(() {
      _ended = false;
      _stage = 0;
      _rendered.clear();
      _images.clear();
    });
    _begin();
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      GuidedHeader(step: 3, onBack: _leave, backIcon: Icons.close_rounded),
      Expanded(
        child: AnimatedSwitcher(
          duration: OsMotion.of(context, OsMotion.long2),
          switchInCurve: OsMotion.emphasizedDecelerate,
          switchOutCurve: OsMotion.emphasizedAccelerate,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(0, 0.04), end: Offset.zero).animate(a), child: child),
          ),
          child: _phase == _Phase.done ? _done(context) : _making(context),
        ),
      ),
    ]);
  }

  Widget _making(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final theme = SlideTheme.byName(_c.draft.theme);
    final n = _titles.length;
    final ready = _rendered.length.clamp(0, n);
    final now = [for (var i = 1; i <= n; i++) i].where((i) => !_rendered.contains(i)).firstOrNull;
    final failed = _phase == _Phase.failed;
    return ListView(
      key: const ValueKey('making'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        Row(children: [
          _Orb(busy: !failed, failed: failed),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(failed ? 'The deck stopped' : 'Making your slides', style: t.titleLarge),
              AnimatedSwitcher(
                duration: OsMotion.of(context, OsMotion.medium2),
                transitionBuilder: fadeThrough,
                child: Text(
                  _phase == _Phase.starting ? 'Handing your plan to the designer' : '$ready of $n ready',
                  key: ValueKey('$_phase$ready'),
                  style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant),
                ),
              ),
            ]),
          ),
        ]),
        const SizedBox(height: 16),
        ClipRRect(
          borderRadius: BorderRadius.circular(OsShape.full),
          child: TweenAnimationBuilder<double>(
            tween: Tween(end: n == 0 ? 0 : ready / n),
            duration: OsMotion.of(context, OsMotion.long2),
            curve: OsMotion.emphasized,
            builder: (_, v, _) => LinearProgressIndicator(value: _phase == _Phase.starting ? null : v.clamp(0.03, 1), minHeight: 6),
          ),
        ),
        const SizedBox(height: 16),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount: 2, mainAxisSpacing: 10, crossAxisSpacing: 10, childAspectRatio: 16 / 9),
          itemCount: n,
          itemBuilder: (context, i) {
            final num = i + 1;
            final done = _rendered.contains(num);
            final png = _images[num];
            return Semantics(
              label: 'Slide $num, ${_titles[i]}, ${done ? 'ready' : 'in progress'}',
              child: Stack(fit: StackFit.expand, children: [
                AnimatedContainer(
                  duration: OsMotion.of(context, OsMotion.medium2),
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: num == now && !failed ? c.primary : Colors.transparent, width: 2),
                  ),
                  child: SlidePreview(index: i, total: n, theme: theme, ready: done, image: png == null ? null : MemoryImage(png), radius: 7),
                ),
                Positioned(left: 8, top: 6, child: Text('$num', style: t.labelSmall?.copyWith(color: c.onSurfaceVariant))),
                if (done)
                  Positioned(
                    right: 6,
                    top: 6,
                    child: Enter(scale: 0.5, child: CircleAvatar(radius: 10, backgroundColor: c.primary, child: Icon(Icons.check_rounded, size: 14, color: c.onPrimary))),
                  ),
              ]),
            );
          },
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
          decoration: BoxDecoration(color: c.surfaceContainerLow, borderRadius: BorderRadius.circular(OsShape.lg)),
          child: Column(children: [
            for (final (i, s) in _stages.indexed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: AnimatedOpacity(
                  duration: OsMotion.of(context, OsMotion.medium2),
                  opacity: i <= _stage ? 1 : 0.4,
                  child: Row(children: [
                    AnimatedSwitcher(
                      duration: OsMotion.of(context, OsMotion.medium2),
                      child: i < _stage
                          ? Icon(Icons.check_circle_rounded, key: const ValueKey('done'), size: 20, color: c.primary)
                          : i == _stage && !failed && _phase != _Phase.starting
                              ? SizedBox(key: const ValueKey('now'), width: 20, height: 20, child: Padding(padding: const EdgeInsets.all(2), child: CircularProgressIndicator(strokeWidth: 2.2, color: c.primary)))
                              : Icon(s.icon, key: const ValueKey('todo'), size: 20, color: c.onSurfaceVariant),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: Text(s.text, style: t.bodyMedium)),
                  ]),
                ),
              ),
          ]),
        ),
        const SizedBox(height: 12),
        if (_question != null)
          Enter(
            child: Card.filled(
              color: c.secondaryContainer,
              child: ListTile(
                leading: Icon(Icons.help_outline_rounded, color: c.onSecondaryContainer),
                title: Text('The designer has a question', style: t.titleSmall?.copyWith(color: c.onSecondaryContainer)),
                subtitle: Text(_question!, style: t.bodySmall?.copyWith(color: c.onSecondaryContainer)),
                trailing: widget.onOpenDeck == null ? null : const Icon(Icons.chevron_right_rounded),
                onTap: widget.onOpenDeck == null ? null : () => widget.onOpenDeck!(_c.draft.deckId!),
              ),
            ),
          )
        else if (failed)
          Enter(
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(_error ?? 'Something went wrong.', style: t.bodyMedium?.copyWith(color: c.error)),
              const SizedBox(height: 12),
              FilledButton.icon(onPressed: _retry, icon: const Icon(Icons.refresh_rounded), label: const Text('Try again')),
              if (_c.draft.deckId != null && widget.onOpenDeck != null)
                TextButton(onPressed: () => widget.onOpenDeck!(_c.draft.deckId!), child: const Text('Open in Slides')),
            ]),
          )
        else
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: c.surfaceContainerLow, borderRadius: BorderRadius.circular(OsShape.lg)),
            child: Row(children: [
              Icon(Icons.cloud_done_outlined, color: c.onSurfaceVariant),
              const SizedBox(width: 12),
              Expanded(child: Text('You can close the app. The slides keep going and wait in Your decks.', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant))),
            ]),
          ),
      ],
    );
  }

  Widget _done(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final d = _c.draft;
    final theme = SlideTheme.byName(d.theme);
    final n = _titles.length;
    final scripts = [for (final s in d.shown) s.script];
    final seconds = scripts.fold<int>(0, (a, s) => a + spokenSeconds(s));
    final id = d.deckId!;
    Widget slide(int i, double radius) {
      final png = _images[i + 1];
      return SlidePreview(index: i, total: n, theme: theme, image: png == null ? null : MemoryImage(png), radius: radius);
    }

    return ListView(
      key: const ValueKey('done'),
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      children: [
        Enter(
          child: Row(children: [
            Expanded(child: Text('Your deck is ready', style: t.headlineMedium)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(OsShape.full)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.folder_outlined, size: 16, color: c.onSecondaryContainer),
                const SizedBox(width: 4),
                Text('In Your decks', style: t.labelMedium?.copyWith(color: c.onSecondaryContainer)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 4),
        Enter(
          delay: const Duration(milliseconds: 60),
          child: Text('${d.title} · $n slides · ${spokenLength(seconds)}', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
        ),
        const SizedBox(height: 16),
        Enter(
          delay: const Duration(milliseconds: 120),
          scale: 0.94,
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: PageView.builder(
              itemCount: n,
              onPageChanged: (p) {
                OsHaptics.select();
                setState(() => _page = p);
              },
              itemBuilder: (_, i) => Padding(padding: const EdgeInsets.symmetric(horizontal: 2), child: slide(i, 14)),
            ),
          ),
        ),
        const SizedBox(height: 10),
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          for (var i = 0; i < n; i++)
            AnimatedContainer(
              duration: OsMotion.of(context, OsMotion.medium2),
              margin: const EdgeInsets.symmetric(horizontal: 2.5),
              width: i == _page ? 16 : 6,
              height: 6,
              decoration: BoxDecoration(color: i == _page ? c.primary : c.outlineVariant, borderRadius: BorderRadius.circular(OsShape.full)),
            ),
        ]),
        if (_page < scripts.length && scripts[_page].isNotEmpty) ...[
          const SizedBox(height: 14),
          AnimatedSwitcher(
            duration: OsMotion.of(context, OsMotion.medium2),
            transitionBuilder: fadeThrough,
            child: Container(
              key: ValueKey(_page),
              padding: const EdgeInsets.only(left: 12),
              decoration: BoxDecoration(border: Border(left: BorderSide(color: c.outlineVariant, width: 3))),
              child: Text(scripts[_page], maxLines: 4, overflow: TextOverflow.ellipsis, style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
            ),
          ),
        ],
        const SizedBox(height: 20),
        GuidedPrimary(
          label: 'Present',
          icon: Icons.play_arrow_rounded,
          onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(
            fullscreenDialog: true,
            builder: (_) => OsThemeScope(child: _PresentPage(count: n, slide: slide, scripts: scripts, titles: _titles)),
          )),
        ),
        const SizedBox(height: 10),
        Row(children: [
          if (widget.onOpenDeck != null) Expanded(child: _Action(icon: Icons.forum_outlined, label: 'Refine in Slides', onTap: () => widget.onOpenDeck!(id))),
          if (widget.onOpenDeck != null) const SizedBox(width: 8),
          Expanded(child: _Action(icon: Icons.download_rounded, label: 'Save .pptx', busy: _file, onTap: widget.onFile == null ? null : () => _save(share: false))),
        ]),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: _Action(icon: Icons.ios_share_rounded, label: 'Share', onTap: widget.onFile == null || _file ? null : () => _save(share: true))),
          const SizedBox(width: 8),
          Expanded(
            child: _Action(
              icon: Icons.add_rounded,
              label: 'New deck',
              onTap: () async {
                await _c.startOver();
              },
            ),
          ),
        ]),
      ],
    );
  }
}

class _Orb extends StatefulWidget {
  const _Orb({required this.busy, required this.failed});

  final bool busy, failed;

  @override
  State<_Orb> createState() => _OrbState();
}

class _OrbState extends State<_Orb> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1800));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(_Orb old) {
    super.didUpdateWidget(old);
    _sync();
  }

  void _sync() {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (widget.busy && !reduced) {
      if (!_c.isAnimating) _c.repeat(reverse: true);
    } else {
      _c.stop();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return AnimatedBuilder(
      animation: _c,
      builder: (_, child) => Transform.scale(scale: 1 + 0.07 * OsMotion.standard.transform(_c.value), child: child),
      child: Container(
        width: 52,
        height: 52,
        decoration: BoxDecoration(color: widget.failed ? c.errorContainer : c.primary, shape: BoxShape.circle),
        child: Icon(widget.failed ? Icons.error_outline_rounded : Icons.slideshow_rounded, color: widget.failed ? c.onErrorContainer : c.onPrimary, size: 26),
      ),
    );
  }
}

class _Action extends StatelessWidget {
  const _Action({required this.icon, required this.label, this.onTap, this.busy = false});

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;

  @override
  Widget build(BuildContext context) => Pressable(
        onTap: onTap,
        child: OutlinedButton.icon(
          onPressed: onTap == null || busy
              ? null
              : () {
                  OsHaptics.select();
                  onTap!();
                },
          icon: busy ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)) : Icon(icon, size: 18),
          label: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
      );
}

/// The finished deck, slide by slide, with what to say under each.
class _PresentPage extends StatefulWidget {
  const _PresentPage({required this.count, required this.slide, required this.scripts, required this.titles});

  final int count;
  final Widget Function(int i, double radius) slide;
  final List<String> scripts, titles;

  @override
  State<_PresentPage> createState() => _PresentPageState();
}

class _PresentPageState extends State<_PresentPage> {
  final _pages = PageController();
  var _i = 0;

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      backgroundColor: c.surfaceContainerLowest,
      appBar: AppBar(
        backgroundColor: c.surfaceContainerLowest,
        leading: IconButton(icon: const Icon(Icons.close_rounded), tooltip: 'Close', onPressed: () => Navigator.pop(context)),
        title: Text('${_i + 1} of ${widget.count}'),
      ),
      body: Column(children: [
        AspectRatio(
          aspectRatio: 16 / 9,
          child: PageView.builder(
            controller: _pages,
            itemCount: widget.count,
            onPageChanged: (p) {
              OsHaptics.select();
              setState(() => _i = p);
            },
            itemBuilder: (_, i) => Padding(padding: const EdgeInsets.symmetric(horizontal: 8), child: widget.slide(i, 12)),
          ),
        ),
        Expanded(
          child: AnimatedSwitcher(
            duration: OsMotion.of(context, OsMotion.medium2),
            transitionBuilder: fadeThrough,
            child: ListView(
              key: ValueKey(_i),
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
              children: [
                if (_i < widget.titles.length) Text(widget.titles[_i], style: t.titleMedium),
                const SizedBox(height: 10),
                if (_i < widget.scripts.length) Text(widget.scripts[_i], style: t.bodyLarge?.copyWith(height: 1.6)),
              ],
            ),
          ),
        ),
      ]),
    );
  }
}
