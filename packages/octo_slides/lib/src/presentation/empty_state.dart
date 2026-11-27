import 'package:flutter/material.dart';

import '../data/models.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'motion.dart';

/// A starter: a way in, and the sentence it starts.
typedef Starter = ({IconData icon, String title, String hint, String text});

const starters = <Starter>[
  (
    icon: Icons.menu_book_outlined,
    title: 'From my notes',
    hint: 'Class topic or lecture',
    text: 'A class presentation from my notes on ',
  ),
  (
    icon: Icons.picture_as_pdf_outlined,
    title: 'From a PDF',
    hint: 'Report, paper, chapter',
    text: 'Turn this PDF into a short deck',
  ),
  (
    icon: Icons.lightbulb_outline_rounded,
    title: 'Pitch an idea',
    hint: 'Problem, plan, ask',
    text: 'A pitch deck for my idea: ',
  ),
  (
    icon: Icons.auto_stories_outlined,
    title: 'Book or film report',
    hint: 'Plot, themes, opinion',
    text: 'A book report on ',
  ),
];

/// A new chat before anything is sent: one question, four ways in, and the
/// deck still being designed, if there is one.
class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.onStarter,
    this.inProgress,
    this.onOpen,
    this.onGuided,
  });

  final ValueChanged<Starter> onStarter;
  final DeckSummary? inProgress;
  final ValueChanged<DeckSummary>? onOpen;

  /// Plan the deck step by step first; null hides the card.
  final VoidCallback? onGuided;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final deck = inProgress;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight - 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              if (deck != null)
                Enter(
                  child: Material(
                    color: c.surfaceContainerLow,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(OsShape.lg),
                      side: BorderSide(color: c.outlineVariant),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: ListTile(
                      onTap: onOpen == null ? null : () => onOpen!(deck),
                      leading: SizedBox(
                        width: 20,
                        height: 20,
                        child: deck.status == DeckStatus.waiting
                            ? Icon(
                                Icons.help_outline_rounded,
                                size: 20,
                                color: c.primary,
                              )
                            : CircularProgressIndicator(
                                strokeWidth: 2.4,
                                color: c.primary,
                              ),
                      ),
                      title: Text(
                        deck.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.titleSmall,
                      ),
                      subtitle: Text(
                        deck.status == DeckStatus.waiting
                            ? 'The designer has a question'
                            : (deck.progress ?? 'Designing'),
                        style: t.bodySmall?.copyWith(color: c.primary),
                      ),
                      trailing: const Icon(Icons.chevron_right_rounded),
                    ),
                  ),
                )
              else
                const SizedBox.shrink(),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Enter(
                      scale: 0.8,
                      child: Container(
                        width: 52,
                        height: 52,
                        decoration: BoxDecoration(
                          color: c.primaryContainer,
                          borderRadius: BorderRadius.circular(OsShape.lg),
                        ),
                        child: Icon(
                          Icons.slideshow_rounded,
                          size: 28,
                          color: c.onPrimaryContainer,
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Enter(
                      delay: const Duration(milliseconds: 60),
                      child: Text(
                        'What are we presenting?',
                        style: t.headlineMedium,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Enter(
                      delay: const Duration(milliseconds: 120),
                      child: Text(
                        'Describe it, or add a file and the designer builds the deck from it.',
                        style: t.bodyLarge?.copyWith(color: c.onSurfaceVariant),
                      ),
                    ),
                  ],
                ),
              ),
              // two rows of equal-height cards that grow with their text
              // (large font sizes, small phones)
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (onGuided != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _GuidedCard(onTap: onGuided!),
                    ),
                  for (var r = 0; r < starters.length; r += 2)
                    Padding(
                      padding: EdgeInsets.only(top: r == 0 ? 0 : 10),
                      child: IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (
                              var i = r;
                              i < r + 2 && i < starters.length;
                              i++
                            ) ...[
                              if (i > r) const SizedBox(width: 10),
                              Expanded(
                                child: _StarterCard(
                                  starter: starters[i],
                                  index: i,
                                  onTap: onStarter,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StarterCard extends StatelessWidget {
  const _StarterCard({
    required this.starter,
    required this.index,
    required this.onTap,
  });

  final Starter starter;
  final int index;
  final ValueChanged<Starter> onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Enter(
      delay: Duration(milliseconds: 180 + 50 * index),
      child: Pressable(
        onTap: () {},
        child: Material(
          color: c.surfaceContainerLow,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(OsShape.lg),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              OsHaptics.select();
              onTap(starter);
            },
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 108),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(starter.icon, color: c.primary),
                    const SizedBox(height: 16),
                    Text(starter.title, style: t.titleSmall),
                    Text(
                      starter.hint,
                      style: t.bodySmall?.copyWith(color: c.onSurfaceVariant),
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

/// Guided slides: plan every slide and its script before the deck is made.
class _GuidedCard extends StatelessWidget {
  const _GuidedCard({required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Enter(
      delay: const Duration(milliseconds: 160),
      child: Pressable(
        onTap: () {},
        child: Material(
          color: c.primaryContainer,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.lg)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () {
              OsHaptics.select();
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
              child: Row(
                children: [
                  Icon(Icons.view_carousel_outlined, color: c.onPrimaryContainer),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Guided slides', style: t.titleSmall?.copyWith(color: c.onPrimaryContainer)),
                        Text('Plan each slide and its script first', style: t.bodySmall?.copyWith(color: c.onPrimaryContainer)),
                      ],
                    ),
                  ),
                  Icon(Icons.arrow_forward_rounded, color: c.onPrimaryContainer),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
