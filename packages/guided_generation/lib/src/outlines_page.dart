import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_page.dart';
import 'draft_store.dart';
import 'host.dart';
import 'models.dart';
import 'theme.dart';
import 'widgets.dart';

/// Step 2: the outline. Hein's reading stays open at the top; Lily makes
/// sections (a whole outline, one more, or one on the student's own title);
/// the student picks, edits, hides and reorders them, then confirms.
class GuidedOutlinesPage extends ConsumerStatefulWidget {
  const GuidedOutlinesPage({super.key, this.resume = false});

  /// Continue: an essay already past its outline goes on to where it was.
  final bool resume;

  @override
  ConsumerState<GuidedOutlinesPage> createState() => _GuidedOutlinesPageState();
}

/// The filter pills: all, or one type.
const _filters = ['All', 'Introduction', 'Body Paragraph', 'Conclusion'];

class _GuidedOutlinesPageState extends ConsumerState<GuidedOutlinesPage> {
  GuidedDraft? _draft;
  bool _loaded = false;
  String _filter = 'All';
  bool _showHidden = false;

  /// What Lily is making: 'auto', 'single' or 'build'.
  String? _busy;
  String? _notice;
  final _newTimers = <Timer>[];

  @override
  void initState() {
    super.initState();
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted) return;
      setState(() {
        // "New" tags are for this visit only.
        _draft = d?.copyWith(
          outlines: [for (final c in d.outlines) c.copyWith(isNew: false)],
          step: d.step.index < GuidedStep.outlines.index ? GuidedStep.outlines : d.step,
        );
        _loaded = true;
      });
      if (_draft != null) ref.read(draftStoreProvider).save(_draft!);
      if (widget.resume && (_draft?.step.index ?? 0) >= GuidedStep.configuration.index) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _toConfig();
        });
      }
    });
  }

  @override
  void dispose() {
    for (final t in _newTimers) {
      t.cancel();
    }
    super.dispose();
  }

  List<OutlineCard> get _cards => _draft?.outlines ?? const [];

  void _set(List<OutlineCard> cards) {
    final d = _draft;
    if (d == null) return;
    final next = d.copyWith(outlines: cards);
    setState(() => _draft = next);
    ref.read(draftStoreProvider).save(next);
  }

  void _say(String message) {
    HapticFeedback.lightImpact();
    setState(() => _notice = message);
  }

  // ── Lily ───────────────────────────────────────────────────────────────

  Future<void> _generate(String mode, {String? type, String? title}) async {
    final analysis = _draft?.analysis;
    if (analysis == null || _busy != null) return;
    setState(() {
      _busy = mode;
      _notice = null;
    });
    try {
      final made = await ref.read(guidedApiProvider).outlines(analysis, mode: mode, type: type, title: title);
      if (!mounted) return;
      _set(sortOutlines([...made, ..._cards]));
      // The web's 15 seconds of "New".
      final ids = {for (final c in made) c.id};
      _newTimers.add(Timer(const Duration(seconds: 15), () {
        if (mounted) _set([for (final c in _cards) ids.contains(c.id) ? c.copyWith(isNew: false) : c]);
      }));
    } on GuidedApiException catch (e) {
      if (mounted) _say(e.message);
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _addSection() async {
    final type = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text('Add one section', style: Theme.of(context).textTheme.titleMedium),
            ),
            for (final t in outlineTypes)
              ListTile(
                leading: Icon(_typeIcon(t)),
                title: Text(t),
                onTap: () => Navigator.pop(context, t),
              ),
          ],
        ),
      ),
    );
    if (type != null) await _generate('single', type: type);
  }

  Future<void> _buildMyWay() async {
    final made = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      builder: (context) => const _BuildSheet(),
    );
    if (made != null) await _generate('build', type: made.$1, title: made.$2);
  }

  // ── Cards ──────────────────────────────────────────────────────────────

  void _toggle(OutlineCard card) {
    HapticFeedback.selectionClick();
    _set([for (final c in _cards) c.id == card.id ? c.copyWith(selected: !c.selected) : c]);
  }

  void _hide(OutlineCard card, bool hidden) =>
      _set([for (final c in _cards) c.id == card.id ? c.copyWith(hidden: hidden, selected: hidden ? false : c.selected) : c]);

  Future<void> _edit(OutlineCard card) async {
    final edited = await showModalBottomSheet<(String, String)>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _EditSheet(card: card),
    );
    if (edited == null) return;
    _set([for (final c in _cards) c.id == card.id ? c.copyWith(title: edited.$1, description: edited.$2) : c]);
  }

  /// Within a type only, as on the web.
  /// [to] is where it lands once taken out of [shown].
  void _reorder(List<OutlineCard> shown, int from, int to) {
    if (from == to) return;
    final moved = moveOutline(_cards, shown, from, to);
    if (moved == null) {
      HapticFeedback.heavyImpact();
      _say('${shown[from].type} sections stay with their own type.');
      return;
    }
    HapticFeedback.selectionClick();
    _set(moved);
  }

  Future<void> _confirm() async {
    final chosen = _draft?.chosen ?? const [];
    if (chosen.isEmpty) {
      _say('Pick at least one section for your essay.');
      return;
    }
    final go = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      builder: (context) => _ConfirmSheet(chosen: chosen),
    );
    if (go != true || !mounted) return;
    final d = _draft!.copyWith(step: _draft!.step.index > GuidedStep.configuration.index ? _draft!.step : GuidedStep.configuration);
    await ref.read(draftStoreProvider).save(d);
    if (!mounted) return;
    setState(() {
      _draft = d;
      _notice = null;
    });
    await _toConfig();
  }

  Future<void> _toConfig() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => GuidedConfigPage(resume: widget.resume),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: SlideTransition(position: Tween(begin: const Offset(.06, 0), end: Offset.zero).animate(t), child: child),
          );
        },
      ),
    );
    // Back from step 3: its saves stay; reload so they aren't overwritten.
    final d = await ref.read(draftStoreProvider).load();
    if (mounted && d != null) setState(() => _draft = d);
  }

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return Theme(
      data: ggTheme(Theme.of(context).brightness),
      child: Builder(builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final draft = _draft;
        final analysis = draft?.analysis;
        final active = [for (final c in _cards) if (!c.hidden) c];
        final hidden = [for (final c in _cards) if (c.hidden) c];
        final shown = [for (final c in active) if (_filter == 'All' || c.type == _filter) c];
        final chosen = draft?.chosen.length ?? 0;
        return ValueListenableBuilder<GuidedAccount?>(
          valueListenable: host.account,
          builder: (context, account, _) => Scaffold(
            backgroundColor: scheme.surface,
            drawer: host.menu?.call(context),
            body: SafeArea(
              child: Column(
                children: [
                  GgTopBar(account: account, hasMenu: host.menu != null, title: 'Outlines', step: 2),
                  Expanded(
                    child: !_loaded
                        ? const Center(child: CircularProgressIndicator())
                        : analysis == null
                            ? _Nothing(onBack: () => Navigator.of(context).maybePop())
                            : CustomScrollView(
                                slivers: [
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                                    sliver: SliverToBoxAdapter(
                                      child: GgAnalysisCard(draft: draft!, analysis: analysis, title: 'Your assignment'),
                                    ),
                                  ),
                                  SliverToBoxAdapter(
                                    child: SingleChildScrollView(
                                      scrollDirection: Axis.horizontal,
                                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                                      child: Row(
                                        children: [
                                          for (final f in _filters) ...[
                                            GgPill(
                                              icon: f == 'All' ? Icons.view_agenda_outlined : _typeIcon(f),
                                              label: f == 'All'
                                                  ? 'All · ${active.length}'
                                                  : f == 'Body Paragraph'
                                                      ? 'Body'
                                                      : f,
                                              selected: _filter == f,
                                              tonal: true,
                                              onTap: () => setState(() => _filter = f),
                                              semantics: 'Show ${f == 'All' ? 'all sections' : f}',
                                            ),
                                            const SizedBox(width: 6),
                                          ],
                                        ],
                                      ),
                                    ),
                                  ),
                                  if (active.isEmpty)
                                    SliverToBoxAdapter(child: _Empty(busy: _busy == 'auto', onAuto: () => _generate('auto')))
                                  else
                                    SliverPadding(
                                      padding: const EdgeInsets.symmetric(horizontal: 16),
                                      sliver: SliverReorderableList(
                                        itemCount: shown.length,
                                        onReorderItem: (from, to) => _reorder(shown, from, to),
                                        proxyDecorator: (child, _, a) => AnimatedBuilder(
                                          animation: a,
                                          builder: (_, child) => Transform.scale(
                                            scale: 1 + .03 * Curves.easeOut.transform(a.value),
                                            child: Material(type: MaterialType.transparency, child: child),
                                          ),
                                          child: child,
                                        ),
                                        itemBuilder: (context, i) => _OutlineTile(
                                          key: ValueKey(shown[i].id),
                                          index: i,
                                          card: shown[i],
                                          onToggle: () => _toggle(shown[i]),
                                          onEdit: () => _edit(shown[i]),
                                          onHide: () => _hide(shown[i], true),
                                        ),
                                      ),
                                    ),
                                  if (hidden.isNotEmpty)
                                    SliverToBoxAdapter(
                                      child: Padding(
                                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            GgPill(
                                              icon: _showHidden ? Icons.expand_less_rounded : Icons.expand_more_rounded,
                                              label: 'Hidden · ${hidden.length}',
                                              tonal: true,
                                              onTap: () => setState(() => _showHidden = !_showHidden),
                                            ),
                                            AnimatedSize(
                                              duration: ggSizeMotion(context, const Duration(milliseconds: 260)),
                                              curve: Curves.easeOutCubic,
                                              child: !_showHidden
                                                  ? const SizedBox(width: double.infinity)
                                                  : Column(
                                                      children: [
                                                        for (final c in hidden)
                                                          _HiddenTile(card: c, onShow: () => _hide(c, false)),
                                                      ],
                                                    ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  const SliverToBoxAdapter(child: SizedBox(height: 16)),
                                ],
                              ),
                  ),
                  if (analysis != null)
                    _Actions(
                      busy: _busy,
                      chosen: chosen,
                      notice: _notice,
                      confirmed: draft?.step == GuidedStep.configuration,
                      onAuto: () => _generate('auto'),
                      onAdd: _addSection,
                      onBuild: _buildMyWay,
                      onConfirm: _confirm,
                    ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}

IconData _typeIcon(String type) => switch (type) {
      'Introduction' => Icons.start_rounded,
      'Conclusion' => Icons.flag_outlined,
      _ => Icons.notes_rounded,
    };

class _OutlineTile extends StatelessWidget {
  const _OutlineTile({
    super.key,
    required this.index,
    required this.card,
    required this.onToggle,
    required this.onEdit,
    required this.onHide,
  });

  final int index;
  final OutlineCard card;
  final VoidCallback onToggle, onEdit, onHide;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final on = card.selected;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: AnimatedContainer(
        duration: ggMotion(context, const Duration(milliseconds: 240)),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: on ? Color.alphaBlend(GgTokens.red.withValues(alpha: .08), scheme.surfaceContainerLow) : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: on ? GgTokens.red.withValues(alpha: .5) : Colors.transparent, width: 1.2),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(24),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 4, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    checked: on,
                    label: on ? 'Picked: ${card.title}' : 'Pick ${card.title}',
                    excludeSemantics: true,
                    child: AnimatedContainer(
                      duration: ggMotion(context, const Duration(milliseconds: 220)),
                      width: 24,
                      height: 24,
                      margin: const EdgeInsets.only(top: 2),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: on ? GgTokens.red : Colors.transparent,
                        border: Border.all(color: on ? GgTokens.red : scheme.outline, width: 1.5),
                      ),
                      child: on ? const Icon(Icons.check_rounded, size: 16, color: Colors.white) : null,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(card.type, style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                            if (card.isNew) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 1),
                                decoration: BoxDecoration(color: scheme.tertiaryContainer, borderRadius: BorderRadius.circular(99)),
                                child: Text('New', style: theme.textTheme.labelSmall?.copyWith(color: scheme.onTertiaryContainer)),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(card.title, style: theme.textTheme.titleMedium),
                        if (card.description.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(card.description, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                        for (final b in card.bullets)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text('•  $b', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                          ),
                      ],
                    ),
                  ),
                  Column(
                    children: [
                      PopupMenuButton<String>(
                        tooltip: 'Section options',
                        icon: Icon(Icons.more_vert_rounded, color: scheme.onSurfaceVariant),
                        onSelected: (v) => v == 'edit' ? onEdit() : onHide(),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit'))),
                          PopupMenuItem(value: 'hide', child: ListTile(leading: Icon(Icons.visibility_off_outlined), title: Text('Hide'))),
                        ],
                      ),
                      ReorderableDragStartListener(
                        index: index,
                        child: Semantics(
                          label: 'Move ${card.title}',
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Icon(Icons.drag_indicator_rounded, color: scheme.onSurfaceVariant),
                          ),
                        ),
                      ),
                    ],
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

class _HiddenTile extends StatelessWidget {
  const _HiddenTile({required this.card, required this.onShow});
  final OutlineCard card;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 6, 10),
        decoration: BoxDecoration(borderRadius: BorderRadius.circular(20), border: Border.all(color: scheme.outlineVariant)),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(card.type, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                  Text(card.title, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                ],
              ),
            ),
            TextButton(onPressed: onShow, child: const Text('Show')),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.busy, required this.onAuto});
  final bool busy;
  final VoidCallback onAuto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 28, 32, 8),
      child: Column(
        children: [
          Icon(Icons.account_tree_outlined, size: 36, color: scheme.onSurfaceVariant),
          const SizedBox(height: 12),
          Text(busy ? 'Lily is drafting your outline…' : 'Start your outline', style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            busy
                ? 'An introduction, body paragraphs and a conclusion, from your assignment.'
                : 'Lily drafts a full outline from your assignment. You pick what goes in.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

class _Nothing extends StatelessWidget {
  const _Nothing({required this.onBack});
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('Start with your assignment', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              GgPill(icon: Icons.arrow_back_rounded, label: 'Back', tonal: true, onTap: onBack),
            ],
          ),
        ),
      );
}

class _Actions extends StatelessWidget {
  const _Actions({
    required this.busy,
    required this.chosen,
    required this.notice,
    required this.confirmed,
    required this.onAuto,
    required this.onAdd,
    required this.onBuild,
    required this.onConfirm,
  });

  final String? busy;
  final int chosen;
  final String? notice;
  final bool confirmed;
  final VoidCallback onAuto, onAdd, onBuild, onConfirm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 220)),
            child: notice == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Row(
                        children: [
                          Icon(Icons.info_outline_rounded, size: 18, color: scheme.error),
                          const SizedBox(width: 8),
                          Expanded(child: Text(notice!, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error))),
                        ],
                      ),
                    ),
                  ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                GgPill(icon: Icons.auto_awesome_rounded, label: 'Auto outline', busy: busy == 'auto', tonal: true, onTap: onAuto),
                const SizedBox(width: 6),
                GgPill(icon: Icons.add_rounded, label: 'Add section', busy: busy == 'single', tonal: true, onTap: onAdd),
                const SizedBox(width: 6),
                GgPill(icon: Icons.edit_rounded, label: 'Build my way', busy: busy == 'build', tonal: true, onTap: onBuild),
              ],
            ),
          ),
          const SizedBox(height: 10),
          Semantics(
            button: true,
            label: 'Confirm outline',
            excludeSemantics: true,
            child: SizedBox(
              height: 52,
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: chosen > 0 ? GgTokens.red : scheme.surfaceContainerHighest,
                  foregroundColor: chosen > 0 ? Colors.white : scheme.onSurfaceVariant,
                  shape: const StadiumBorder(),
                  textStyle: theme.textTheme.titleSmall,
                ),
                onPressed: onConfirm,
                child: Text(
                  chosen == 0
                      ? 'Confirm outline'
                      : confirmed
                          ? 'Outline confirmed · $chosen'
                          : 'Confirm outline · $chosen selected',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BuildSheet extends StatefulWidget {
  const _BuildSheet();

  @override
  State<_BuildSheet> createState() => _BuildSheetState();
}

class _BuildSheetState extends State<_BuildSheet> {
  String _type = 'Body Paragraph';
  final _title = TextEditingController();
  bool _tried = false;

  @override
  void dispose() {
    _title.dispose();
    super.dispose();
  }

  void _make() {
    final t = _title.text.trim();
    if (t.isEmpty) {
      setState(() => _tried = true);
      return;
    }
    Navigator.pop(context, (_type, t));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Build my way', style: theme.textTheme.titleLarge),
          const SizedBox(height: 4),
          Text('Name the section; Lily writes it around your idea.', style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'Introduction', label: Text('Intro')),
              ButtonSegment(value: 'Body Paragraph', label: Text('Body')),
              ButtonSegment(value: 'Conclusion', label: Text('End')),
            ],
            selected: {_type},
            showSelectedIcon: false,
            onSelectionChanged: (s) => setState(() => _type = s.first),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            autofocus: true,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() => _tried = false),
            onSubmitted: (_) => _make(),
            decoration: InputDecoration(
              labelText: 'Section title',
              hintText: 'How tourism is changing Bagan',
              errorText: _tried ? 'Give the section a title' : null,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(16)),
            ),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 50,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: GgTokens.red, foregroundColor: Colors.white, shape: const StadiumBorder()),
              onPressed: _make,
              child: const Text('Make this section'),
            ),
          ),
        ],
      ),
    );
  }
}

class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.card});
  final OutlineCard card;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  late final _title = TextEditingController(text: widget.card.title);
  late final _body = TextEditingController(text: widget.card.description);
  bool _tried = false;

  @override
  void dispose() {
    _title.dispose();
    _body.dispose();
    super.dispose();
  }

  void _save() {
    if (_title.text.trim().isEmpty) {
      setState(() => _tried = true);
      return;
    }
    Navigator.pop(context, (_title.text.trim(), _body.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final border = OutlineInputBorder(borderRadius: BorderRadius.circular(16));
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Edit section', style: theme.textTheme.titleLarge),
          Text(widget.card.type, style: theme.textTheme.bodyMedium),
          const SizedBox(height: 16),
          TextField(
            controller: _title,
            textCapitalization: TextCapitalization.sentences,
            onChanged: (_) => setState(() => _tried = false),
            decoration: InputDecoration(labelText: 'Title', border: border, errorText: _tried ? 'Give the section a title' : null),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _body,
            minLines: 3,
            maxLines: 6,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(labelText: 'What it covers', border: border, alignLabelWithHint: true),
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 50,
            child: FilledButton(
              style: FilledButton.styleFrom(backgroundColor: GgTokens.red, foregroundColor: Colors.white, shape: const StadiumBorder()),
              onPressed: _save,
              child: const Text('Save'),
            ),
          ),
        ],
      ),
    );
  }
}

class _ConfirmSheet extends StatelessWidget {
  const _ConfirmSheet({required this.chosen});
  final List<OutlineCard> chosen;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: .6,
      maxChildSize: .9,
      builder: (context, scroll) => Column(
        children: [
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              children: [
                Text('Your outline', style: theme.textTheme.titleLarge),
                Text('${chosen.length} sections, in this order', style: theme.textTheme.bodyMedium),
                const SizedBox(height: 12),
                for (final (i, c) in chosen.indexed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: scheme.secondaryContainer,
                      child: Text('${i + 1}', style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSecondaryContainer)),
                    ),
                    title: Text(c.title),
                    subtitle: Text(c.type),
                  ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
              child: Row(
                children: [
                  GgPill(icon: Icons.close_rounded, label: 'Not yet', tonal: true, onTap: () => Navigator.pop(context, false)),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SizedBox(
                      height: 50,
                      child: FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: GgTokens.red, foregroundColor: Colors.white, shape: const StadiumBorder()),
                        onPressed: () => Navigator.pop(context, true),
                        child: const Text('Use this outline'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
