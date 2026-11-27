import 'package:flutter/material.dart';

import '../data/slide_themes.dart';
import '../presentation/motion.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'guided_slides_controller.dart';
import 'guided_slides_models.dart';
import 'guided_widgets.dart';

/// Step 3: what to say on each slide and how each slide comes in, as a
/// storyboard; tap a slide to edit its script and pick its transition.
class SlideScriptsPage extends StatelessWidget {
  const SlideScriptsPage({super.key, required this.controller, required this.onBack});

  final GuidedSlidesController controller;
  final VoidCallback onBack;

  GuidedSlidesController get _c => controller;

  Future<void> _all(BuildContext context) async {
    try {
      await _c.writeScripts(advance: false);
      OsHaptics.success();
    } on Object catch (e) {
      if (context.mounted) guidedError(context, e);
    }
  }

  Future<void> _tone(BuildContext context) async {
    final tone = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 8), child: Align(alignment: Alignment.centerLeft, child: Text('Tone', style: Theme.of(context).textTheme.titleLarge))),
          for (final t in scriptTones)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 24),
              title: Text(t),
              trailing: t == _c.draft.tone ? const Icon(Icons.check_rounded) : null,
              onTap: () {
                OsHaptics.select();
                Navigator.pop(context, t);
              },
            ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (tone == null || tone == _c.draft.tone || !context.mounted) return;
    _c.edit(_c.draft.copyWith(tone: tone));
    final again = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Rewrite in a $tone tone?'),
        content: const Text('Every script is written again. Your edits to the scripts are replaced.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Not now')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Rewrite all')),
        ],
      ),
    );
    if (again == true && context.mounted) await _all(context);
  }

  Future<void> _forAll(BuildContext context) async {
    final t = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('One transition for every slide', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 16),
            _TransitionGrid(selected: '', onPick: (t) => Navigator.pop(context, t)),
          ]),
        ),
      ),
    );
    if (t != null) {
      _c.transitionForAll(t);
      OsHaptics.success();
    }
  }

  void _make(BuildContext context) {
    try {
      _c.make();
    } on Object catch (e) {
      guidedError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final d = _c.draft;
    final slides = d.shown;
    final seconds = slides.fold<int>(0, (a, s) => a + spokenSeconds(s.script));
    final rewriting = _c.busy == 'scripts';
    return Column(
      children: [
        GuidedHeader(step: 2, onBack: onBack),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Script and transitions', style: t.headlineMedium),
                  const SizedBox(height: 4),
                  AnimatedSwitcher(
                    duration: OsMotion.of(context, OsMotion.medium2),
                    transitionBuilder: fadeThrough,
                    child: Text('${slides.length} slides · ${spokenLength(seconds)} spoken',
                        key: ValueKey(seconds), style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
                  ),
                  const SizedBox(height: 14),
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    GuidedPill(label: 'Rewrite all', icon: Icons.auto_awesome_rounded, busy: rewriting, onTap: _c.busy == null ? () => _all(context) : null),
                    GuidedPill(label: d.tone, icon: Icons.record_voice_over_outlined, onTap: _c.busy == null ? () => _tone(context) : null),
                    GuidedPill(label: 'Same for all', icon: Icons.animation_rounded, onTap: () => _forAll(context)),
                    GuidedPill(
                      label: 'Rehearse',
                      icon: Icons.play_arrow_rounded,
                      onTap: slides.isEmpty
                          ? null
                          : () => Navigator.of(context).push(MaterialPageRoute<void>(
                                fullscreenDialog: true,
                                builder: (_) => OsThemeScope(child: RehearsePage(draft: d)),
                              )),
                    ),
                  ]),
                  const SizedBox(height: 16),
                ]),
              ),
              for (final (i, s) in slides.indexed) ...[
                if (i > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(40, 2, 0, 2),
                    child: Row(children: [
                      Icon(Icons.south_rounded, size: 14, color: c.onSurfaceVariant),
                      const SizedBox(width: 6),
                      AnimatedSwitcher(
                        duration: OsMotion.of(context, OsMotion.medium2),
                        transitionBuilder: fadeThrough,
                        child: Container(
                          key: ValueKey(s.transition),
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(color: c.tertiaryContainer, borderRadius: BorderRadius.circular(OsShape.full)),
                          child: Text(s.transition, style: t.labelSmall?.copyWith(color: c.onTertiaryContainer)),
                        ),
                      ),
                    ]),
                  ),
                Enter(
                  delay: Duration(milliseconds: 30 * i.clamp(0, 10)),
                  child: _ScriptRow(
                    number: i + 1,
                    slide: s,
                    busy: rewriting || _c.busySlides.contains(s.id),
                    onTap: () => showModalBottomSheet<void>(
                      context: context,
                      isScrollControlled: true,
                      builder: (_) => _ScriptSheet(controller: _c, start: i),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Slides are made on Octopilot. You can close the app while they are.',
                textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
            const SizedBox(height: 10),
            GuidedPrimary(label: 'Make slides', onTap: _c.busy == null ? () => _make(context) : null),
          ]),
        ),
      ],
    );
  }
}

class _ScriptRow extends StatelessWidget {
  const _ScriptRow({required this.number, required this.slide, required this.busy, required this.onTap});

  final int number;
  final GuidedSlide slide;
  final bool busy;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final card = Material(
      color: c.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.lgIncreased), side: BorderSide(color: c.outlineVariant)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          OsHaptics.select();
          onTap();
        },
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(width: 22, child: Text('$number', style: t.labelMedium?.copyWith(color: c.onSurfaceVariant))),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(child: Text(slide.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall)),
                  const SizedBox(width: 8),
                  Text(spokenLength(spokenSeconds(slide.script)), style: t.labelSmall?.copyWith(color: c.onSurfaceVariant)),
                ]),
                const SizedBox(height: 4),
                AnimatedSwitcher(
                  duration: OsMotion.of(context, OsMotion.medium2),
                  transitionBuilder: fadeThrough,
                  child: Text(
                    slide.script.isEmpty ? 'No script yet' : slide.script,
                    key: ValueKey(slide.script),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: t.bodyMedium?.copyWith(color: slide.script.isEmpty ? c.error : c.onSurfaceVariant),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
    return Pressable(onTap: onTap, scale: 0.98, child: busy ? Shimmer(child: card) : card);
  }
}

class _TransitionGrid extends StatelessWidget {
  const _TransitionGrid({required this.selected, required this.onPick});

  final String selected;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 1.15,
      children: [
        for (final tr in slideTransitions)
          Pressable(
            onTap: () => onPick(tr.name),
            child: Semantics(
              selected: tr.name == selected,
              button: true,
              label: tr.name,
              excludeSemantics: true,
              child: AnimatedContainer(
                duration: OsMotion.of(context, OsMotion.short4),
                decoration: BoxDecoration(
                  color: tr.name == selected ? c.primary : c.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(OsShape.lg),
                ),
                child: Material(
                  type: MaterialType.transparency,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(OsShape.lg),
                    onTap: () {
                      OsHaptics.select();
                      onPick(tr.name);
                    },
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      Icon(tr.icon, size: 22, color: tr.name == selected ? c.onPrimary : c.onSurfaceVariant),
                      const SizedBox(height: 4),
                      Text(tr.name, style: t.labelMedium?.copyWith(color: tr.name == selected ? c.onPrimary : c.onSurfaceVariant)),
                    ]),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// One slide's script and transition, with the previous and next a tap away.
class _ScriptSheet extends StatefulWidget {
  const _ScriptSheet({required this.controller, required this.start});

  final GuidedSlidesController controller;
  final int start;

  @override
  State<_ScriptSheet> createState() => _ScriptSheetState();
}

class _ScriptSheetState extends State<_ScriptSheet> {
  GuidedSlidesController get _c => widget.controller;
  late var _i = widget.start;
  late final _script = TextEditingController(text: _slide?.script);
  var _play = 0;

  GuidedSlide? get _slide {
    final shown = _c.draft.shown;
    return _i < shown.length ? shown[_i] : null;
  }

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
  }

  void _changed() {
    final s = _slide;
    if (s != null && s.script != _script.text) _script.text = s.script;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    _script.dispose();
    super.dispose();
  }

  void _move(int by) {
    final n = _c.draft.shown.length;
    final next = (_i + by).clamp(0, n - 1);
    if (next == _i) return;
    setState(() {
      _i = next;
      _script.text = _slide?.script ?? '';
      _play++;
    });
  }

  Future<void> _rewrite(String length) async {
    final s = _slide;
    if (s == null) return;
    try {
      await _c.rewriteScript(s.id, length: length);
      OsHaptics.tick();
    } on Object catch (e) {
      if (mounted) guidedError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final s = _slide;
    if (s == null) return const SizedBox(height: 120);
    final n = _c.draft.shown.length;
    final busy = _c.busySlides.contains(s.id);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Expanded(
              child: AnimatedSwitcher(
                duration: OsMotion.of(context, OsMotion.medium2),
                transitionBuilder: fadeThrough,
                child: Column(key: ValueKey(s.id), crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('Slide ${_i + 1} of $n', style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)),
                  Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium),
                ]),
              ),
            ),
            CircleButton(icon: Icons.chevron_left_rounded, tooltip: 'Previous slide', onTap: _i > 0 ? () => _move(-1) : null),
            const SizedBox(width: 8),
            CircleButton(icon: Icons.chevron_right_rounded, tooltip: 'Next slide', onTap: _i < n - 1 ? () => _move(1) : null),
          ]),
          FieldLabel('Script', trailing: 'about ${spokenLength(spokenSeconds(s.script))}'),
          busy
              ? Shimmer(child: Container(height: 140, decoration: BoxDecoration(color: c.surfaceContainerHighest, borderRadius: BorderRadius.circular(OsShape.lg))))
              : TextField(
                  controller: _script,
                  minLines: 4,
                  maxLines: 9,
                  maxLength: 1500,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (v) => _c.updateSlide(s.id, (x) => x.copyWith(script: v)),
                  decoration: InputDecoration(
                    hintText: 'What you say on this slide',
                    counterText: '',
                    filled: true,
                    fillColor: c.surfaceContainerHighest,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(OsShape.lg), borderSide: BorderSide.none),
                  ),
                ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            GuidedPill(label: 'Rewrite', icon: Icons.auto_fix_high_rounded, onTap: busy ? null : () => _rewrite('')),
            GuidedPill(label: 'Shorter', icon: Icons.compress_rounded, onTap: busy || s.script.isEmpty ? null : () => _rewrite('shorter')),
            GuidedPill(label: 'Longer', icon: Icons.expand_rounded, onTap: busy || s.script.isEmpty ? null : () => _rewrite('longer')),
          ]),
          FieldLabel(_i == 0 ? 'How the deck opens' : 'Transition into this slide', trailing: s.transition),
          TransitionStage(
            transition: s.transition,
            from: _i == 0 ? 0 : _i - 1,
            to: _i,
            total: n,
            theme: SlideTheme.byName(_c.draft.theme),
            play: _play,
          ),
          const SizedBox(height: 10),
          _TransitionGrid(
            selected: s.transition,
            onPick: (tr) {
              _c.updateSlide(s.id, (x) => x.copyWith(transition: tr));
              setState(() => _play++);
            },
          ),
          const SizedBox(height: 16),
          Row(children: [
            Expanded(child: GuidedPill(label: 'Replay', icon: Icons.replay_rounded, onTap: () => setState(() => _play++))),
            const SizedBox(width: 8),
            Expanded(child: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done'))),
          ]),
        ]),
      ),
    );
  }
}

/// A run-through before making the deck: each slide's sketch comes in with
/// its transition, its script underneath. Swipe or tap to go on.
class RehearsePage extends StatefulWidget {
  const RehearsePage({super.key, required this.draft});

  final SlidesDraft draft;

  @override
  State<RehearsePage> createState() => _RehearsePageState();
}

class _RehearsePageState extends State<RehearsePage> {
  var _i = 0;

  void _go(int by) {
    final n = widget.draft.shown.length;
    final next = (_i + by).clamp(0, n - 1);
    if (next == _i) return;
    OsHaptics.select();
    setState(() => _i = next);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final slides = widget.draft.shown;
    final s = slides[_i];
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.close_rounded), tooltip: 'Close', onPressed: () => Navigator.pop(context)),
        title: Text('Rehearse · ${_i + 1} of ${slides.length}'),
      ),
      body: GestureDetector(
        onHorizontalDragEnd: (e) => _go((e.primaryVelocity ?? 0) < 0 ? 1 : -1),
        onTap: () => _go(1),
        behavior: HitTestBehavior.opaque,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          children: [
            TransitionStage(
              transition: s.transition,
              from: _i == 0 ? 0 : _i - 1,
              to: _i,
              total: slides.length,
              theme: SlideTheme.byName(widget.draft.theme),
              play: _i,
            ),
            const SizedBox(height: 16),
            Text(s.title, style: t.titleLarge),
            const SizedBox(height: 4),
            Text('${s.transition} · about ${spokenLength(spokenSeconds(s.script))}', style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)),
            const SizedBox(height: 16),
            AnimatedSwitcher(
              duration: OsMotion.of(context, OsMotion.medium4),
              transitionBuilder: fadeThrough,
              child: Text(s.script, key: ValueKey(_i), style: t.bodyLarge?.copyWith(height: 1.6)),
            ),
          ],
        ),
      ),
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          child: Row(children: [
            Expanded(child: OutlinedButton(onPressed: _i > 0 ? () => _go(-1) : null, child: const Text('Back'))),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                onPressed: _i < slides.length - 1 ? () => _go(1) : () => Navigator.pop(context),
                child: Text(_i < slides.length - 1 ? 'Next slide' : 'Finish'),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
