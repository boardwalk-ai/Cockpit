import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../draft_store.dart';
import '../export_page.dart';
import '../generation_models.dart';
import '../host.dart';
import '../models.dart';
import '../theme.dart';
import '../widgets.dart';
import 'essay_session.dart';
import 'essays_bridge.dart';
import 'library_api.dart';

/// The styles' letters and colours (Doc Oct's).
Color styleColor(String style) => switch (style) {
  'APA' => const Color(0xFF2563EB),
  'MLA' => const Color(0xFF7C3AED),
  'Chicago' => const Color(0xFFEA580C),
  'Harvard' => const Color(0xFF0369A1),
  'IEEE' => const Color(0xFF16A34A),
  _ => const Color(0xFF6B7280),
};

String styleLetter(String style) => style == 'None' ? '–' : style.substring(0, 1);

String modeName(String mode) => switch (mode) {
  'essays' => 'Essays',
  'guided' => 'Guided',
  'dococt' => 'Doc Oct',
  _ => mode,
};

String ago(DateTime? t, {DateTime? now}) {
  if (t == null) return '';
  final d = (now ?? DateTime.now()).difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes}m ago';
  if (d.inDays < 1) return '${d.inHours}h ago';
  if (d.inDays < 2) return 'yesterday';
  if (d.inDays < 7) return '${d.inDays} days ago';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${m[t.month - 1]} ${t.day}';
}

enum _Filter { all, inProgress, finished, essays, guided, dococt }

extension on _Filter {
  String get label => switch (this) {
    _Filter.all => 'All',
    _Filter.inProgress => 'In progress',
    _Filter.finished => 'Finished',
    _Filter.essays => 'Essays',
    _Filter.guided => 'Guided',
    _Filter.dococt => 'Doc Oct',
  };

  bool keeps(LibraryEssay e) => switch (this) {
    _Filter.all => true,
    _Filter.inProgress => !e.finished,
    _Filter.finished => e.finished,
    _Filter.essays => e.mode == 'essays',
    _Filter.guided => e.mode == 'guided',
    _Filter.dococt => e.mode == 'dococt',
  };
}

/// The Library module: every essay from Essays, Guided Generation and Doc Oct
/// on one shelf, each with its format, mode and progress; ones being edited
/// elsewhere locked (readable, exportable, or taken over).
class LibraryPage extends ConsumerStatefulWidget {
  const LibraryPage({super.key, this.now});

  /// For tests; the real now otherwise.
  final DateTime? now;

  @override
  ConsumerState<LibraryPage> createState() => _LibraryPageState();
}

class _LibraryPageState extends ConsumerState<LibraryPage> with TickerProviderStateMixin {
  List<LibraryEssay>? _essays;
  String? _error;
  _Filter _filter = _Filter.all;
  bool _searching = false;
  final _search = TextEditingController();
  Timer? _poll;
  bool _opening = false;

  late final _intro = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100));
  late final _loop = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  EssaySession get _session => ref.read(essaySessionProvider);

  @override
  void initState() {
    super.initState();
    _load();
    // Locks come and go on other devices; keep the shelf current.
    _poll = Timer.periodic(const Duration(seconds: 20), (_) => _load(quiet: true));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
      _loop.stop();
    } else if (!_loop.isAnimating) {
      _loop.repeat();
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    _intro.dispose();
    _loop.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load({bool quiet = false}) async {
    try {
      final list = await ref.read(libraryApiProvider).list(_session.holder);
      if (!mounted) return;
      final first = _essays == null;
      setState(() {
        _essays = list;
        _error = null;
      });
      if (first) {
        unawaited(_syncEssays(list));
        if (MediaQuery.maybeDisableAnimationsOf(context) == true) {
          _intro.value = 1;
        } else {
          _intro.forward();
        }
      }
    } on Object catch (e) {
      if (!mounted || quiet) return;
      setState(() => _error = e is LibraryException ? e.message : "Your Library couldn't be reached just now.");
    }
  }

  /// Essays keeps its own projects: bring the changed ones onto the shelf.
  Future<void> _syncEssays(List<LibraryEssay> list) async {
    final bridge = ref.read(essaysBridgeProvider);
    if (bridge == null) return;
    try {
      final changed = await syncEssays(ref.read(libraryApiProvider), bridge, _session.holder, list);
      if (changed > 0 && mounted) await _load(quiet: true);
    } on Object {
      // Essays unreachable: the shelf shows what it has.
    }
  }

  /// Into Essays: its own projects open as they are; others are handed over
  /// with a brief of what's done and what's left.
  Future<void> _openInEssays(LibraryEssay e) async {
    final bridge = ref.read(essaysBridgeProvider);
    if (bridge == null) {
      _toast("Essays isn't available here.");
      return;
    }
    if (_opening) return;
    setState(() => _opening = true);
    try {
      if (e.mode != 'essays') {
        final draft = await _fetchDraft(e);
        if (draft == null || !mounted) return;
        await bridge.seed(
          e.id,
          title: draftTitle(draft),
          instruction: essaysBrief(draft, from: e.mode == 'dococt' ? 'Doc Oct' : 'Guided Generation'),
          document: essaysDocument(draft),
        );
      }
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      bridge.open(context, e.id);
    } on Object catch (err) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      _toast(err is EssayLockedException || err is LibraryException ? '$err' : "That essay couldn't be opened in Essays just now.");
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  List<LibraryEssay> get _shown {
    final q = _search.text.trim().toLowerCase();
    return [
      for (final e in _essays ?? const <LibraryEssay>[])
        if (_filter.keeps(e) && (q.isEmpty || e.title.toLowerCase().contains(q))) e,
    ];
  }

  // ── Opening ────────────────────────────────────────────────────────────

  Future<GuidedDraft?> _fetchDraft(LibraryEssay e) async {
    final got = await ref.read(libraryApiProvider).get(e.id);
    return draftFromDocument(e.id, got.essay, got.state);
  }

  /// Into Guided Generation, where it left off ([style]: straight to the
  /// Editor in that format).
  Future<void> _openInGuided(LibraryEssay e, {bool takeOver = false, String? style}) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      var draft = await _fetchDraft(e);
      if (draft == null || !mounted) return;
      if (takeOver) {
        await _session.hold(e.id, takeOver: true);
        if (_session.lost) throw EssayLockedException(_session.lostMessage ?? 'This essay is being edited somewhere else.');
        HapticFeedback.mediumImpact();
      }
      if (style != null && draft.essay != null) {
        final doc = (draft.document ?? GuidedDocument.start(draft.essay!.essay, draft.config?.citationStyle ?? 'APA')).copyWith(style: style);
        draft = draft.copyWith(document: doc, step: draft.step.index > GuidedStep.editor.index ? draft.step : GuidedStep.editor);
      }
      await ref.read(draftStoreProvider).saveHere(draft);
      if (!mounted) return;
      GoRouter.of(context).go('/guided?resume=1');
    } on Object catch (err) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      _toast(err is EssayLockedException || err is LibraryException ? '$err' : "That essay couldn't be opened just now.");
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  Future<void> _export(LibraryEssay e) async {
    try {
      final draft = await _fetchDraft(e);
      if (draft == null || draft.essay == null || !mounted) {
        _toast('There is no essay text to export yet.');
        return;
      }
      // Read only: kept on this phone, not pushed back.
      await ref.read(draftStoreProvider).saveHere(draft);
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const GuidedExportPage()));
    } on Object catch (err) {
      if (mounted) _toast(err is LibraryException ? err.message : "That essay couldn't be opened just now.");
    }
  }

  Future<void> _read(LibraryEssay e) async {
    try {
      final draft = await _fetchDraft(e);
      if (draft == null || !mounted) return;
      await Navigator.of(context).push(
        PageRouteBuilder<void>(
          transitionDuration: ggMotion(context, const Duration(milliseconds: 380)),
          pageBuilder: (_, _, _) => _ReaderPage(essay: e, draft: draft),
          transitionsBuilder: (_, a, _, child) => FadeTransition(
            opacity: a,
            child: SlideTransition(
              position: Tween(begin: const Offset(0, .04), end: Offset.zero).animate(CurvedAnimation(parent: a, curve: Curves.easeOutCubic)),
              child: child,
            ),
          ),
        ),
      );
    } on Object catch (err) {
      if (mounted) _toast(err is LibraryException ? err.message : "That essay couldn't be opened just now.");
    }
  }

  Future<void> _delete(LibraryEssay e) async {
    final go = await ggConfirm(
      context,
      title: 'Delete this essay?',
      body: '"${e.title}" will be removed from your Library on every device. This can\'t be undone.',
      yes: 'Delete essay',
      no: 'Keep it',
      icon: Icons.delete_outline_rounded,
    );
    if (!go || !mounted) return;
    try {
      await ref.read(libraryApiProvider).delete(e.id, _session.holder);
      HapticFeedback.mediumImpact();
      final local = await ref.read(draftStoreProvider).load();
      if (local?.documentId == e.id) await ref.read(draftStoreProvider).clear();
      if (!mounted) return;
      setState(
        () => _essays = [
          for (final x in _essays ?? const <LibraryEssay>[])
            if (x.id != e.id) x,
        ],
      );
    } on Object catch (err) {
      if (!mounted) return;
      HapticFeedback.heavyImpact();
      _toast(err is EssayLockedException || err is LibraryException ? '$err' : "That essay couldn't be deleted just now.");
    }
  }

  void _toast(String message) {
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _tap(LibraryEssay e) async {
    HapticFeedback.lightImpact();
    final action = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (_) => Theme(
        data: ggTheme(Theme.of(context).brightness),
        child: e.lockedElsewhere ? _LockedSheet(essay: e, now: widget.now) : _ActionsSheet(essay: e, essays: ref.read(essaysBridgeProvider) != null),
      ),
    );
    if (action == null || !mounted) return;
    switch (action) {
      case 'read':
        await _read(e);
      case 'export':
        await _export(e);
      case 'take':
        final sure = await ggConfirm(
          context,
          title: 'Take over editing?',
          body: 'The other device switches to read only. Nothing it has saved is lost.',
          yes: 'Take over',
          no: 'Not now',
          icon: Icons.back_hand_outlined,
        );
        if (sure && mounted) await _openInGuided(e, takeOver: true);
      case 'guided':
        await _openInGuided(e);
      case 'essays':
        await _openInEssays(e);
      case 'delete':
        await _delete(e);
      default:
        if (action.startsWith('style:')) await _openInGuided(e, style: action.substring(6));
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return Theme(
      data: ggTheme(Theme.of(context).brightness),
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          return Scaffold(
            backgroundColor: scheme.surface,
            drawer: host.menu?.call(context),
            body: SafeArea(
              child: Stack(
                children: [
                  RefreshIndicator(
                    color: GgTokens.red,
                    onRefresh: () {
                      HapticFeedback.selectionClick();
                      return _load();
                    },
                    child: _body(context, host),
                  ),
                  if (_opening)
                    Positioned.fill(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: .35),
                        child: const Center(child: CircularProgressIndicator(color: GgTokens.red)),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _rise(int beat, Widget child) => AnimatedBuilder(
    animation: _intro,
    child: child,
    builder: (_, c) {
      final start = math.min(beat * .07, .7);
      final t = Curves.easeOutCubic.transform(((_intro.value - start) / .3).clamp(0.0, 1.0));
      return Opacity(
        opacity: t,
        child: Transform.translate(offset: Offset(0, 18 * (1 - t)), child: c),
      );
    },
  );

  Widget _body(BuildContext context, GuidedHost host) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final all = _essays;
    final shown = _shown;
    final going = [
      for (final e in shown)
        if (!e.finished) e,
    ];
    final done = [
      for (final e in shown)
        if (e.finished) e,
    ];
    final inProgress = all?.where((e) => !e.finished).length ?? 0;
    final hero = all?.where((e) => !e.finished && !e.lockedElsewhere).firstOrNull;
    var beat = 0;
    return CustomScrollView(
      physics: const AlwaysScrollableScrollPhysics(parent: BouncingScrollPhysics()),
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
          sliver: SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    if (host.menu != null)
                      Builder(
                        builder: (context) => GgCircle(
                          icon: Icons.menu_rounded,
                          tooltip: 'Menu',
                          background: scheme.surfaceContainerHigh,
                          foreground: scheme.onSurface,
                          onTap: () => Scaffold.of(context).openDrawer(),
                        ),
                      ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Library', style: theme.textTheme.titleLarge),
                          AnimatedSwitcher(
                            duration: ggMotion(context, const Duration(milliseconds: 240)),
                            child: Text(
                              all == null ? 'Your essays' : '${all.length} essay${all.length == 1 ? '' : 's'} · $inProgress in progress',
                              key: ValueKey('${all?.length}-$inProgress'),
                              style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        ],
                      ),
                    ),
                    GgCircle(
                      icon: _searching ? Icons.close_rounded : Icons.search_rounded,
                      tooltip: _searching ? 'Close search' : 'Search',
                      background: scheme.surfaceContainerHigh,
                      foreground: scheme.onSurface,
                      onTap: () {
                        HapticFeedback.selectionClick();
                        setState(() {
                          _searching = !_searching;
                          if (!_searching) _search.clear();
                        });
                      },
                    ),
                  ],
                ),
                AnimatedSize(
                  duration: ggSizeMotion(context, const Duration(milliseconds: 260)),
                  curve: Curves.easeOutCubic,
                  child: _searching
                      ? Padding(
                          padding: const EdgeInsets.only(top: 12),
                          child: GgField(controller: _search, label: 'Search your essays', prefixIcon: Icons.search_rounded, onChanged: (_) => setState(() {})),
                        )
                      : const SizedBox(width: double.infinity),
                ),
                if (_error != null && all == null) ...[
                  const SizedBox(height: 60),
                  GgNotice(text: _error!),
                  const SizedBox(height: 12),
                  Center(
                    child: GgPill(icon: Icons.refresh_rounded, label: 'Try again', tonal: true, onTap: _load),
                  ),
                ] else if (all == null) ...[
                  const SizedBox(height: 120),
                  const Center(child: CircularProgressIndicator(color: GgTokens.red)),
                ] else if (all.isEmpty) ...[
                  _rise(0, const _Empty()),
                ] else ...[
                  if (hero != null && !_searching && _filter == _Filter.all)
                    _rise(
                      beat++,
                      Padding(
                        padding: const EdgeInsets.only(top: 14),
                        child: _Hero(essay: hero, onTap: () => _tap(hero)),
                      ),
                    ),
                  const SizedBox(height: 14),
                  _rise(beat++, _filters(context)),
                ],
              ],
            ),
          ),
        ),
        if (all != null && all.isNotEmpty) ...[
          if (going.isNotEmpty) ...[
            SliverToBoxAdapter(child: _rise(beat++, _sectionTitle(context, 'In progress', going.length > 2 ? 'swipe' : '${going.length}'))),
            SliverToBoxAdapter(
              child: SizedBox(
                height: 240,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  itemCount: going.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 12),
                  itemBuilder: (_, i) => _rise(
                    beat + i,
                    SizedBox(
                      width: 132,
                      child: _CoverCard(essay: going[i], loop: _loop, now: widget.now, coverHeight: 150, onTap: () => _tap(going[i])),
                    ),
                  ),
                ),
              ),
            ),
          ],
          if (done.isNotEmpty) ...[
            SliverToBoxAdapter(child: _rise(beat + going.length, _sectionTitle(context, 'Finished', '${done.length}'))),
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 14,
                  crossAxisSpacing: 12,
                  childAspectRatio: .66,
                ),
                delegate: SliverChildBuilderDelegate(
                  (_, i) => _rise(
                    beat + going.length + 1 + i,
                    _CoverCard(essay: done[i], loop: _loop, now: widget.now, coverHeight: 168, onTap: () => _tap(done[i])),
                  ),
                  childCount: done.length,
                ),
              ),
            ),
          ],
          if (shown.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  'No essays match.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ),
        ],
      ],
    );
  }

  Widget _filters(BuildContext context) => SizedBox(
    height: 36,
    child: ListView(
      scrollDirection: Axis.horizontal,
      children: [
        for (final f in _Filter.values)
          Padding(
            padding: const EdgeInsets.only(right: 6),
            child: _FilterPill(
              label: f.label,
              selected: _filter == f,
              onTap: () {
                if (_filter == f) return;
                HapticFeedback.selectionClick();
                setState(() => _filter = f);
              },
            ),
          ),
      ],
    ),
  );

  Widget _sectionTitle(BuildContext context, String title, String hint) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 20, 18, 10),
      child: Row(
        children: [
          Expanded(child: Text(title, style: theme.textTheme.titleSmall)),
          Text(hint, style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
        ],
      ),
    );
  }
}

class _FilterPill extends StatelessWidget {
  const _FilterPill({required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 240)),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(color: selected ? GgTokens.red : scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(99)),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(99),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Text(label, style: theme.textTheme.labelLarge?.copyWith(color: selected ? Colors.white : scheme.onSurfaceVariant)),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shrinks a touch under the finger.
class _Pressable extends StatefulWidget {
  const _Pressable({required this.child, required this.onTap, required this.semantics});
  final Widget child;
  final VoidCallback onTap;
  final String semantics;

  @override
  State<_Pressable> createState() => _PressableState();
}

class _PressableState extends State<_Pressable> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Semantics(
    container: true,
    button: true,
    label: widget.semantics,
    excludeSemantics: true,
    child: GestureDetector(
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: AnimatedScale(
        scale: _down ? .96 : 1,
        duration: ggMotion(context, const Duration(milliseconds: 160)),
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    ),
  );
}

/// A small sheet of paper: the essay's cover.
class _Paper extends StatelessWidget {
  const _Paper({required this.essay, required this.height, this.width, this.lines = 8, this.drift = 0});
  final LibraryEssay essay;
  final double height;
  final double? width;
  final int lines;

  /// 0..1: the lines roll (AI writing).
  final double drift;

  @override
  Widget build(BuildContext context) {
    const serif = TextStyle(fontFamily: 'packages/doc_oct/Tinos', fontFamilyFallback: ['Georgia', 'serif'], color: Color(0xFF222222));
    final titled = essay.finished;
    return Container(
      width: width,
      height: height,
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: const Color(0xFFFBFBFA),
        borderRadius: BorderRadius.circular(6),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: .42), blurRadius: 20, offset: const Offset(0, 9))],
      ),
      child: Stack(
        children: [
          Positioned.fill(
            top: titled ? height * .18 : 14,
            child: Transform.translate(
              offset: Offset(0, -26 * drift),
              // The lines run past the sheet's foot; the sheet clips them.
              child: OverflowBox(
                alignment: Alignment.topCenter,
                maxHeight: double.infinity,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (titled) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: Text(
                          essay.title,
                          textAlign: TextAlign.center,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: serif.copyWith(fontSize: 8, fontWeight: FontWeight.w700, height: 1.45),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    for (var i = 0; i < lines + 4; i++)
                      Container(
                        height: 2.5,
                        margin: EdgeInsets.only(left: 11, right: i % 4 == 3 ? 38 : 11, bottom: 5),
                        decoration: BoxDecoration(color: const Color(0xFFD7D7DB), borderRadius: BorderRadius.circular(2)),
                      ),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            right: 7,
            top: 7,
            child: Container(
              width: 17,
              height: 17,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: styleColor(essay.style), shape: BoxShape.circle),
              child: Text(
                styleLetter(essay.style),
                style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverCard extends StatelessWidget {
  const _CoverCard({required this.essay, required this.loop, required this.onTap, required this.coverHeight, this.now});
  final LibraryEssay essay;
  final Animation<double> loop;
  final VoidCallback onTap;
  final double coverHeight;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final lock = essay.lockedElsewhere ? essay.effectiveLock : null;
    final writing = lock?.worker ?? false;
    final meta = essay.finished
        ? '${modeName(essay.mode)} · ${ggThousands(essay.wordCount)} words'
        : writing
        ? '${modeName(essay.mode)} · AI is writing'
        : lock != null
        ? '${modeName(essay.mode)} · editing'
        : essay.step.isEmpty
        ? modeName(essay.mode)
        : '${modeName(essay.mode)} · ${essay.step.replaceFirst('Step ', '').replaceFirst(' of ', '/')}';
    return _Pressable(
      semantics: '${essay.title}, ${essay.style}, $meta${lock != null ? ', locked' : ''}',
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedBuilder(
            animation: loop,
            builder: (_, _) {
              final t = loop.value;
              return Stack(
                children: [
                  _Paper(essay: essay, height: coverHeight, drift: writing ? (math.sin(t * math.pi * 2) + 1) / 2 : 0),
                  if (writing)
                    // A sheen crossing the page while AI writes.
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: FractionalTranslation(
                          translation: Offset(-1.2 + 2.6 * t, 0),
                          child: const DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [Color(0x00FFFFFF), Color(0xB3FFFFFF), Color(0x00FFFFFF)], stops: [.3, .5, .7]),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (lock != null && !writing)
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 2.5, sigmaY: 2.5),
                          child: ColoredBox(
                            color: const Color(0x8C141418),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF2B2418),
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFFFCD34D).withValues(alpha: .25 * math.sin(t * math.pi)),
                                        blurRadius: 8,
                                        spreadRadius: 4 * math.sin(t * math.pi),
                                      ),
                                    ],
                                  ),
                                  child: const Icon(Icons.lock_outline_rounded, color: Color(0xFFFCD34D), size: 19),
                                ),
                                const SizedBox(height: 6),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  child: Text(
                                    'On ${lock.device.replaceFirst(RegExp(r'^(an?|the) '), '')}\n${ago(DateTime.now(), now: now)}',
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFFFDE68A), height: 1.3),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (writing)
                    Positioned(
                      left: 8,
                      bottom: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(color: const Color(0xFF1D2333), borderRadius: BorderRadius.circular(99)),
                        child: Row(
                          children: [
                            Opacity(
                              opacity: .3 + .7 * ((math.sin(t * math.pi * 4) + 1) / 2),
                              child: Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(color: Color(0xFF9AB8FF), shape: BoxShape.circle),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Text('Writing…', style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFF9AB8FF))),
                          ],
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 8),
          Text(essay.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge?.copyWith(height: 1.3)),
          const SizedBox(height: 3),
          Text(
            meta,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
          if (!essay.finished && lock == null && essay.progress > 0) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: essay.progress),
                duration: ggMotion(context, const Duration(milliseconds: 900)),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 3, color: GgTokens.red, backgroundColor: scheme.surfaceContainerHighest),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// "Pick up where you left off": the newest essay in progress.
class _Hero extends StatelessWidget {
  const _Hero({required this.essay, required this.onTap});
  final LibraryEssay essay;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return _Pressable(
      semantics: 'Pick up where you left off: ${essay.title}',
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(26), color: scheme.surfaceContainerLow),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(26),
            gradient: RadialGradient(center: Alignment.topRight, radius: 1.3, colors: [GgTokens.red.withValues(alpha: .26), GgTokens.red.withValues(alpha: 0)]),
          ),
          child: Row(
            children: [
              Transform.rotate(angle: -.07, child: _Paper(essay: essay, height: 84, width: 64, lines: 6)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Pick up where you left off', style: theme.textTheme.labelSmall?.copyWith(color: const Color(0xFFF09595))),
                    const SizedBox(height: 3),
                    Text(essay.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                    const SizedBox(height: 4),
                    Text(
                      [modeName(essay.mode), if (essay.step.isNotEmpty) essay.step.split(' · ').first, essay.style].join(' · '),
                      style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: essay.progress),
                duration: ggMotion(context, const Duration(milliseconds: 1200)),
                curve: Curves.easeOutCubic,
                builder: (_, v, _) => SizedBox.square(
                  dimension: 46,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      CircularProgressIndicator(
                        value: v,
                        strokeWidth: 4,
                        color: GgTokens.red,
                        backgroundColor: scheme.surfaceContainerHighest,
                        strokeCap: StrokeCap.round,
                      ),
                      Text('${(v * 100).round()}%', style: theme.textTheme.labelSmall),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 70),
      child: Column(
        children: [
          const Icon(Icons.auto_stories_outlined, size: 44, color: GgTokens.red),
          const SizedBox(height: 14),
          Text('Your essays will gather here', style: theme.textTheme.titleMedium),
          const SizedBox(height: 6),
          Text(
            'Everything you write in Essays, Guided Generation and Doc Oct, finished or not.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
          const SizedBox(height: 18),
          GgPill(
            icon: Icons.edit_note_rounded,
            label: 'Start in Guided Generation',
            tonal: true,
            onTap: () {
              HapticFeedback.selectionClick();
              GoRouter.of(context).go('/guided');
            },
          ),
        ],
      ),
    );
  }
}

// ── Sheets ───────────────────────────────────────────────────────────────

class _SheetHead extends StatelessWidget {
  const _SheetHead({required this.essay});
  final LibraryEssay essay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Row(
      children: [
        _Paper(essay: essay, height: 58, width: 44, lines: 4),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(essay.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleMedium),
              const SizedBox(height: 3),
              Text(
                [
                  essay.style,
                  if (essay.wordCount > 0) '${ggThousands(essay.wordCount)} words',
                  modeName(essay.mode),
                  essay.finished ? 'Finished' : (essay.step.isEmpty ? 'In progress' : essay.step),
                ].join(' · '),
                style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SheetButton extends StatelessWidget {
  const _SheetButton({required this.icon, required this.label, required this.value, this.color});
  final IconData icon;
  final String label, value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Expanded(
      child: Semantics(
        container: true,
        button: true,
        label: label,
        excludeSemantics: true,
        child: Material(
          color: scheme.surfaceContainerHigh,
          shape: const StadiumBorder(),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              Navigator.pop(context, value);
            },
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 18, color: color ?? scheme.onSurface),
                  const SizedBox(width: 6),
                  Text(label, style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _LockedSheet extends StatelessWidget {
  const _LockedSheet({required this.essay, this.now});
  final LibraryEssay essay;
  final DateTime? now;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lock = essay.effectiveLock!;
    final where = lock.device.trim().isEmpty ? 'another device' : lock.device.trim();
    final text = lock.worker
        ? '${modeName(lock.mode)} is still writing this essay. You can read and export what is there, and edit it when it\'s done.'
        : 'Being edited in ${modeName(lock.mode) == 'Guided' ? 'Guided Generation' : modeName(lock.mode)} on $where. You can still read and export it.';
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SheetHead(essay: essay),
            const SizedBox(height: 14),
            Semantics(
              liveRegion: true,
              child: Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFF2B2418), borderRadius: BorderRadius.circular(18)),
                child: Row(
                  children: [
                    Container(
                      width: 36,
                      height: 36,
                      decoration: const BoxDecoration(color: Color(0xFF3A2F1A), shape: BoxShape.circle),
                      child: Icon(lock.worker ? Icons.auto_awesome_rounded : Icons.devices_rounded, color: const Color(0xFFFCD34D), size: 18),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(text, style: theme.textTheme.bodySmall?.copyWith(color: const Color(0xFFFDE68A), height: 1.45)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            const Row(
              children: [
                _SheetButton(icon: Icons.menu_book_rounded, label: 'Read', value: 'read'),
                SizedBox(width: 8),
                _SheetButton(icon: Icons.download_rounded, label: 'Export', value: 'export'),
              ],
            ),
            if (!lock.worker) ...[
              const SizedBox(height: 8),
              GgPrimaryButton(
                label: 'Take over editing',
                icon: Icons.back_hand_outlined,
                onPressed: () {
                  HapticFeedback.mediumImpact();
                  Navigator.pop(context, 'take');
                },
              ),
              const SizedBox(height: 8),
              Text(
                'The other device switches to read only. Nothing it saved is lost.',
                textAlign: TextAlign.center,
                style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _ActionsSheet extends StatelessWidget {
  const _ActionsSheet({required this.essay, this.essays = false});
  final LibraryEssay essay;

  /// Essays can take it (the app gave a bridge).
  final bool essays;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final hasText = essay.finished || essay.wordCount > 0;
    Widget place(IconData icon, Color tint, String title, String body, String value) => Padding(
      padding: const EdgeInsets.only(bottom: 7),
      child: Semantics(
        container: true,
        button: true,
        label: 'Keep writing in $title',
        excludeSemantics: true,
        child: Material(
          color: scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              Navigator.pop(context, value);
            },
            child: Padding(
              padding: const EdgeInsets.all(11),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(color: tint.withValues(alpha: .18), shape: BoxShape.circle),
                    child: Icon(icon, color: tint, size: 19),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleSmall),
                        Text(body, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 0, 18, 14),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _SheetHead(essay: essay),
            if (hasText) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
                child: Text('Change format', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
              ),
              SizedBox(
                height: 36,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final s in editorStyles)
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _StyleChip(style: s, selected: essay.style == s),
                      ),
                  ],
                ),
              ),
            ],
            Padding(
              padding: const EdgeInsets.fromLTRB(2, 16, 2, 8),
              child: Text('Keep writing in', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ),
            if (essays)
              place(
                Icons.history_edu_rounded,
                const Color(0xFF9AB8FF),
                'Essays',
                essay.mode == 'essays' ? 'Back to its project' : 'Carry on with the AI writer, from where it stands',
                'essays',
              ),
            place(
              Icons.edit_note_rounded,
              const Color(0xFFF09595),
              'Guided Generation',
              essay.finished ? 'Edit, humanize or export' : 'Carry on from ${essay.step.isEmpty ? 'where it stopped' : essay.step.split(' · ').last}',
              'guided',
            ),
            const SizedBox(height: 6),
            Row(
              children: [
                if (hasText) ...[const _SheetButton(icon: Icons.download_rounded, label: 'Export', value: 'export'), const SizedBox(width: 8)],
                _SheetButton(icon: Icons.delete_outline_rounded, label: 'Delete', value: 'delete', color: scheme.error),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _StyleChip extends StatelessWidget {
  const _StyleChip({required this.style, required this.selected});
  final String style;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = styleColor(style);
    return Semantics(
      container: true,
      button: true,
      selected: selected,
      label: 'Change to $style',
      excludeSemantics: true,
      child: Material(
        color: selected ? c.withValues(alpha: .22) : scheme.surfaceContainerHigh,
        shape: StadiumBorder(side: BorderSide(color: selected ? c : Colors.transparent, width: 1.4)),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: selected
              ? null
              : () {
                  HapticFeedback.selectionClick();
                  Navigator.pop(context, 'style:$style');
                },
          child: Padding(
            padding: const EdgeInsets.fromLTRB(5, 5, 12, 5),
            child: Row(
              children: [
                Container(
                  width: 20,
                  height: 20,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: c, shape: BoxShape.circle),
                  child: Text(
                    styleLetter(style),
                    style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w700),
                  ),
                ),
                const SizedBox(width: 6),
                Text(style, style: theme.textTheme.labelLarge),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Read only: the essay on paper.
class _ReaderPage extends StatelessWidget {
  const _ReaderPage({required this.essay, required this.draft});
  final LibraryEssay essay;
  final GuidedDraft draft;

  @override
  Widget build(BuildContext context) {
    final body = draft.essay?.essay ?? '';
    final refs = draft.essay?.bibliography ?? '';
    const serif = TextStyle(fontFamily: 'packages/doc_oct/Tinos', fontFamilyFallback: ['Georgia', 'serif'], color: Color(0xFF1A1A1A));
    return Theme(
      data: ggTheme(Theme.of(context).brightness),
      child: Builder(
        builder: (context) {
          final scheme = Theme.of(context).colorScheme;
          return Scaffold(
            backgroundColor: const Color(0xFF2A2A2E),
            body: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
                    child: Row(
                      children: [
                        GgCircle(
                          icon: Icons.arrow_back_rounded,
                          tooltip: 'Back',
                          background: scheme.surfaceContainerHigh,
                          foreground: scheme.onSurface,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            essay.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Colors.white),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(color: Colors.white.withValues(alpha: .1), borderRadius: BorderRadius.circular(99)),
                          child: Row(
                            children: [
                              const Icon(Icons.visibility_outlined, size: 14, color: Colors.white70),
                              const SizedBox(width: 4),
                              Text('Read only', style: Theme.of(context).textTheme.labelSmall?.copyWith(color: Colors.white70)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ListView(
                      padding: const EdgeInsets.fromLTRB(14, 6, 14, 24),
                      children: [
                        Container(
                          padding: const EdgeInsets.fromLTRB(22, 26, 22, 26),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(4)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                draftTitle(draft),
                                textAlign: TextAlign.center,
                                style: serif.copyWith(fontSize: 16, fontWeight: FontWeight.w700, height: 1.5),
                              ),
                              const SizedBox(height: 18),
                              if (body.trim().isEmpty)
                                Text(
                                  'No essay text yet.',
                                  textAlign: TextAlign.center,
                                  style: serif.copyWith(fontSize: 14, color: const Color(0xFF888888)),
                                )
                              else
                                for (final p in body.split(RegExp(r'\n\s*\n|\n')))
                                  if (p.trim().isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 10),
                                      child: Text(' ${p.trim()}', style: serif.copyWith(fontSize: 14, height: 1.8)),
                                    ),
                              if (refs.trim().isNotEmpty) ...[
                                const SizedBox(height: 16),
                                Text(
                                  'References',
                                  textAlign: TextAlign.center,
                                  style: serif.copyWith(fontSize: 14, fontWeight: FontWeight.w700),
                                ),
                                const SizedBox(height: 8),
                                for (final r in refs.split('\n'))
                                  if (r.trim().isNotEmpty)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Text(r.trim(), style: serif.copyWith(fontSize: 13, height: 1.6)),
                                    ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
