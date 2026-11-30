part of 'notebooks_page.dart';

// ===========================================================================
// The Shelf: everything the user keeps, on the same shelf and in the same
// cloth covers as Notes. Notebooks saved from Notes (the pages stay
// there: one copy, two doors), the Study Studio studios, and the user's own
// files. A cover opens the same notebook reader; a studio opens in Study
// Studio; a file opens in the phone's viewer.
// ===========================================================================

enum _DeckKind { notebook, studio, file }

enum _DeckFilter { all, notes, studios, files }

class _DeckEntry {
  const _DeckEntry({
    required this.kind,
    required this.book,
    this.pages = const [],
    this.id,
    this.target,
    this.badge,
  });

  final _DeckKind kind;

  /// The cover: its name and colour.
  final Notebook book;

  /// A notebook's lectures.
  final List<NotesSession> pages;

  /// The Shelf item's id (notebooks and files; studios are Study Studio's).
  final String? id;

  /// A studio's id, or a notebook's course (`loose` for none).
  final String? target;
  final (IconData, String)? badge;

  String get kicker => switch (kind) {
    _DeckKind.notebook => 'OCTONOTES',
    _DeckKind.studio => 'STUDY STUDIO',
    _DeckKind.file => 'YOUR FILE',
  };

  bool passes(_DeckFilter f) => switch (f) {
    _DeckFilter.all => true,
    _DeckFilter.notes => kind == _DeckKind.notebook,
    _DeckFilter.studios => kind == _DeckKind.studio,
    _DeckFilter.files => kind == _DeckKind.file,
  };
}

/// The Shelf (Organize): what you keep, on one shelf.
class DeckPage extends ConsumerStatefulWidget {
  const DeckPage({super.key});

  @override
  ConsumerState<DeckPage> createState() => _DeckPageState();
}

class _DeckPageState extends ConsumerState<DeckPage> {
  List<_DeckEntry> _all = [];
  bool _loading = true;
  bool _adding = false;
  String? _error;
  _DeckFilter _filter = _DeckFilter.all;
  int _index = 0;
  late PageController _pc = PageController(viewportFraction: 0.52);

  OctoNotesApi? get _api => ref.read(octoNotesApiProvider);

  List<_DeckEntry> get _shown => [
    for (final e in _all)
      if (e.passes(_filter)) e,
  ];

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void dispose() {
    _pc.dispose();
    super.dispose();
  }

  /// The studios to show: from Study Studio itself when the app wires it
  /// (so each one opens there), else the notes server's list.
  Future<List<DeckStudio>> _studios(OctoNotesApi api) async {
    final fromApp = ref.read(deckStudiosProvider);
    if (fromApp != null) return fromApp();
    return [
      for (final s in (await api.deckDestinations()).cast<Map<String, dynamic>>())
        if (s['kind'] == 'studyStudio')
          (
            id: (s['ref'] as String? ?? '').replaceFirst('studio:', ''),
            title: s['title'] as String? ?? 'Studio',
            subtitle: s['subtitle'] as String?,
          ),
    ];
  }

  Future<void> _load() async {
    final api = _api;
    if (api == null) {
      setState(() => _loading = false);
      return;
    }
    try {
      final r = await Future.wait<Object>([
        api.deckItems(),
        _studios(api).catchError((Object _) => <DeckStudio>[]),
        api.courses(),
        api.sessions(limit: 100),
      ]);
      final items = (r[0] as List).cast<Map<String, dynamic>>();
      final studios = r[1] as List<DeckStudio>;
      final courses = (r[2] as List).cast<Map<String, dynamic>>();
      final sessions = (r[3] as SessionPage).items;
      final out = <_DeckEntry>[];
      for (final (i, it) in items.indexed) {
        final id = it['id'] as String;
        if (it['kind'] == 'notebook') {
          final ref = it['ref'] as String? ?? 'loose';
          final c = courses.where((c) => c['id'] == ref).firstOrNull;
          if (ref != 'loose' && c == null) continue; // the course is gone
          final book = Notebook(
            id: ref == 'loose' ? null : ref,
            name:
                c?['name'] as String? ??
                it['title'] as String? ??
                'Loose pages',
            code: c?['code'] as String?,
            color: c == null
                ? const Color(0xFF8A8F8F)
                : notebookColor(c['color'] as String?, i),
          );
          out.add(
            _DeckEntry(
              kind: _DeckKind.notebook,
              book: book,
              pages: [
                for (final s in sessions)
                  if (s.courseId == book.id) s,
              ],
              id: id,
              target: ref,
            ),
          );
        } else {
          final title = it['title'] as String? ?? 'File';
          final mime = it['mime'] as String? ?? '';
          final kb = ((it['bytes'] as num?) ?? 0) / 1024;
          final size = kb > 1024
              ? '${(kb / 1024).toStringAsFixed(1)} MB'
              : '${kb.round()} KB';
          out.add(
            _DeckEntry(
              kind: _DeckKind.file,
              book: Notebook(
                id: id,
                name: title,
                color: const Color(0xFF1D9E75),
              ),
              id: id,
              badge: (
                mime.contains('pdf')
                    ? Icons.picture_as_pdf_outlined
                    : mime.startsWith('image/')
                    ? Icons.image_outlined
                    : Icons.slideshow_outlined,
                size,
              ),
            ),
          );
        }
      }
      for (final (i, s) in studios.indexed) {
        out.add(
          _DeckEntry(
            kind: _DeckKind.studio,
            book: Notebook(
              id: 'studio:${s.id}',
              name: s.title,
              code: s.subtitle,
              color: _studioColors[i % _studioColors.length],
            ),
            target: s.id,
            badge: (Icons.style_outlined, 'Study Studio'),
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _all = out;
        _loading = false;
        _error = null;
      });
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e is NotesApiException
              ? e.message
              : "Couldn't open The Shelf.";
        });
      }
    }
  }

  static const _studioColors = [
    Color(0xFFD85A30),
    Color(0xFF9B6BE8),
    Color(0xFF5B8DEF),
    Color(0xFFBA7517),
  ];

  void _say(String m) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(content: Text(m), behavior: SnackBarBehavior.floating),
    );

  void _setFilter(_DeckFilter f) {
    if (f == _filter) return;
    HapticFeedback.selectionClick();
    setState(() {
      _filter = f;
      _index = 0;
      // A fresh shelf for the new set, from its first cover.
      _pc.dispose();
      _pc = PageController(viewportFraction: 0.52);
    });
  }

  Future<void> _open(_DeckEntry e) async {
    HapticFeedback.heavyImpact();
    switch (e.kind) {
      case _DeckKind.notebook:
        await context.push(
          '/notes/notebook?course=${e.target ?? 'loose'}',
          extra: e.book,
        );
      case _DeckKind.studio:
        // Study Studio's tab: back there returns to its studios.
        context.go('/study/${e.target}');
      case _DeckKind.file:
        try {
          final link = await _api!.deckFileLink(e.id!);
          final ok = await launchUrl(
            Uri.parse(link['url'] as String),
            mode: LaunchMode.externalApplication,
          );
          if (!ok) _say("Couldn't open that file here.");
        } on Object catch (err) {
          _say(
            err is NotesApiException ? err.message : "Couldn't open that file.",
          );
        }
    }
  }

  Future<void> _addFile() async {
    final api = _api;
    if (api == null || _adding) {
      if (api == null) _say('Sign in to keep files on The Shelf.');
      return;
    }
    HapticFeedback.mediumImpact();
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['pdf', 'pptx', 'png', 'jpg', 'jpeg', 'webp'],
      withData: true,
    );
    final f = picked?.files.singleOrNull;
    final bytes = f?.bytes;
    if (f == null || bytes == null) return;
    final ext = f.name.toLowerCase().split('.').last;
    final type = switch (ext) {
      'pdf' => 'application/pdf',
      'png' => 'image/png',
      'webp' => 'image/webp',
      'pptx' =>
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
      _ => 'image/jpeg',
    };
    setState(() => _adding = true);
    try {
      await api.uploadToDeck(bytes, f.name, type);
      await _load();
      if (!mounted) return;
      unawaited(HapticFeedback.mediumImpact());
      // Glide to the new file.
      final at = _shown.indexWhere(
        (e) => e.kind == _DeckKind.file && e.book.name == f.name,
      );
      if (at >= 0 && _pc.hasClients) {
        await _pc.animateToPage(
          at,
          duration: Duration(milliseconds: 520 + 90 * at.clamp(0, 5)),
          curve: Curves.easeOutCubic,
        );
      }
    } on Object catch (e) {
      _say(e is NotesApiException ? e.message : "Couldn't add that file.");
    } finally {
      if (mounted) setState(() => _adding = false);
    }
  }

  Future<void> _actions(_DeckEntry e) async {
    HapticFeedback.heavyImpact();
    final remove = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.open_in_new_rounded),
              title: Text(
                e.kind == _DeckKind.studio ? 'Open in Study Studio' : 'Open',
              ),
              onTap: () => Navigator.pop(context, false),
            ),
            if (e.id != null)
              ListTile(
                leading: const Icon(Icons.remove_circle_outline_rounded),
                title: const Text('Take off The Shelf'),
                subtitle: Text(
                  e.kind == _DeckKind.notebook
                      ? 'It stays in Notes.'
                      : 'The file is removed.',
                ),
                onTap: () => Navigator.pop(context, true),
              ),
          ],
        ),
      ),
    );
    if (remove == null || !mounted) return;
    if (!remove) {
      await _open(e);
      return;
    }
    final before = _all;
    setState(
      () => _all = [
        for (final x in _all)
          if (x != e) x,
      ],
    );
    try {
      await _api?.removeFromDeck(e.id!);
      unawaited(HapticFeedback.lightImpact());
    } on Object catch (err) {
      if (!mounted) return;
      setState(() => _all = before);
      _say(err is NotesApiException ? err.message : "Couldn't take it off.");
    }
  }

  @override
  Widget build(BuildContext context) => OctoNotesTheme.wrap(
    context: context,
    child: Builder(builder: _build),
  );

  Widget _build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final shown = _shown;
    final current = shown.isEmpty
        ? null
        : shown[_index.clamp(0, shown.length - 1)];
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 4, 16, 0),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Back',
                    onPressed: () => Navigator.of(context).maybePop(),
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const HostMenuButton(),
                  const Spacer(),
                  if (_adding)
                    const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 1.8),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 6, 24, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Everything you keep',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontFamily: quoteFont,
                      fontStyle: FontStyle.italic,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  Text(
                    'The Shelf',
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.8,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              height: 38,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    for (final (f, label) in const [
                      (_DeckFilter.all, 'All'),
                      (_DeckFilter.notes, 'Notes'),
                      (_DeckFilter.studios, 'Study Studio'),
                      (_DeckFilter.files, 'Your files'),
                    ])
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: ChoiceChip(
                          label: Text(label),
                          selected: _filter == f,
                          showCheckmark: false,
                          onSelected: (_) => _setFilter(f),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _loading
                  ? const Center(
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : _error != null
                  ? _DeckEmpty(
                      title: _error!,
                      body: 'Check the connection and try again.',
                      action: ('Try again', _load),
                    )
                  : Column(
                      children: [
                        const Spacer(),
                        _deckShelf(shown),
                        const SizedBox(height: 14),
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 380),
                          child: Column(
                            key: ValueKey(current?.book.name ?? 'add'),
                            children: [
                              Text(
                                current?.book.name ?? 'Add a file',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                current == null
                                    ? 'PDF, slides or photos'
                                    : switch (current.kind) {
                                        _DeckKind.notebook =>
                                          '${current.pages.length} lectures · Notes',
                                        _DeckKind.studio =>
                                          current.book.code ?? 'Study Studio',
                                        _DeckKind.file =>
                                          current.badge?.$2 ?? 'Your file',
                                      },
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_all.isEmpty)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(40, 18, 40, 0),
                            child: Text(
                              'Save a notebook from Notes, or add your own file.',
                              textAlign: TextAlign.center,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        const Spacer(flex: 2),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// The same 3D shelf as Notebooks, with "Add a file" at its end.
  Widget _deckShelf(List<_DeckEntry> shown) {
    final count = shown.length + 1;
    return Column(
      children: [
        SizedBox(
          height: 290,
          child: PageView.builder(
            controller: _pc,
            itemCount: count,
            onPageChanged: (i) {
              HapticFeedback.selectionClick();
              setState(() => _index = i);
            },
            itemBuilder: (context, i) => AnimatedBuilder(
              animation: _pc,
              builder: (context, _) {
                final page = _pc.hasClients && _pc.position.haveDimensions
                    ? _pc.page!
                    : _index.toDouble();
                final a = (i - page).clamp(-1.5, 1.5);
                return Center(
                  child: Transform(
                    alignment: Alignment.center,
                    transform: Matrix4.identity()
                      ..setEntry(3, 2, 0.0012)
                      ..rotateY(-a * 0.66)
                      ..scaleByDouble(
                        1 - a.abs() * 0.1,
                        1 - a.abs() * 0.1,
                        1,
                        1,
                      ),
                    child: Opacity(
                      opacity: (1 - a.abs() * 0.3).clamp(0.2, 1),
                      child: i == shown.length
                          ? _NewCover(onTap: _addFile, label: 'Add a file')
                          : GestureDetector(
                              onTap: () {
                                if (i != page.round()) {
                                  _pc.animateToPage(
                                    i,
                                    duration: const Duration(milliseconds: 450),
                                    curve: Curves.easeOutCubic,
                                  );
                                  return;
                                }
                                unawaited(_open(shown[i]));
                              },
                              onLongPress: () => _actions(shown[i]),
                              child: Hero(
                                tag: shown[i].kind == _DeckKind.notebook
                                    ? 'notebook-${shown[i].book.id ?? 'loose'}'
                                    : 'deck-${shown[i].book.id}',
                                child: _Cover(
                                  book: shown[i].book,
                                  pages: shown[i].pages,
                                  shine: a,
                                  kicker: shown[i].kicker,
                                  badge: shown[i].badge,
                                ),
                              ),
                            ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < count; i++)
              AnimatedContainer(
                duration: const Duration(milliseconds: 350),
                curve: Curves.easeOutBack,
                margin: const EdgeInsets.symmetric(horizontal: 3),
                width: i == _index ? 18 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: i == _index && i < shown.length
                      ? shown[i].book.color
                      : const Color(0xFF3A3C3C),
                  borderRadius: BorderRadius.circular(3),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

class _DeckEmpty extends StatelessWidget {
  const _DeckEmpty({required this.title, required this.body, this.action});
  final String title;
  final String body;
  final (String, VoidCallback)? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 6),
            Text(
              body,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 12),
              TextButton(onPressed: action!.$2, child: Text(action!.$1)),
            ],
          ],
        ),
      ),
    );
  }
}
