import 'package:flutter/material.dart';

import '../data/slide_themes.dart';
import '../presentation/motion.dart';
import '../presentation/slide_preview.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'guided_slides_controller.dart';
import 'guided_slides_models.dart';
import 'guided_widgets.dart';

/// Step 2: the slide plan. Every slide's title, what it shows and its layout,
/// to reorder (hold and drag), hide (swipe left), edit (tap) and add to.
class SlidePlanPage extends StatelessWidget {
  const SlidePlanPage({super.key, required this.controller, required this.onBack});

  final GuidedSlidesController controller;
  final VoidCallback onBack;

  GuidedSlidesController get _c => controller;

  Future<void> _replan(BuildContext context) async {
    if (_c.draft.slides.isNotEmpty) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Plan the deck again?'),
          content: const Text('Every slide is planned afresh. Your edits to this plan are replaced.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('Plan again')),
          ],
        ),
      );
      if (ok != true) return;
    }
    try {
      await _c.replan();
      OsHaptics.success();
    } on Object catch (e) {
      if (context.mounted) guidedError(context, e);
    }
  }

  Future<void> _add(BuildContext context) async {
    final topic = await showModalBottomSheet<String>(context: context, isScrollControlled: true, builder: (_) => const _AddSheet());
    if (topic == null) return;
    try {
      await _c.addSlide(topic);
      OsHaptics.tick();
    } on Object catch (e) {
      if (context.mounted) guidedError(context, e);
    }
  }

  Future<void> _scripts(BuildContext context) async {
    try {
      await _c.writeScripts();
    } on Object catch (e) {
      if (context.mounted) guidedError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final d = _c.draft;
    final theme = SlideTheme.byName(d.theme);
    final shown = d.shown.length;
    final planning = _c.busy == 'plan';
    return Column(
      children: [
        GuidedHeader(step: 1, onBack: onBack),
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
            header: Padding(
              padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Slide plan', style: t.headlineMedium),
                  const SizedBox(height: 4),
                  AnimatedSwitcher(
                    duration: OsMotion.of(context, OsMotion.medium2),
                    transitionBuilder: fadeThrough,
                    child: Text(
                      '$shown slide${shown == 1 ? '' : 's'} · ${d.theme} · ${plannedLength(shown)}',
                      key: ValueKey('$shown${d.theme}'),
                      style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      GuidedPill(label: 'Auto plan', icon: Icons.auto_awesome_rounded, busy: planning, onTap: _c.busy == null ? () => _replan(context) : null),
                      GuidedPill(
                        label: 'Theme',
                        icon: Icons.palette_outlined,
                        onTap: () async {
                          final name = await pickTheme(context, d.theme);
                          if (name != null) _c.edit(_c.draft.copyWith(theme: name));
                        },
                      ),
                    ],
                  ),
                ],
              ),
            ),
            footer: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (d.slides.isEmpty && _c.busy != 'add')
                  Enter(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 28),
                      child: Column(children: [
                        Icon(Icons.view_carousel_outlined, size: 40, color: c.primary),
                        const SizedBox(height: 10),
                        Text('Add your first slide', style: t.titleMedium),
                        const SizedBox(height: 4),
                        Text('Say what it is about, or let the planner pick.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
                      ]),
                    ),
                  ),
                _AddCard(busy: _c.busy == 'add', enabled: _c.busy == null && d.slides.length < maxSlides, onTap: () => _add(context)),
                if (d.slides.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Text('Hold and drag to reorder · Swipe left to hide', textAlign: TextAlign.center, style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                  ),
              ],
            ),
            itemCount: d.slides.length,
            onReorderStart: (_) => OsHaptics.select(),
            onReorderItem: (a, b) {
              OsHaptics.tick();
              _c.reorder(a, b);
            },
            proxyDecorator: (child, _, a) => AnimatedBuilder(
              animation: a,
              builder: (_, child) => Transform.scale(scale: 1 + 0.03 * a.value, child: Material(elevation: 6 * a.value, color: Colors.transparent, borderRadius: BorderRadius.circular(OsShape.lgIncreased), child: child)),
              child: child,
            ),
            itemBuilder: (context, i) {
              final s = d.slides[i];
              final number = d.slides.take(i + 1).where((x) => !x.hidden).length;
              return Padding(
                key: ValueKey(s.id),
                padding: const EdgeInsets.only(bottom: 8),
                child: Enter(
                  delay: Duration(milliseconds: 30 * i.clamp(0, 10)),
                  child: Dismissible(
                    key: ValueKey('swipe-${s.id}'),
                    direction: DismissDirection.endToStart,
                    confirmDismiss: (_) async {
                      OsHaptics.select();
                      _c.toggleHidden(s.id);
                      return false;
                    },
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 24),
                      decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(OsShape.lgIncreased)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(s.hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined, color: c.onSecondaryContainer),
                        const SizedBox(width: 8),
                        Text(s.hidden ? 'Show' : 'Hide', style: t.labelLarge?.copyWith(color: c.onSecondaryContainer)),
                      ]),
                    ),
                    child: _SlideCard(
                      slide: s,
                      number: s.hidden ? null : number,
                      index: i,
                      total: d.slides.length,
                      theme: theme,
                      busy: _c.busySlides.contains(s.id),
                      onTap: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => _EditSheet(controller: _c, id: s.id),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: GuidedPrimary(
              label: 'Write scripts',
              busy: _c.busy == 'scripts',
              busyLabel: 'Writing $shown scripts…',
              onTap: _c.busy == null && shown > 0 ? () => _scripts(context) : null,
            ),
          ),
        ),
      ],
    );
  }
}

class _SlideCard extends StatelessWidget {
  const _SlideCard({required this.slide, required this.number, required this.index, required this.total, required this.theme, required this.busy, required this.onTap});

  final GuidedSlide slide;
  final int? number;
  final int index, total;
  final SlideTheme? theme;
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
          padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
          child: Row(
            children: [
              SizedBox(width: 20, child: Text(number == null ? '–' : '$number', style: t.labelMedium?.copyWith(color: c.onSurfaceVariant))),
              SizedBox(width: 72, child: SlidePreview(index: index, total: total, theme: theme, ready: !busy)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSwitcher(
                      duration: OsMotion.of(context, OsMotion.medium2),
                      transitionBuilder: fadeThrough,
                      child: Text(slide.title.isEmpty ? 'Untitled slide' : slide.title,
                          key: ValueKey(slide.title), maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: c.tertiaryContainer, borderRadius: BorderRadius.circular(OsShape.full)),
                      child: Text(slide.direction, style: t.labelSmall?.copyWith(color: c.onTertiaryContainer)),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Icon(slide.hidden ? Icons.visibility_off_outlined : Icons.drag_indicator_rounded, size: 20, color: c.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
    return Semantics(
      label: slide.hidden ? 'Hidden slide' : 'Slide $number',
      child: AnimatedOpacity(
        duration: OsMotion.of(context, OsMotion.medium2),
        opacity: slide.hidden ? 0.45 : 1,
        child: busy ? Shimmer(child: card) : card,
      ),
    );
  }
}

class _AddCard extends StatelessWidget {
  const _AddCard({required this.busy, required this.enabled, required this.onTap});

  final bool busy, enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final child = Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.lgIncreased), side: BorderSide(color: c.outline)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: enabled && !busy
            ? () {
                OsHaptics.select();
                onTap();
              }
            : null,
        child: SizedBox(
          height: 56,
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            if (busy)
              SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: c.primary))
            else
              Icon(Icons.add_rounded, color: enabled ? c.primary : c.onSurface.withValues(alpha: 0.38)),
            const SizedBox(width: 8),
            Text(busy ? 'Planning a slide…' : 'Add slide', style: t.labelLarge?.copyWith(color: enabled ? c.primary : c.onSurface.withValues(alpha: 0.38))),
          ]),
        ),
      ),
    );
    return Pressable(onTap: enabled ? onTap : null, child: busy ? Shimmer(child: child) : child);
  }
}

class _AddSheet extends StatefulWidget {
  const _AddSheet();

  @override
  State<_AddSheet> createState() => _AddSheetState();
}

class _AddSheetState extends State<_AddSheet> {
  final _topic = TextEditingController();

  @override
  void dispose() {
    _topic.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, 16 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Add a slide', style: t.titleLarge),
          const SizedBox(height: 4),
          Text('What is it about? Leave it empty and the planner picks what comes next.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant)),
          const SizedBox(height: 16),
          TextField(
            controller: _topic,
            autofocus: true,
            maxLength: 300,
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (v) => Navigator.pop(context, v.trim()),
            decoration: InputDecoration(
              hintText: 'The 2016 earthquake',
              counterText: '',
              filled: true,
              fillColor: c.surfaceContainerHigh,
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(OsShape.lg), borderSide: BorderSide.none),
            ),
          ),
          const SizedBox(height: 16),
          GuidedPrimary(label: 'Add slide', icon: Icons.add_rounded, onTap: () => Navigator.pop(context, _topic.text.trim())),
        ],
      ),
    );
  }
}

/// One slide, edited in place: title, content, layout; or redone by the planner.
class _EditSheet extends StatefulWidget {
  const _EditSheet({required this.controller, required this.id});

  final GuidedSlidesController controller;
  final String id;

  @override
  State<_EditSheet> createState() => _EditSheetState();
}

class _EditSheetState extends State<_EditSheet> {
  GuidedSlidesController get _c => widget.controller;
  GuidedSlide? get _slide => _c.draft.slides.where((s) => s.id == widget.id).firstOrNull;
  late final _title = TextEditingController(text: _slide?.title);
  late final _content = TextEditingController(text: _slide?.content);

  @override
  void initState() {
    super.initState();
    _c.addListener(_changed);
  }

  void _changed() {
    final s = _slide;
    if (s == null) return;
    // the planner rewrote it: show the new words
    if (s.title != _title.text) _title.text = s.title;
    if (s.content != _content.text) _content.text = s.content;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _c.removeListener(_changed);
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  Future<void> _rewrite() async {
    try {
      await _c.rewriteSlide(widget.id);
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
    final d = _c.draft;
    final i = d.slides.indexOf(s);
    final number = s.hidden ? null : d.slides.take(i + 1).where((x) => !x.hidden).length;
    final busy = _c.busySlides.contains(s.id);
    InputDecoration field(String hint) => InputDecoration(
          hintText: hint,
          counterText: '',
          filled: true,
          fillColor: c.surfaceContainerHighest,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(OsShape.lg), borderSide: BorderSide.none),
        );
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              SizedBox(width: 112, child: SlidePreview(index: i, total: d.slides.length, theme: SlideTheme.byName(d.theme), ready: !busy, radius: 8)),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(number == null ? 'Hidden slide' : 'Slide $number of ${d.shown.length}', style: t.labelMedium?.copyWith(color: c.onSurfaceVariant)),
                  Text(s.title.isEmpty ? 'Untitled slide' : s.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: t.titleMedium),
                ]),
              ),
              CircleButton(
                icon: s.hidden ? Icons.visibility_outlined : Icons.visibility_off_outlined,
                tooltip: s.hidden ? 'Show slide' : 'Hide slide',
                onTap: () => _c.toggleHidden(s.id),
              ),
            ]),
            const FieldLabel('Title'),
            TextField(
              controller: _title,
              maxLength: 120,
              enabled: !busy,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (v) => _c.updateSlide(s.id, (x) => x.copyWith(title: v)),
              decoration: field('Building 10,000 temples'),
            ),
            const FieldLabel('Content'),
            TextField(
              controller: _content,
              minLines: 3,
              maxLines: 6,
              maxLength: 800,
              enabled: !busy,
              textCapitalization: TextCapitalization.sentences,
              onChanged: (v) => _c.updateSlide(s.id, (x) => x.copyWith(content: v)),
              decoration: field('What the slide shows'),
            ),
            const FieldLabel('Layout'),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final dir in slideDirections)
                  GuidedPill(
                    label: dir.name,
                    icon: dir.icon,
                    selected: dir.name == s.direction,
                    onTap: busy ? null : () => _c.updateSlide(s.id, (x) => x.copyWith(direction: dir.name)),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            Row(children: [
              GuidedPill(label: 'Rewrite', icon: Icons.auto_fix_high_rounded, busy: busy, onTap: _rewrite),
              const SizedBox(width: 8),
              CircleButton(
                icon: Icons.delete_outline_rounded,
                tooltip: 'Delete slide',
                onTap: busy
                    ? null
                    : () {
                        Navigator.pop(context);
                        _c.removeSlide(s.id);
                      },
              ),
              const Spacer(),
              FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
            ]),
          ],
        ),
      ),
    );
  }
}
