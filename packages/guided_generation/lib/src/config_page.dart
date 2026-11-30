import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'api.dart';
import 'config_models.dart';
import 'draft_store.dart';
import 'fieldwork_flow.dart';
import 'format_page.dart';
import 'host.dart';
import 'image_flow.dart';
import 'models.dart';
import 'pdf_flow.dart';
import 'source_sheets.dart';
import 'theme.dart';
import 'widgets.dart';

/// Step 3: Configuration, everything the web's has: length, citation style,
/// tone, keywords, and sources three ways (Alvin's search and links, the
/// student's PDFs and photos, and fieldwork). Continuing charges new
/// sources the way the web does.
class GuidedConfigPage extends ConsumerStatefulWidget {
  const GuidedConfigPage({super.key, this.resume = false});

  /// Opened from Continue: go on to Format when the draft is already there.
  final bool resume;

  @override
  ConsumerState<GuidedConfigPage> createState() => _GuidedConfigPageState();
}

class _GuidedConfigPageState extends ConsumerState<GuidedConfigPage> {
  GuidedDraft? _draft;
  GuidedConfig _c = const GuidedConfig();
  bool _loaded = false;
  final _custom = TextEditingController();
  final _keywords = TextEditingController();
  final _searchWords = TextEditingController();
  final _newLink = TextEditingController();
  final _newLinkFocus = FocusNode();
  bool _searching = false;
  bool _readingPdf = false;
  bool _continuing = false;
  String? _notice;

  StreamSubscription<GuidedSource>? _search;

  /// Failed links, one sheet at a time (the web's queue).
  final _failedQueue = <String>[];
  bool _showingFailed = false;

  @override
  void initState() {
    super.initState();
    ref.read(draftStoreProvider).load().then((d) {
      if (!mounted) return;
      final c = d?.config ?? const GuidedConfig();
      setState(() {
        _draft = d;
        _c = c;
        _custom.text = c.custom ? '${c.wordCount}' : '';
        _keywords.text = c.keywords;
        _searchWords.text = c.aiSearchKeywords;
        _loaded = true;
      });
      if (widget.resume && (d?.step.index ?? 0) >= GuidedStep.format.index) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _toFormat();
        });
      }
    });
  }

  Future<void> _toFormat() async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => GuidedFormatPage(resume: widget.resume),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: SlideTransition(position: Tween(begin: const Offset(.06, 0), end: Offset.zero).animate(t), child: child),
          );
        },
      ),
    );
    // Back from step 4: its saves stay; reload so they aren't overwritten.
    final d = await ref.read(draftStoreProvider).load();
    if (mounted && d != null) {
      setState(() => _draft = d);
    }
  }

  @override
  void dispose() {
    _search?.cancel();
    for (final c in [_custom, _keywords, _searchWords, _newLink]) {
      c.dispose();
    }
    _newLinkFocus.dispose();
    super.dispose();
  }

  void _set(GuidedConfig c) {
    setState(() {
      _c = c;
      _notice = null;
    });
    final d = _draft;
    if (d != null) {
      _draft = d.copyWith(config: c);
      ref.read(draftStoreProvider).save(_draft!);
    }
  }

  List<GuidedSource> get _sources => _c.sources;
  void _setSources(List<GuidedSource> s) => _set(_c.copyWith(sources: s));

  int? get _credits => ref.read(guidedHostProvider).account.value?.credits;

  int? get _words {
    if (!_c.custom) return _c.wordCount;
    final n = int.tryParse(_custom.text);
    return n == null || n <= 0 ? null : math.min(n, wordCountMax);
  }

  bool get _pendingScrapes => _sources.any((s) => s.status == 'loading');

  // ── Length and credits ─────────────────────────────────────────────────

  /// The web's credit prompt, when a length needs more than the balance.
  Future<bool> _checkCredits(int words) async {
    final have = _credits;
    if (have == null) return true;
    final need = creditsFromWords(words);
    if (need <= have) return true;
    HapticFeedback.heavyImpact();
    await showModalBottomSheet<void>(context: context, builder: (context) => _CreditPrompt(words: words, need: need, have: have));
    return false;
  }

  void _pickWords(int? words) {
    HapticFeedback.selectionClick();
    if (words == null) {
      _set(_c.copyWith(custom: true));
      return;
    }
    _custom.clear();
    _set(_c.copyWith(wordCount: words, custom: false));
    _checkCredits(words);
  }

  void _typeWords(String v) {
    final digits = v.replaceAll(RegExp(r'\D'), '');
    final n = digits.isEmpty ? 0 : math.min(int.parse(digits), wordCountMax);
    final text = n == 0 ? '' : '$n';
    if (_custom.text != text) {
      _custom.value = TextEditingValue(text: text, selection: TextSelection.collapsed(offset: text.length));
    }
    _set(_c.copyWith(wordCount: n == 0 ? _c.wordCount : n, custom: true));
    if (n > 0) _checkCredits(n);
  }

  // ── Octopilot Search ───────────────────────────────────────────────────

  Future<void> _alvin() async {
    if (_searching) return;
    final d = _draft;
    final topic = d?.analysis?.essayTopic.trim() ?? '';
    if (d == null || topic.isEmpty) {
      setState(() => _notice = 'Your essay needs a topic first.');
      return;
    }
    final words = _searchWords.text.trim();
    HapticFeedback.mediumImpact();
    setState(() => _searching = true);
    final outlines = d.chosen.isNotEmpty ? d.chosen : d.outlines;
    var placed = 0;
    // Fill empty slots first, in order, then add rows (the web's way).
    final empties = [for (final (i, s) in _sources.indexed) if (s.isLink && !s.isFilled) i];
    final done = Completer<void>();
    _search = ref
        .read(guidedApiProvider)
        .findSources(essayTopic: words.isEmpty ? topic : '$topic ($words)', outlines: outlines)
        .listen(
      (src) {
        if (!mounted) return;
        final i = src.outlineMatchIndex;
        final match = i != null && i >= 1 && i <= outlines.length ? outlines[i - 1].title : null;
        final s = match == null ? src : src.copyWith({'outlineMatchTitle': match});
        final next = List.of(_sources);
        if (placed < empties.length) {
          next[empties[placed]] = s;
        } else {
          next.add(s);
        }
        placed++;
        HapticFeedback.selectionClick();
        _setSources(next);
      },
      onError: (Object e) {
        if (mounted) setState(() => _notice = e is GuidedApiException ? e.message : 'Source search failed. Try again.');
        if (!done.isCompleted) done.complete();
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
      cancelOnError: true,
    );
    await done.future;
    if (!mounted) return;
    setState(() => _searching = false);
    if (placed > 0) HapticFeedback.mediumImpact();
  }

  void _stopAlvin() {
    _search?.cancel();
    HapticFeedback.selectionClick();
    setState(() => _searching = false);
  }

  Future<void> _addLink() async {
    final url = _newLink.text.trim();
    if (url.isEmpty) {
      setState(() => _notice = 'Paste a link first.');
      return;
    }
    if (_sources.any((s) => s.url.trim().toLowerCase() == url.toLowerCase())) {
      setState(() => _notice = 'That source is already here.');
      return;
    }
    _newLink.clear();
    HapticFeedback.selectionClick();
    // A reference that isn't a link stays as it was typed (the web keeps it).
    final isWeb = RegExp(r'^https?://', caseSensitive: false).hasMatch(url);
    final slot = _sources.indexWhere((s) => s.isLink && !s.isFilled);
    final entry = GuidedSource({'url': url, 'status': isWeb ? 'loading' : 'empty'});
    final next = List.of(_sources);
    if (slot >= 0) {
      next[slot] = entry;
    } else {
      next.add(entry);
    }
    _setSources(next);
    if (isWeb) await _scrape(url);
  }

  Future<void> _scrape(String url) async {
    try {
      final got = await ref.read(guidedApiProvider).scrape(url);
      if (!mounted) return;
      _replace(url, (s) => s.copyWith({
            'title': got.title ?? s.title,
            'author': got.author ?? s.author,
            'publishedYear': got.publishedYear ?? s.publishedYear,
            'publisher': got.publisher ?? s.publisher,
            'fullContent': got.fullContent,
            'status': 'scraped',
          }));
    } on GuidedApiException {
      if (!mounted) return;
      _replace(url, (s) => s.copyWith({'status': 'failed'}));
      HapticFeedback.heavyImpact();
      _failedQueue.add(url);
      _nextFailed();
    }
  }

  void _replace(String url, GuidedSource Function(GuidedSource) change) =>
      _setSources([for (final s in _sources) s.url == url ? change(s) : s]);

  Future<void> _nextFailed() async {
    if (_showingFailed || _failedQueue.isEmpty || !mounted) return;
    _showingFailed = true;
    final url = _failedQueue.removeAt(0);
    final src = _sources.where((s) => s.url == url).firstOrNull;
    if (src != null) {
      final r = await showFailedSource(context, src);
      if (mounted && r != null) {
        if (r.remove) {
          _setSources([for (final s in _sources) if (s.url != url) s]);
        } else if (r.source != null) {
          _replace(url, (_) => r.source!);
        }
      }
    }
    _showingFailed = false;
    _nextFailed();
  }

  void _removeSource(GuidedSource s) {
    HapticFeedback.mediumImpact();
    _setSources([for (final x in _sources) if (!identical(x, s)) x]);
  }

  // ── Use My Source and Fieldwork ────────────────────────────────────────

  /// The web asks once, the first time, in which style the sources go.
  Future<bool> _confirmManual(bool fieldwork) async {
    final first = fieldwork
        ? GuidedSource.countFor('Fieldwork Mode', _sources) == 0
        : GuidedSource.countFor('Use My Source', _sources) == 0;
    if (!first) return true;
    return ggConfirm(
      context,
      title: 'Confirm manual sources',
      body: 'Are you sure you want to add manual sources in ${_c.citationStyle} format?',
      yes: 'Yes, continue',
      no: 'No, let me choose',
      icon: Icons.format_quote_rounded,
    );
  }

  Future<GuidedSource?> _open(Widget page) => Navigator.of(context).push<GuidedSource>(
        PageRouteBuilder(
          transitionDuration: const Duration(milliseconds: 380),
          reverseTransitionDuration: const Duration(milliseconds: 280),
          pageBuilder: (_, _, _) => page,
          transitionsBuilder: (_, a, _, child) {
            final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
            return FadeTransition(
              opacity: t,
              child: SlideTransition(position: Tween(begin: const Offset(0, .06), end: Offset.zero).animate(t), child: child),
            );
          },
        ),
      );

  /// Saves what a flow gave back: in place of [old], or as a new source.
  void _keep(GuidedSource? made, [GuidedSource? old]) {
    if (made == null || !mounted) return;
    final next = List.of(_sources);
    final at = old == null ? -1 : next.indexWhere((s) => identical(s, old));
    if (at >= 0) {
      next[at] = made;
    } else {
      next.add(made);
    }
    HapticFeedback.mediumImpact();
    _setSources(next);
  }

  Future<void> _uploadPdf() async {
    if (_readingPdf || !await _confirmManual(false)) return;
    final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: const ['pdf'], withData: true);
    final f = r?.files.singleOrNull;
    if (f?.bytes == null || !mounted) return;
    if (!f!.name.toLowerCase().endsWith('.pdf')) {
      setState(() => _notice = 'Please select a valid PDF file.');
      return;
    }
    setState(() => _readingPdf = true);
    try {
      final pdf = await ref.read(guidedApiProvider).pdfPages(f.name, f.bytes!);
      if (!mounted) return;
      setState(() => _readingPdf = false);
      _keep(await _open(PdfSourcePage(fileName: pdf.fileName, pageCount: pdf.pageCount, pages: pdf.pages, citationStyle: _c.citationStyle)));
    } on GuidedApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _readingPdf = false);
    }
  }

  Future<void> _uploadImages() async {
    if (!await _confirmManual(false) || !mounted) return;
    final photos = await pickSourcePhotos(context);
    if (photos.isEmpty || !mounted) return;
    _keep(await _open(ImageSourcePage(photos: photos, citationStyle: _c.citationStyle)));
  }

  Future<void> _openManual(GuidedSource s, {required bool view}) async {
    final page = switch (s.kind) {
      'pdf' => PdfSourcePage.of(s, _c.citationStyle, viewOnly: view),
      'image' => ImageSourcePage(
          photos: [
            for (var i = 0; i < ((s.imageMeta?['snippets'] as List?)?.length ?? 0); i++) SourcePhoto('Scanned image ${i + 1}', null, 'image/jpeg'),
          ],
          citationStyle: _c.citationStyle,
          existing: s,
          viewOnly: view,
        ),
      _ => FieldworkPage(citationStyle: _c.citationStyle, existing: s, viewOnly: view),
    };
    final made = await _open(page);
    if (!view) _keep(made, s);
  }

  Future<void> _addFieldwork() async {
    if (!await _confirmManual(true) || !mounted) return;
    _keep(await _open(FieldworkPage(citationStyle: _c.citationStyle)));
  }

  // ── Continue ───────────────────────────────────────────────────────────

  Future<void> _continue() async {
    if (_continuing) return;
    if (_pendingScrapes) {
      setState(() => _notice = 'Source previews are still loading. Give Octopilot a moment to finish checking every source.');
      return;
    }
    final words = _words;
    if (words == null) {
      HapticFeedback.heavyImpact();
      setState(() => _notice = 'Choose a word count before continuing.');
      return;
    }
    if (!await _checkCredits(words) || !mounted) return;
    final tab = _c.sourcesTab;
    final count = GuidedSource.countFor(tab, _sources);
    if (count == 0) {
      final go = await ggConfirm(
        context,
        title: 'Are you sure you want to proceed without sources?',
        body: 'The essay will be written without citing sources from the $tab tab.',
        yes: 'Continue without sources',
        no: 'Add sources',
        icon: Icons.source_outlined,
      );
      if (!go || !mounted) return;
    }
    setState(() {
      _continuing = true;
      _notice = null;
    });
    var saved = false;
    try {
      final paid = _c.chargedSourceCounts[tab] ?? 0;
      final charge = math.max(0, count - paid);
      if (charge > 0) {
        await ref.read(guidedApiProvider).charge(
              creditType: 'source',
              amount: charge,
              key: 'guided:${_draft?.updatedAt.microsecondsSinceEpoch ?? 0}:configuration:$tab:$count',
            );
      }
      final c = _c.copyWith(
        wordCount: words,
        keywords: _c.specifyKeywords ? _keywords.text.trim() : '',
        selectedSourceCount: count,
        chargedSourceCounts: {..._c.chargedSourceCounts, tab: math.max(paid, count)},
      );
      final d = _draft!.copyWith(config: c, step: _draft!.step.index > GuidedStep.format.index ? _draft!.step : GuidedStep.format);
      await ref.read(draftStoreProvider).save(d);
      if (!mounted) return;
      HapticFeedback.mediumImpact();
      setState(() {
        _draft = d;
        _c = c;
      });
      saved = true;
    } on GuidedApiException catch (e) {
      if (mounted) setState(() => _notice = e.message);
    } finally {
      if (mounted) setState(() => _continuing = false);
    }
    if (saved && mounted) await _toFormat();
  }

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return Theme(
      data: ggTheme(Theme.of(context).brightness),
      child: Builder(builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        return ValueListenableBuilder<GuidedAccount?>(
          valueListenable: host.account,
          builder: (context, account, _) => Scaffold(
            backgroundColor: scheme.surface,
            drawer: host.menu?.call(context),
            body: SafeArea(
              child: Column(
                children: [
                  GgTopBar(account: account, hasMenu: host.menu != null, title: 'Configuration', step: 3),
                  Expanded(
                    child: !_loaded
                        ? const Center(child: CircularProgressIndicator())
                        : ListView(
                            padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                            children: [
                              _length(context, account),
                              _citation(context),
                              _tone(context),
                              _sourcesBlock(context),
                              _keywordsBlock(context),
                            ],
                          ),
                  ),
                  _bottom(context),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }

  Widget _length(BuildContext context, GuidedAccount? account) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = _words;
    final credits = account?.credits;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GgSection(
          title: 'Word count',
          caption: 'Choose the draft length you want Octopilot to deliver.',
          trailing: words == null ? null : Text('${ggThousands(creditsFromWords(words))} OctoCredits', style: theme.textTheme.labelLarge?.copyWith(color: scheme.onSurfaceVariant)),
        ),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final w in wordCounts)
              GgPill(icon: Icons.short_text_rounded, label: ggThousands(w), selected: !_c.custom && _c.wordCount == w, tonal: true, onTap: () => _pickWords(w), semantics: '$w words'),
            GgPill(icon: Icons.edit_rounded, label: 'Custom', selected: _c.custom, tonal: true, onTap: () => _pickWords(null)),
          ],
        ),
        AnimatedSize(
          duration: ggSizeMotion(context, const Duration(milliseconds: 260)),
          curve: Curves.easeOutCubic,
          child: !_c.custom
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: GgField(
                    controller: _custom,
                    label: 'Custom word count',
                    hint: 'Up to ${ggThousands(wordCountMax)} words',
                    keyboardType: TextInputType.number,
                    onChanged: _typeWords,
                  ),
                ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
          child: Text(
            'Octopilot keeps each run focused and fast, with drafts up to ${ggThousands(wordCountMax)} words.'
            '${credits == null ? '' : ' Your ${ggThousands(credits)} OctoCredits cover up to ${ggThousands(credits * 10)} words.'}',
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _citation(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final desc = citationStyles.firstWhere((s) => s.$1 == _c.citationStyle, orElse: () => citationStyles[1]).$2;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GgSection(title: 'Citation style', caption: 'The citation style you want to use for your essay'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final (name, _) in citationStyles)
              GgPill(
                icon: name == 'None' ? Icons.block_rounded : Icons.format_quote_rounded,
                label: name,
                selected: _c.citationStyle == name,
                tonal: true,
                onTap: () {
                  HapticFeedback.selectionClick();
                  _set(_c.copyWith(citationStyle: name));
                },
              ),
          ],
        ),
        AnimatedSwitcher(
          duration: ggMotion(context, const Duration(milliseconds: 220)),
          child: Padding(
            key: ValueKey(desc),
            padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
            child: Text(desc, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
        ),
      ],
    );
  }

  Widget _tone(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GgSection(title: 'Tone', caption: 'The tone you want to use for your essay'),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final t in toneOptions)
                GgPill(
                  icon: Icons.record_voice_over_outlined,
                  label: t,
                  selected: _c.tone == t,
                  tonal: true,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    _set(_c.copyWith(tone: t));
                  },
                ),
            ],
          ),
        ],
      );

  Widget _sourcesBlock(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const icons = [Icons.travel_explore_rounded, Icons.description_outlined, Icons.track_changes_rounded];
    const short = ['Search', 'Mine', 'Fieldwork'];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const GgSection(
          title: 'Sources',
          caption: 'Bring your own sources or let Octopilot find them. Only the tab you are on is used.',
        ),
        Container(
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(99)),
          child: Row(
            children: [
              for (final (i, tab) in sourceTabs.indexed)
                Expanded(
                  child: Semantics(
                    button: true,
                    selected: _c.sourcesTab == tab,
                    label: '$tab, ${GuidedSource.countFor(tab, _sources)} sources',
                    excludeSemantics: true,
                    child: GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        _set(_c.copyWith(sourcesTab: tab));
                      },
                      child: AnimatedContainer(
                        duration: ggMotion(context, const Duration(milliseconds: 260)),
                        curve: Curves.easeOutCubic,
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        decoration: BoxDecoration(
                          color: _c.sourcesTab == tab ? scheme.surface : Colors.transparent,
                          borderRadius: BorderRadius.circular(99),
                        ),
                        child: Column(
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(icons[i], size: 16, color: _c.sourcesTab == tab ? GgTokens.red : scheme.onSurfaceVariant),
                                const SizedBox(width: 4),
                                Flexible(child: Text(short[i], maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelLarge)),
                              ],
                            ),
                            Text('${GuidedSource.countFor(tab, _sources)} sources', maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        AnimatedSwitcher(
          duration: ggMotion(context, const Duration(milliseconds: 300)),
          switchInCurve: Curves.easeOutCubic,
          transitionBuilder: (child, a) => FadeTransition(
            opacity: a,
            child: SlideTransition(position: Tween(begin: const Offset(0, .03), end: Offset.zero).animate(a), child: child),
          ),
          child: switch (_c.sourcesTab) {
            'Octopilot Search' => _searchTab(context),
            'Use My Source' => _mineTab(context),
            _ => _fieldworkTab(context),
          },
        ),
      ],
    );
  }

  Widget _searchTab(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final links = [for (final s in _sources) if (s.isLink && s.isFilled) s];
    return Column(
      key: const ValueKey('search'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GgField(
          controller: _searchWords,
          label: 'Keywords (optional)',
          hint: 'Enter keywords to search...',
          prefixIcon: Icons.search_rounded,
          onChanged: (v) => _set(_c.copyWith(aiSearchKeywords: v)),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: GgPrimaryButton(
                label: _searching ? 'Alvin is searching...' : 'Let AI find sources',
                icon: Icons.auto_awesome_rounded,
                busy: false,
                onPressed: _searching ? _stopAlvin : _alvin,
              ),
            ),
          ],
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 6, 4, 0),
          child: Text(
            _searching ? 'Finding credible academic sources for your essay. Tap to stop.' : 'Costs about 100 OctoCredits.',
            style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ),
        AnimatedSize(
          duration: ggSizeMotion(context, const Duration(milliseconds: 260)),
          child: _searching
              ? Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(99),
                    child: LinearProgressIndicator(minHeight: 4, color: GgTokens.red, backgroundColor: scheme.surfaceContainerHigh),
                  ),
                )
              : const SizedBox(width: double.infinity),
        ),
        const SizedBox(height: 12),
        for (final s in links)
          _LinkTile(
            key: ValueKey(s.url),
            source: s,
            onOpen: () {
              if (s.status == 'scraped') {
                showSourceDetails(context, s);
              } else if (s.status == 'failed') {
                _failedQueue.add(s.url);
                _nextFailed();
              }
            },
            onRemove: () => _removeSource(s),
          ),
        const SizedBox(height: 4),
        GgField(
          controller: _newLink,
          label: links.isEmpty ? 'Add a source' : 'Add another source',
          hint: 'Enter source URL or reference...',
          prefixIcon: Icons.link_rounded,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _addLink(),
          suffix: IconButton(tooltip: 'Add source', icon: const Icon(Icons.add_circle_rounded, color: GgTokens.red), onPressed: _addLink),
        ),
      ],
    );
  }

  Widget _mineTab(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final mine = [for (final s in _sources) if (s.kind == 'pdf' || s.kind == 'image') s];
    return Column(
      key: const ValueKey('mine'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Upload primary research artifacts and reuse them as supporting material.', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
        const SizedBox(height: 12),
        GgPrimaryButton(label: _readingPdf ? 'Reading PDF...' : 'Upload PDF', icon: Icons.picture_as_pdf_outlined, busy: _readingPdf, onPressed: _uploadPdf),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
          child: Text('One PDF at a time.', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ),
        SizedBox(
          height: 48,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(shape: const StadiumBorder()),
            onPressed: _uploadImages,
            icon: const Icon(Icons.photo_library_outlined),
            label: const Text('Upload images'),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 4, 4, 0),
          child: Text('Several photos of pages at once; Spoonie reads the text.', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
        ),
        if (mine.isNotEmpty) const GgSection(title: 'Added manual sources'),
        for (final s in mine)
          _ManualTile(
            key: ValueKey(s.url + s.hashCode.toString()),
            icon: s.kind == 'pdf' ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
            title: s.kind == 'pdf' ? (s.pdfMeta?['fileName'] as String? ?? s.title ?? 'Document.pdf') : (s.imageMeta?['sourceLabel'] as String? ?? s.title ?? 'Image source'),
            meta: s.kind == 'pdf'
                ? 'Pages: ${s.pdfMeta?['startPage'] ?? '?'}-${s.pdfMeta?['endPage'] ?? '?'}'
                : '${s.imageMeta?['imageCount'] ?? 0} image(s)',
            citation: _savedCitation(s) ?? formatReference(_c.citationStyle, s, 1),
            onView: () => _openManual(s, view: true),
            onEdit: () => _openManual(s, view: false),
            onDelete: () => _removeSource(s),
          ),
      ],
    );
  }

  String? _savedCitation(GuidedSource s) {
    final meta = s.kind == 'pdf' ? s.pdfMeta : s.imageMeta;
    return meta == null ? null : meta['citationPreview'] as String?;
  }

  Widget _fieldworkTab(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final entries = [for (final s in _sources) if (s.kind == 'fieldwork') s];
    return Column(
      key: const ValueKey('fieldwork'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Log primary research like interviews, lab experiments, and surveys to use them as valid sources.',
          style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 12),
        if (entries.isEmpty)
          Container(
            padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: GgTokens.red.withValues(alpha: .4)),
            ),
            child: Column(
              children: [
                const Icon(Icons.science_outlined, size: 32, color: GgTokens.red),
                const SizedBox(height: 10),
                Text('No fieldwork logged yet', style: theme.textTheme.titleMedium),
                const SizedBox(height: 4),
                Text('Add your first entry to turn real-world research into a usable source.', textAlign: TextAlign.center, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
                const SizedBox(height: 16),
                GgPrimaryButton(label: 'Add new entry', icon: Icons.add_rounded, onPressed: _addFieldwork),
              ],
            ),
          )
        else ...[
          Align(alignment: Alignment.centerRight, child: GgPill(icon: Icons.add_rounded, label: 'Add new entry', tonal: true, onTap: _addFieldwork)),
          const SizedBox(height: 8),
          for (final s in entries)
            _ManualTile(
              key: ValueKey(s.url + s.hashCode.toString()),
              icon: Icons.science_outlined,
              tag: fieldworkTypeOf(s.fieldworkMeta?['researchType'] as String?).label,
              title: s.fieldworkMeta?['title'] as String? ?? s.title ?? 'Fieldwork entry',
              meta: (s.fieldworkMeta?['dateConducted'] as String?)?.isNotEmpty == true ? s.fieldworkMeta!['dateConducted'] as String : 'No date',
              citation: s.fieldworkMeta?['citationPreview'] as String? ?? formatReference(_c.citationStyle, s, 1),
              onView: () => _openManual(s, view: true),
              onEdit: () => _openManual(s, view: false),
              onDelete: () => _removeSource(s),
            ),
        ],
      ],
    );
  }

  Widget _keywordsBlock(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const GgSection(title: 'Keywords', caption: 'Do you want to specify keywords to be included in your essay?'),
          Row(
            children: [
              GgPill(icon: Icons.check_rounded, label: 'Yes', selected: _c.specifyKeywords, tonal: true, onTap: () {
                HapticFeedback.selectionClick();
                _set(_c.copyWith(specifyKeywords: true));
              }),
              const SizedBox(width: 6),
              GgPill(icon: Icons.close_rounded, label: 'No', selected: !_c.specifyKeywords, tonal: true, onTap: () {
                HapticFeedback.selectionClick();
                _set(_c.copyWith(specifyKeywords: false));
              }),
            ],
          ),
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 260)),
            curve: Curves.easeOutCubic,
            child: !_c.specifyKeywords
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: GgField(
                      controller: _keywords,
                      label: 'Keywords',
                      hint: 'Separated by commas (e.g. AI, machine learning, neural networks)',
                      onChanged: (v) => _set(_c.copyWith(keywords: v)),
                    ),
                  ),
          ),
        ],
      );

  Widget _bottom(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final words = _words;
    final have = _credits;
    final count = GuidedSource.countFor(_c.sourcesTab, _sources);
    final newSources = math.max(0, count - (_c.chargedSourceCounts[_c.sourcesTab] ?? 0));
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: .5)))),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 220)),
            child: _notice != null
                ? Padding(padding: const EdgeInsets.only(bottom: 8), child: GgNotice(text: _notice!))
                : _pendingScrapes
                    ? const Padding(
                        padding: EdgeInsets.only(bottom: 8),
                        child: GgNotice(text: 'Octopilot is still checking your sources. Continue unlocks as soon as it finishes.', error: false),
                      )
                    : const SizedBox(width: double.infinity),
          ),
          if (words != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                '${ggThousands(words)} words · ${ggThousands(creditsFromWords(words))} OctoCredits'
                '${newSources > 0 ? ' · $newSources new source${newSources == 1 ? '' : 's'}' : ''}'
                '${have == null ? '' : ' · ${ggThousands(have)} in your balance'}',
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          Row(
            children: [
              GgPill(icon: Icons.arrow_back_rounded, label: 'Back', tonal: true, onTap: () => Navigator.of(context).maybePop()),
              const SizedBox(width: 10),
              Expanded(
                child: GgPrimaryButton(
                  label: _continuing
                      ? 'Charging OctoCredits...'
                      : _pendingScrapes
                          ? 'Finishing source checks...'
                          : 'Continue',
                  icon: Icons.arrow_forward_rounded,
                  busy: _continuing,
                  muted: _pendingScrapes,
                  onPressed: _continue,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _LinkTile extends StatelessWidget {
  const _LinkTile({super.key, required this.source, required this.onOpen, required this.onRemove});
  final GuidedSource source;
  final VoidCallback? onOpen;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = source;
    final status = switch (s.status) {
      'loading' => const SizedBox.square(dimension: 18, child: CircularProgressIndicator(strokeWidth: 2, color: GgTokens.red)),
      'scraped' => const Icon(Icons.check_circle_rounded, size: 20, color: Color(0xFF22C55E)),
      'failed' => Icon(Icons.error_outline_rounded, size: 20, color: scheme.error),
      _ => Icon(Icons.bookmark_border_rounded, size: 20, color: scheme.onSurfaceVariant),
    };
    final sub = [s.publisher, s.publishedYear].whereType<String>().join(' · ');
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: ggMotion(context, const Duration(milliseconds: 420)),
      curve: Curves.easeOutCubic,
      builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 14 * (1 - v)), child: child)),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Material(
          color: s.status == 'failed' ? scheme.errorContainer.withValues(alpha: .4) : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(padding: const EdgeInsets.only(top: 2), child: AnimatedSwitcher(duration: ggMotion(context, const Duration(milliseconds: 240)), child: KeyedSubtree(key: ValueKey(s.status), child: status))),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(s.title ?? s.url, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                        if (sub.isNotEmpty) Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                        if (s.title != null)
                          Text(Uri.tryParse(s.url)?.host ?? s.url, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.labelSmall?.copyWith(color: GgTokens.red)),
                        if (s.outlineMatchIndex != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 4),
                            child: Text(
                              'Matches with Outline ${s.outlineMatchIndex}${s.outlineMatchTitle != null ? ': ${s.outlineMatchTitle}' : ''}',
                              style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ),
                        if (s.status == 'failed')
                          Text("Couldn't be read. Tap to fill it in.", style: theme.textTheme.labelSmall?.copyWith(color: scheme.error)),
                      ],
                    ),
                  ),
                  if (s.status == 'scraped' && s.url.startsWith('http'))
                    IconButton(tooltip: 'Open the page', icon: const Icon(Icons.open_in_new_rounded, size: 20), onPressed: () => openSourceLink(context, s.url)),
                  IconButton(tooltip: 'Remove source', icon: const Icon(Icons.close_rounded, size: 20), onPressed: onRemove),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ManualTile extends StatelessWidget {
  const _ManualTile({
    super.key,
    required this.icon,
    required this.title,
    required this.meta,
    required this.citation,
    required this.onView,
    required this.onEdit,
    required this.onDelete,
    this.tag,
  });

  final IconData icon;
  final String title, meta, citation;
  final String? tag;
  final VoidCallback onView, onEdit, onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: ggMotion(context, const Duration(milliseconds: 420)),
      curve: Curves.easeOutCubic,
      builder: (_, v, child) => Opacity(opacity: v, child: Transform.translate(offset: Offset(0, 14 * (1 - v)), child: child)),
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Material(
          color: scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(24),
          child: InkWell(
            borderRadius: BorderRadius.circular(24),
            onTap: onView,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 4, 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(color: GgTokens.red.withValues(alpha: .12), borderRadius: BorderRadius.circular(14)),
                    child: Icon(icon, color: GgTokens.red),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (tag != null)
                          Container(
                            margin: const EdgeInsets.only(bottom: 4),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                            decoration: BoxDecoration(color: scheme.secondaryContainer, borderRadius: BorderRadius.circular(99)),
                            child: Text(tag!, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSecondaryContainer)),
                          ),
                        Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                        Text(meta, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                        const SizedBox(height: 4),
                        Text(citation, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                      ],
                    ),
                  ),
                  PopupMenuButton<String>(
                    tooltip: 'Source options',
                    onSelected: (v) => switch (v) {
                      'view' => onView(),
                      'edit' => onEdit(),
                      _ => onDelete(),
                    },
                    itemBuilder: (_) => const [
                      PopupMenuItem(value: 'view', child: ListTile(leading: Icon(Icons.visibility_outlined), title: Text('View'))),
                      PopupMenuItem(value: 'edit', child: ListTile(leading: Icon(Icons.edit_outlined), title: Text('Edit'))),
                      PopupMenuItem(value: 'delete', child: ListTile(leading: Icon(Icons.delete_outline_rounded), title: Text('Delete'))),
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

/// The web's "Shape the draft to fit your current balance".
class _CreditPrompt extends StatelessWidget {
  const _CreditPrompt({required this.words, required this.need, required this.have});
  final int words, need, have;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    Widget stat(String label, int value, String unit) => Expanded(
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(18)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
                Text(ggThousands(value), style: theme.textTheme.titleLarge),
                Text(unit, style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant)),
              ],
            ),
          ),
        );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.toll_outlined, size: 32, color: Color(0xFFE8A33D)),
            const SizedBox(height: 10),
            Text('Shape the draft to fit your current balance', textAlign: TextAlign.center, style: theme.textTheme.titleLarge),
            const SizedBox(height: 8),
            Text(
              'This ${ggThousands(words)}-word run needs ${ggThousands(need)} OctoCredits. Your balance covers up to ${ggThousands(have * 10)} words in one pass.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                stat('Requested draft', words, 'words selected'),
                const SizedBox(width: 8),
                stat('OctoCredits needed', need, 'for this run'),
                const SizedBox(width: 8),
                stat('Available reach', have * 10, 'words right now'),
              ],
            ),
            const SizedBox(height: 16),
            GgPrimaryButton(label: 'Got it', onPressed: () => Navigator.pop(context)),
          ],
        ),
      ),
    );
  }
}
