import 'package:flutter/material.dart';

import '../application/chat_controller.dart';
import '../data/models.dart';
import '../data/slide_themes.dart';
import '../theme/haptics.dart';
import '../theme/os_theme.dart';
import 'motion.dart';
import 'slide_preview.dart';

/// The designer's small mark beside its messages.
class DesignerAvatar extends StatelessWidget {
  const DesignerAvatar({super.key});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(color: c.primaryContainer, shape: BoxShape.circle),
      child: Icon(Icons.slideshow_rounded, size: 16, color: c.onPrimaryContainer),
    );
  }
}

/// The designer speaking: avatar, then [child].
class DesignerRow extends StatelessWidget {
  const DesignerRow({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [const DesignerAvatar(), const SizedBox(width: 10), Expanded(child: child)],
      );
}

class UserBubble extends StatelessWidget {
  const UserBubble({super.key, required this.text, this.attachments = const []});

  final String text;
  final List<Attachment> attachments;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Align(
      alignment: Alignment.centerRight,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: c.primaryContainer,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(OsShape.lgIncreased),
              topRight: Radius.circular(OsShape.lgIncreased),
              bottomLeft: Radius.circular(OsShape.lgIncreased),
              bottomRight: Radius.circular(OsShape.xs),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (text.isNotEmpty) Text(text, style: t.bodyLarge?.copyWith(color: c.onPrimaryContainer)),
              for (final a in attachments)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _FileTag(attachment: a),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _FileTag extends StatelessWidget {
  const _FileTag({required this.attachment});

  final Attachment attachment;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      decoration: BoxDecoration(color: c.surfaceContainerLowest, borderRadius: BorderRadius.circular(OsShape.sm)),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(attachmentIcon(attachment.kind), size: 16, color: c.primary),
        const SizedBox(width: 6),
        Flexible(child: Text(attachment.name, overflow: TextOverflow.ellipsis, style: Theme.of(context).textTheme.labelMedium)),
      ]),
    );
  }
}

IconData attachmentIcon(AttachmentKind kind) => switch (kind) {
      AttachmentKind.document => Icons.description_outlined,
      AttachmentKind.notesPhoto => Icons.document_scanner_outlined,
      AttachmentKind.picture => Icons.image_outlined,
    };

class DesignerMessage extends StatelessWidget {
  const DesignerMessage({super.key, required this.text});

  final String text;

  @override
  Widget build(BuildContext context) => DesignerRow(
        child: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Text(text, style: Theme.of(context).textTheme.bodyLarge),
        ),
      );
}

/// A question from the designer, answered with a tap.
class QuestionCard extends StatelessWidget {
  const QuestionCard({super.key, required this.entry, required this.onAnswer, this.locked = false});

  final QuestionEntry entry;
  final ValueChanged<String> onAnswer;
  final bool locked;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    final answered = entry.answer != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        DesignerRow(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(padding: const EdgeInsets.only(top: 4), child: Text(entry.question, style: t.bodyLarge)),
              AnimatedSize(
                duration: OsMotion.of(context, OsMotion.medium4),
                curve: OsMotion.emphasized,
                alignment: Alignment.topLeft,
                child: answered || locked
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: switch (entry.kind) {
                          QuestionKind.colorTheme => ThemeCarousel(onPick: onAnswer),
                          _ => _Choices(options: entry.suggestions, onPick: onAnswer),
                        },
                      ),
              ),
            ],
          ),
        ),
        if (answered)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Enter(scale: 0.96, child: UserBubble(text: entry.answer!)),
          ),
      ],
    );
  }
}

class _Choices extends StatelessWidget {
  const _Choices({required this.options, required this.onPick});

  final List<String> options;
  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final (i, o) in options.indexed)
            Enter(
              delay: Duration(milliseconds: 40 * i),
              rise: 6,
              child: ActionChip(
                label: Text(o),
                onPressed: () {
                  OsHaptics.select();
                  onPick(o);
                },
              ),
            ),
        ],
      );
}

/// The ten palettes, plus "Designer picks", as a swipeable row.
class ThemeCarousel extends StatelessWidget {
  const ThemeCarousel({super.key, required this.onPick});

  final ValueChanged<String> onPick;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    Widget card(String label, Widget swatch, String answer, int i) => Enter(
          delay: Duration(milliseconds: 30 * i),
          rise: 8,
          child: Pressable(
            onTap: () {},
            child: Material(
              color: c.surfaceContainerLow,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.lg), side: BorderSide(color: c.outlineVariant)),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () {
                  OsHaptics.select();
                  onPick(answer);
                },
                child: SizedBox(
                  width: 108,
                  child: Padding(
                    padding: const EdgeInsets.all(8),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      SizedBox(height: 44, child: swatch),
                      const SizedBox(height: 8),
                      Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.labelMedium),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        );
    return SizedBox(
      height: 92,
      child: ListView(
        scrollDirection: Axis.horizontal,
        clipBehavior: Clip.none,
        children: [
          card(
            'Auto',
            DecoratedBox(
              decoration: BoxDecoration(color: c.secondaryContainer, borderRadius: BorderRadius.circular(OsShape.md)),
              child: Center(child: Icon(Icons.auto_awesome_outlined, color: c.onSecondaryContainer)),
            ),
            'Pick one for me',
            0,
          ),
          for (final (i, th) in SlideTheme.all.indexed) ...[
            const SizedBox(width: 8),
            card(
              th.name,
              ClipRRect(
                borderRadius: BorderRadius.circular(OsShape.md),
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [for (final col in th.colors) Expanded(child: ColoredBox(color: col))]),
              ),
              th.name,
              i + 1,
            ),
          ],
        ],
      ),
    );
  }
}

/// One turn's work: what the designer is doing, and the slides arriving.
class WorkCard extends StatefulWidget {
  const WorkCard({super.key, required this.entry, required this.theme, required this.onToggle});

  final WorkEntry entry;
  final SlideTheme? theme;
  final VoidCallback onToggle;

  @override
  State<WorkCard> createState() => _WorkCardState();
}

class _WorkCardState extends State<WorkCard> {
  var _seen = 0;

  @override
  void initState() {
    super.initState();
    _seen = widget.entry.ready.length;
  }

  @override
  void didUpdateWidget(WorkCard old) {
    super.didUpdateWidget(old);
    final n = widget.entry.ready.length;
    // a slide arrived: a light tick, once per slide
    if (n > _seen && !widget.entry.done) OsHaptics.tick();
    _seen = n;
  }

  @override
  Widget build(BuildContext context) {
    final w = widget.entry;
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final current = w.steps.where((s) => s.status == StepStatus.running).lastOrNull;
    final showBody = !w.done || w.expanded;
    final steps = w.done ? w.steps : w.steps.reversed.take(3).toList().reversed.toList();
    final dur = OsMotion.of(context, OsMotion.medium4);

    return DesignerRow(
      child: Material(
        color: c.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.lg)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: w.done
                  ? () {
                      OsHaptics.select();
                      widget.onToggle();
                    }
                  : null,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                child: Row(children: [
                  AnimatedSwitcher(
                    duration: dur,
                    transitionBuilder: (child, a) => ScaleTransition(scale: CurvedAnimation(parent: a, curve: OsMotion.pop), child: child),
                    child: w.done
                        ? Icon(Icons.check_circle_rounded, key: const ValueKey('done'), size: 20, color: c.primary)
                        : SizedBox(key: const ValueKey('busy'), width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.4, color: c.primary)),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: dur,
                      layoutBuilder: (cur, prev) => Stack(alignment: Alignment.centerLeft, children: [...prev, ?cur]),
                      transitionBuilder: fadeThrough,
                      child: Text(
                        w.done ? 'Worked through ${w.steps.length} ${w.steps.length == 1 ? 'step' : 'steps'}' : (current?.label ?? 'Thinking'),
                        key: ValueKey(w.done ? 'done' : current?.id ?? 'thinking'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: t.titleSmall,
                      ),
                    ),
                  ),
                  if (w.done)
                    AnimatedRotation(
                      turns: w.expanded ? 0.5 : 0,
                      duration: dur,
                      curve: OsMotion.emphasized,
                      child: Icon(Icons.expand_more_rounded, color: c.onSurfaceVariant),
                    ),
                ]),
              ),
            ),
            AnimatedSize(
              duration: dur,
              curve: OsMotion.emphasized,
              alignment: Alignment.topCenter,
              child: !showBody
                  ? const SizedBox(width: double.infinity)
                  : Padding(
                      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final s in steps)
                            Enter(key: ValueKey(s.id), rise: 6, child: _StepRow(step: s)),
                          if (w.slideCount > 0) ...[
                            const SizedBox(height: 10),
                            _SlideStrip(count: w.slideCount, ready: w.ready, theme: widget.theme),
                          ],
                        ],
                      ),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.step});

  final WorkStep step;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final icon = switch (step.status) {
      StepStatus.done => Icon(Icons.check_rounded, size: 16, color: c.primary),
      StepStatus.failed => Icon(Icons.error_outline_rounded, size: 16, color: c.error),
      StepStatus.running => Container(width: 6, height: 6, decoration: BoxDecoration(color: c.primary, shape: BoxShape.circle)),
    };
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        SizedBox(width: 18, child: Center(child: icon)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            step.label,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: t.bodyMedium?.copyWith(color: step.status == StepStatus.running ? c.onSurface : c.onSurfaceVariant),
          ),
        ),
      ]),
    );
  }
}

class _SlideStrip extends StatelessWidget {
  const _SlideStrip({required this.count, required this.ready, required this.theme});

  final int count;
  final Set<int> ready;
  final SlideTheme? theme;

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        const gap = 6.0;
        final perRow = count <= 4 ? count : (count <= 8 ? 4 : 5);
        final w = (box.maxWidth - gap * (perRow - 1)) / perRow;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (var i = 0; i < count; i++)
              SizedBox(width: w, child: SlidePreview(index: i, total: count, theme: theme, ready: ready.contains(i + 1), radius: 4)),
          ],
        );
      });
}

/// The finished deck, as a file to take.
class FileCard extends StatefulWidget {
  const FileCard({super.key, required this.entry, required this.title, required this.theme, required this.onDownload, required this.onShare, this.celebrate = false});

  final FileEntry entry;
  final String title;
  final SlideTheme? theme;
  final VoidCallback onDownload;
  final VoidCallback onShare;

  /// Arrived just now: a haptic to mark it.
  final bool celebrate;

  @override
  State<FileCard> createState() => _FileCardState();
}

class _FileCardState extends State<FileCard> {
  @override
  void initState() {
    super.initState();
    if (widget.celebrate) WidgetsBinding.instance.addPostFrameCallback((_) => OsHaptics.success());
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final n = widget.entry.slideCount;
    final shown = n > 6 ? 6 : n;
    final mb = (widget.entry.bytes / 1e6).toStringAsFixed(1);
    return Padding(
      padding: const EdgeInsets.only(left: 38),
      child: Material(
        color: c.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OsShape.xl), side: BorderSide(color: c.outlineVariant)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(8),
              child: GridView.count(
                crossAxisCount: 3,
                mainAxisSpacing: 4,
                crossAxisSpacing: 4,
                childAspectRatio: 16 / 9,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  for (var i = 0; i < shown; i++)
                    Stack(fit: StackFit.expand, children: [
                      SlidePreview(index: i, total: n, theme: widget.theme, radius: i == 0 ? 0 : 0),
                      if (i == shown - 1 && n > shown)
                        ColoredBox(
                          color: Colors.black.withValues(alpha: 0.45),
                          child: Center(child: Text('+${n - shown}', style: t.titleSmall?.copyWith(color: Colors.white))),
                        ),
                    ]),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 12, 14),
              child: Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(color: c.primaryContainer, borderRadius: BorderRadius.circular(OsShape.md)),
                  child: Icon(Icons.slideshow_rounded, color: c.onPrimaryContainer),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${widget.title}.pptx', maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleSmall),
                    Text('$n slides · $mb MB', style: t.bodySmall?.copyWith(color: c.onSurfaceVariant)),
                  ]),
                ),
                IconButton.outlined(tooltip: 'Share', onPressed: widget.onShare, icon: const Icon(Icons.share_outlined)),
                const SizedBox(width: 4),
                IconButton.filled(tooltip: 'Download', onPressed: widget.onDownload, icon: const Icon(Icons.download_rounded)),
              ]),
            ),
          ],
        ),
      ),
    );
  }
}

class NoticeLine extends StatelessWidget {
  const NoticeLine({super.key, required this.entry});

  final NoticeEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final color = entry.error ? c.error : c.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(left: 38),
      child: Row(children: [
        Icon(entry.error ? Icons.error_outline_rounded : Icons.info_outline_rounded, size: 18, color: color),
        const SizedBox(width: 8),
        Expanded(child: Text(entry.text, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: color))),
      ]),
    );
  }
}
