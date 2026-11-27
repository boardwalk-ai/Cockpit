import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../data/slide_themes.dart';
import '../presentation/motion.dart';
import '../presentation/slide_preview.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'guided_slides_controller.dart';
import 'guided_slides_models.dart';
import 'guided_widgets.dart';

/// Step 1: what the presentation is about, how to plan it, its look and voice.
class SlidesStartPage extends StatefulWidget {
  const SlidesStartPage({super.key, required this.controller, required this.onClose});

  final GuidedSlidesController controller;
  final VoidCallback onClose;

  @override
  State<SlidesStartPage> createState() => _SlidesStartPageState();
}

class _SlidesStartPageState extends State<SlidesStartPage> {
  GuidedSlidesController get _c => widget.controller;
  late final _prompt = TextEditingController(text: _c.draft.prompt);

  @override
  void dispose() {
    _prompt.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    FocusScope.of(context).unfocus();
    try {
      await _c.plan();
    } on Object catch (e) {
      if (mounted) guidedError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final d = _c.draft;
    final full = d.mode == DeckMode.full;
    return Column(
      children: [
        GuidedHeader(step: 0, onBack: widget.onClose, backIcon: Icons.close_rounded),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            children: [
              Enter(child: Text('Plan your slides', style: t.headlineMedium)),
              const SizedBox(height: 6),
              Enter(
                delay: const Duration(milliseconds: 60),
                child: Text("Say what you're presenting. You check every slide and its script before anything is made.",
                    style: t.bodyLarge?.copyWith(color: c.onSurfaceVariant)),
              ),
              const SizedBox(height: 20),
              Enter(
                delay: const Duration(milliseconds: 120),
                child: TextField(
                  controller: _prompt,
                  minLines: 4,
                  maxLines: 8,
                  maxLength: 8000,
                  textCapitalization: TextCapitalization.sentences,
                  onChanged: (v) => _c.edit(_c.draft.copyWith(prompt: v)),
                  decoration: InputDecoration(
                    hintText: "A 6-minute history talk on Bagan's temples for my class",
                    counterText: '',
                    filled: true,
                    fillColor: c.surfaceContainerHigh,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(OsShape.lgIncreased), borderSide: BorderSide.none),
                    contentPadding: const EdgeInsets.all(18),
                  ),
                ),
              ),
              const FieldLabel('How to plan'),
              Row(
                children: [
                  Expanded(
                    child: _ModeCard(
                      icon: Icons.auto_awesome_rounded,
                      title: 'Full deck',
                      hint: 'Every slide planned for you',
                      selected: full,
                      onTap: () => _c.edit(_c.draft.copyWith(mode: DeckMode.full)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ModeCard(
                      icon: Icons.add_card_rounded,
                      title: 'Slide by slide',
                      hint: 'Add each slide yourself',
                      selected: !full,
                      onTap: () => _c.edit(_c.draft.copyWith(mode: DeckMode.slideBySlide)),
                    ),
                  ),
                ],
              ),
              AnimatedSize(
                duration: sizeMotion(context),
                curve: OsMotion.emphasized,
                alignment: Alignment.topCenter,
                child: full
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FieldLabel('Slides', trailing: '${d.count} · ${plannedLength(d.count)}'),
                          Slider(
                            value: d.count.toDouble(),
                            min: 3,
                            max: maxSlides.toDouble(),
                            divisions: maxSlides - 3,
                            label: '${d.count}',
                            onChanged: (v) {
                              if (v.round() != d.count) HapticFeedback.selectionClick();
                              _c.edit(_c.draft.copyWith(count: v.round()));
                            },
                          ),
                        ],
                      )
                    : const SizedBox(width: double.infinity),
              ),
              const FieldLabel('Theme'),
              SizedBox(
                height: 104,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: SlideTheme.all.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 10),
                  itemBuilder: (context, i) {
                    final th = SlideTheme.all[i];
                    final on = th.name == d.theme;
                    return Pressable(
                      onTap: () {},
                      child: GestureDetector(
                        onTap: () {
                          OsHaptics.select();
                          _c.edit(_c.draft.copyWith(theme: th.name));
                        },
                        child: Semantics(
                          selected: on,
                          button: true,
                          label: th.name,
                          child: SizedBox(
                            width: 128,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                AnimatedContainer(
                                  duration: OsMotion.of(context, OsMotion.short4),
                                  padding: const EdgeInsets.all(3),
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(OsShape.md),
                                    border: Border.all(color: on ? c.primary : Colors.transparent, width: 2.5),
                                  ),
                                  child: SlidePreview(index: 0, total: 3, theme: th, radius: 8),
                                ),
                                const SizedBox(height: 6),
                                Text(th.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium?.copyWith(color: on ? c.primary : c.onSurfaceVariant)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const FieldLabel('Script tone'),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final tone in scriptTones)
                    GuidedPill(label: tone, selected: tone == d.tone, onTap: () => _c.edit(_c.draft.copyWith(tone: tone))),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
          child: SizedBox(
            width: double.infinity,
            child: GuidedPrimary(
              label: full ? 'Plan slides' : 'Start planning',
              busy: _c.busy == 'plan',
              busyLabel: 'Planning ${d.count} slides…',
              onTap: _go,
            ),
          ),
        ),
      ],
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({required this.icon, required this.title, required this.hint, required this.selected, required this.onTap});

  final IconData icon;
  final String title, hint;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final fg = selected ? c.onPrimaryContainer : c.onSurface;
    return Pressable(
      onTap: onTap,
      child: Semantics(
        selected: selected,
        button: true,
        container: true,
        child: AnimatedContainer(
          duration: OsMotion.of(context, OsMotion.medium2),
          curve: OsMotion.standard,
          decoration: BoxDecoration(
            color: selected ? c.primaryContainer : c.surfaceContainerLow,
            borderRadius: BorderRadius.circular(OsShape.lgIncreased),
            border: Border.all(color: selected ? Colors.transparent : c.outlineVariant),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(OsShape.lgIncreased),
              onTap: () {
                OsHaptics.select();
                onTap();
              },
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(icon, color: selected ? c.onPrimaryContainer : c.primary),
                    const SizedBox(height: 14),
                    Text(title, style: t.titleSmall?.copyWith(color: fg)),
                    Text(hint, style: t.bodySmall?.copyWith(color: selected ? c.onPrimaryContainer : c.onSurfaceVariant)),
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
