import 'package:flutter/material.dart';

import '../data/models.dart';
import '../data/octo_slides_repository.dart';
import '../data/slide_themes.dart';
import '../guided/slides_chrome.dart';
import '../theme/os_theme.dart';
import 'motion.dart';
import 'slide_preview.dart';

/// Your decks, newest first, from the phone and the web.
class DecksPage extends StatefulWidget {
  const DecksPage({super.key, required this.repository, required this.onOpen, required this.onNew});

  final OctoSlidesRepository repository;
  final ValueChanged<String> onOpen;
  final VoidCallback onNew;

  @override
  State<DecksPage> createState() => _DecksPageState();
}

class _DecksPageState extends State<DecksPage> {
  late Future<List<DeckSummary>> _decks = widget.repository.decks();

  Future<void> _reload() async {
    final next = widget.repository.decks();
    setState(() => _decks = next);
    await next.catchError((_) => <DeckSummary>[]);
  }

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(onPressed: widget.onNew, icon: const Icon(Icons.add_rounded), label: const Text('New deck')),
      body: RefreshIndicator(
        onRefresh: _reload,
        child: CustomScrollView(slivers: [
          SliverAppBar.large(title: const Text('Your decks'), actions: [...chromeActions(context), const SizedBox(width: 8)]),
          FutureBuilder<List<DeckSummary>>(
            future: _decks,
            builder: (context, snap) {
              if (snap.connectionState != ConnectionState.done) {
                return const SliverFillRemaining(hasScrollBody: false, child: Center(child: CircularProgressIndicator()));
              }
              if (snap.hasError) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('Could not load your decks.', style: t.bodyLarge),
                      const SizedBox(height: 12),
                      FilledButton.tonal(onPressed: _reload, child: const Text('Try again')),
                    ]),
                  ),
                );
              }
              final decks = snap.data ?? const [];
              if (decks.isEmpty) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Text('Your first deck starts with one sentence', style: t.titleMedium, textAlign: TextAlign.center),
                        const SizedBox(height: 8),
                        Text('Decks you make here and on octopilotai.app show up in this list.', style: t.bodyMedium?.copyWith(color: c.onSurfaceVariant), textAlign: TextAlign.center),
                      ]),
                    ),
                  ),
                );
              }
              return SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 96),
                sliver: SliverList.builder(
                  itemCount: decks.length,
                  itemBuilder: (_, i) => Enter(delay: Duration(milliseconds: 30 * i), child: _DeckRow(deck: decks[i], onTap: () => widget.onOpen(decks[i].id))),
                ),
              );
            },
          ),
        ]),
      ),
    );
  }
}

class _DeckRow extends StatelessWidget {
  const _DeckRow({required this.deck, required this.onTap});

  final DeckSummary deck;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final t = Theme.of(context).textTheme;
    final busy = deck.status == DeckStatus.designing || deck.status == DeckStatus.waiting;
    final sub = switch (deck.status) {
      DeckStatus.designing => deck.progress ?? 'Designing',
      DeckStatus.waiting => 'The designer has a question',
      DeckStatus.failed => 'Did not finish',
      DeckStatus.ready => [
          '${deck.slideCount} slides',
          _ago(deck.updatedAt),
          if (deck.fromWeb) 'made on the web',
        ].join(' · '),
    };
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(OsShape.lg),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(children: [
            SizedBox(
              width: 96,
              child: SlidePreview(index: 0, total: 6, theme: deck.themeName == null ? null : SlideTheme.byName(deck.themeName!), ready: !busy || deck.slideCount > 0, radius: OsShape.sm),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(deck.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: t.titleMedium),
                const SizedBox(height: 2),
                Text(
                  sub,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: t.bodyMedium?.copyWith(color: busy ? c.primary : deck.status == DeckStatus.failed ? c.error : c.onSurfaceVariant),
                ),
              ]),
            ),
            if (busy) SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2.2, color: c.primary)),
          ]),
        ),
      ),
    );
  }

  static String _ago(DateTime at) {
    final d = DateTime.now().difference(at);
    if (d.inMinutes < 1) return 'just now';
    if (d.inHours < 1) return '${d.inMinutes} min ago';
    if (d.inDays < 1) return '${d.inHours} h ago';
    if (d.inDays == 1) return 'yesterday';
    return '${d.inDays} days ago';
  }
}
