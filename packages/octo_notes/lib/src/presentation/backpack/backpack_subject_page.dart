part of 'backpack_page.dart';

/// What the server takes as a file (it checks the bytes too).
const _kinds = ['pdf', 'pptx', 'docx', 'txt', 'md', 'png', 'jpg', 'jpeg', 'webp', 'mp3', 'wav'];
const _maxBytes = 50 << 20;

String _typeOf(String name) {
  final n = name.toLowerCase();
  if (n.endsWith('.pdf')) return 'application/pdf';
  if (n.endsWith('.pptx')) return 'application/vnd.openxmlformats-officedocument.presentationml.presentation';
  if (n.endsWith('.docx')) return 'application/vnd.openxmlformats-officedocument.wordprocessingml.document';
  if (n.endsWith('.txt')) return 'text/plain';
  if (n.endsWith('.md')) return 'text/markdown';
  if (n.endsWith('.mp3')) return 'audio/mpeg';
  if (n.endsWith('.wav')) return 'audio/wav';
  if (n.endsWith('.png')) return 'image/png';
  if (n.endsWith('.webp')) return 'image/webp';
  return 'image/jpeg';
}

/// One subject: the Chapter planner, and its files. Tapping a chapter brings
/// that chapter's files to the top and lights them up.
class BackpackSubjectScreen extends ConsumerStatefulWidget {
  const BackpackSubjectScreen({super.key, required this.subjectId});
  final String subjectId;

  @override
  ConsumerState<BackpackSubjectScreen> createState() => _BackpackSubjectScreenState();
}

class _BackpackSubjectScreenState extends ConsumerState<BackpackSubjectScreen> {
  /// The picked chapter; null is All.
  String? _chapter;
  bool _uploading = false;

  void _reload() {
    ref.invalidate(backpackSubjectProvider(widget.subjectId));
    ref.invalidate(backpackProvider);
  }

  Future<void> _newChapter() async {
    final made = await showChapterSheet(context, widget.subjectId);
    if (made == null) return;
    setState(() => _chapter = made.id);
    _reload();
  }

  Future<void> _upload(BackpackSubjectPage page) async {
    if (page.chapters.isEmpty) {
      _say(context, 'Create a chapter first, then add files to it.');
      await _newChapter();
      return;
    }
    final picked = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: _kinds, withData: true);
    final f = picked?.files.firstOrNull;
    if (f == null || !mounted) return;
    if (f.bytes == null) return _say(context, "Couldn't read that file.");
    if (f.size > _maxBytes) return _say(context, '${f.name} is over 50 MB.');
    final chapter = await showChapterPick(
      context,
      title: 'Which chapter?',
      subtitle: '${f.name} · ${sizeOf(f.size)}',
      chapters: page.chapters,
      current: _chapter,
    );
    if (chapter == null || !mounted) return;
    setState(() => _uploading = true);
    try {
      await ref.read(octoNotesApiProvider)!.uploadToBackpack(widget.subjectId, chapter, f.bytes!, f.name, _typeOf(f.name));
      if (!mounted) return;
      setState(() => _chapter = chapter);
      _reload();
    } on Object catch (e) {
      if (mounted) _say(context, _problem(e));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _chapterMenu(BackpackSubjectPage page, BackpackChapter c) async {
    final count = page.files.where((f) => f.chapterId == c.id).length;
    final choice = await _sheet<String>(
      context,
      (sc) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetTitle(sc, c.name),
          ListTile(
            shape: const StadiumBorder(),
            leading: const Icon(Icons.edit_outlined),
            title: const Text('Edit chapter'),
            onTap: () => Navigator.pop(sc, 'edit'),
          ),
          ListTile(
            shape: const StadiumBorder(),
            leading: Icon(Icons.delete_outline_rounded, color: Theme.of(sc).colorScheme.error),
            title: Text('Delete chapter', style: TextStyle(color: Theme.of(sc).colorScheme.error)),
            subtitle: Text(count == 0 ? 'It has no files' : 'Its $count ${count == 1 ? 'file goes' : 'files go'} with it'),
            onTap: () => Navigator.pop(sc, 'delete'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    if (choice == 'edit') {
      if (await showChapterSheet(context, widget.subjectId, chapter: c) != null) _reload();
      return;
    }
    final ok = await confirmDelete(
      context,
      title: 'Delete ${c.name}?',
      body: count == 0
          ? 'This chapter has no files.'
          : 'This chapter has $count ${count == 1 ? 'file' : 'files'}. Deleting the chapter deletes '
              '${count == 1 ? 'it' : 'them'} too.',
      action: count == 0 ? 'Delete chapter' : 'Delete chapter and files',
    );
    if (!ok || !mounted) return;
    try {
      await ref.read(octoNotesApiProvider)!.deleteChapter(c.id);
      if (!mounted) return;
      if (_chapter == c.id) setState(() => _chapter = null);
      _reload();
    } on Object catch (e) {
      if (mounted) _say(context, _problem(e));
    }
  }

  Future<void> _open(BackpackFile f) async {
    try {
      final link = await ref.read(octoNotesApiProvider)!.backpackFileLink(f.id);
      final ok = await launchUrl(Uri.parse(link['url'] as String), mode: LaunchMode.externalApplication);
      if (!ok && mounted) _say(context, "Couldn't open that file here.");
    } on Object catch (e) {
      if (mounted) _say(context, _problem(e));
    }
  }

  Future<void> _fileMenu(BackpackSubjectPage page, BackpackFile f) async {
    final choice = await _sheet<String>(
      context,
      (sc) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _sheetTitle(sc, f.filename),
          ListTile(
            shape: const StadiumBorder(),
            leading: const Icon(Icons.open_in_new_rounded),
            title: const Text('Open'),
            onTap: () => Navigator.pop(sc, 'open'),
          ),
          if (page.chapters.length > 1)
            ListTile(
              shape: const StadiumBorder(),
              leading: const Icon(Icons.drive_file_move_outline),
              title: const Text('Move to another chapter'),
              onTap: () => Navigator.pop(sc, 'move'),
            ),
          ListTile(
            shape: const StadiumBorder(),
            leading: Icon(Icons.delete_outline_rounded, color: Theme.of(sc).colorScheme.error),
            title: Text('Delete file', style: TextStyle(color: Theme.of(sc).colorScheme.error)),
            onTap: () => Navigator.pop(sc, 'delete'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    final api = ref.read(octoNotesApiProvider)!;
    try {
      switch (choice) {
        case 'open':
          await _open(f);
        case 'move':
          final to = await showChapterPick(
            context,
            title: 'Move to which chapter?',
            subtitle: f.filename,
            chapters: page.chapters,
            current: f.chapterId,
            action: 'Move',
          );
          if (to == null || to == f.chapterId) return;
          await api.moveBackpackFile(f.id, to);
          if (mounted) setState(() => _chapter = to);
          _reload();
        case 'delete':
          final ok = await confirmDelete(context, title: 'Delete ${f.filename}?', body: "You can't undo this.", action: 'Delete file');
          if (!ok) return;
          await api.deleteBackpackFile(f.id);
          _reload();
      }
    } on Object catch (e) {
      if (mounted) _say(context, _problem(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    return OctoNotesTheme.wrap(
      context: context,
      child: Builder(builder: (context) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final data = ref.watch(backpackSubjectProvider(widget.subjectId));
        final page = data.valueOrNull;
        return Scaffold(
          backgroundColor: scheme.surface,
          body: SafeArea(
            child: data.when(
              loading: () => const Center(child: CircularProgressIndicator()),
              error: (e, _) => _Message(
                icon: Icons.cloud_off_rounded,
                title: "Couldn't open this subject",
                body: _problem(e),
                action: ('Try again', _reload),
              ),
              data: (_) {
                if (page == null) {
                  return const _Message(
                    icon: Icons.lock_outline_rounded,
                    title: 'Sign in to use your Study Planner & Time Table',
                    body: 'Your subjects and files are kept with your account.',
                  );
                }
                final s = page.subject;
                final picked = page.chapters.any((c) => c.id == _chapter) ? _chapter : null;
                return ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                  children: [
                    _Rise(
                      index: 0,
                      child: Row(
                        children: [
                          IconButton.filledTonal(
                            tooltip: 'Back',
                            onPressed: () => context.canPop() ? context.pop() : context.go('/backpack'),
                            icon: const Icon(Icons.arrow_back_rounded),
                          ),
                          const HostMenuButton(tonal: true),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(s.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
                                if (s.instructor != null)
                                  Text(s.instructor!, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                          _MorphPill(
                            onPressed: _uploading ? null : () => _upload(page),
                            icon: Icons.upload_rounded,
                            label: _uploading ? 'Uploading…' : 'Upload',
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),
                    _Rise(
                      index: 1,
                      child: Row(
                        children: [
                          Expanded(
                            child: Text('Chapter planner', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                          ),
                          _MorphPill(onPressed: _newChapter, icon: Icons.add_rounded, label: 'Chapter', tonal: true),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (page.chapters.isEmpty)
                      _Rise(
                        index: 2,
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: scheme.surfaceContainerLow, borderRadius: BorderRadius.circular(24)),
                          child: Text(
                            'No chapters yet. Create your first chapter to start organizing your study materials.',
                            style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                        ),
                      )
                    else
                      _Rise(
                        index: 2,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            FilterChip(
                              label: const Text('All'),
                              selected: picked == null,
                              onSelected: (_) => setState(() => _chapter = null),
                            ),
                            for (final (i, c) in page.chapters.indexed)
                              GestureDetector(
                                onLongPress: () => _chapterMenu(page, c),
                                child: FilterChip(
                                  label: Text('${i + 1} · ${c.name}'),
                                  selected: picked == c.id,
                                  onSelected: (_) {
                                    HapticFeedback.selectionClick();
                                    setState(() => _chapter = picked == c.id ? null : c.id);
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                    if (picked != null) ...[
                      const SizedBox(height: 8),
                      _ChapterNote(chapter: page.chapters.firstWhere((c) => c.id == picked), onEdit: () => _chapterMenu(page, page.chapters.firstWhere((c) => c.id == picked))),
                    ],
                    const SizedBox(height: 20),
                    _Rise(
                      index: 3,
                      child: Row(
                        children: [
                          Expanded(child: Text('Materials', style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w600))),
                          Text('${page.files.length} ${page.files.length == 1 ? 'file' : 'files'}',
                              style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (page.files.isEmpty)
                      Text(
                        page.chapters.isEmpty ? 'Files go into chapters. Make a chapter, then Upload.' : 'No files yet. Upload one into a chapter.',
                        style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
                      )
                    else
                      _FileStack(
                        page: page,
                        chapter: picked,
                        onTap: _open,
                        onMore: (f) => _fileMenu(page, f),
                      ),
                  ],
                );
              },
            ),
          ),
        );
      }),
    );
  }
}

/// The picked chapter's description, under the chips.
class _ChapterNote extends StatelessWidget {
  const _ChapterNote({required this.chapter, required this.onEdit});
  final BackpackChapter chapter;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final d = chapter.description;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      child: Row(
        key: ValueKey(chapter.id),
        children: [
          Expanded(
            child: Text(d == null || d.isEmpty ? 'Its files are at the top.' : d,
                style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          TextButton(onPressed: onEdit, child: const Text('Edit')),
        ],
      ),
    );
  }
}

/// The files as rows that glide to their places: the picked chapter's first
/// (lit), the rest after, newest first within each.
class _FileStack extends StatelessWidget {
  const _FileStack({required this.page, required this.chapter, required this.onTap, required this.onMore});
  final BackpackSubjectPage page;
  final String? chapter;
  final ValueChanged<BackpackFile> onTap;
  final ValueChanged<BackpackFile> onMore;

  static const double _row = 68;

  @override
  Widget build(BuildContext context) {
    final order = [
      ...page.files.where((f) => chapter != null && f.chapterId == chapter),
      ...page.files.where((f) => chapter == null || f.chapterId != chapter),
    ];
    final number = {for (final (i, c) in page.chapters.indexed) c.id: i + 1};
    return SizedBox(
      height: order.length * _row,
      child: Stack(
        children: [
          for (final f in page.files)
            AnimatedPositioned(
              key: ValueKey(f.id),
              duration: const Duration(milliseconds: 620),
              curve: Curves.easeOutCubic,
              left: 0,
              right: 0,
              top: order.indexOf(f) * _row,
              height: _row - 6,
              child: _FileRow(
                file: f,
                chapterNumber: number[f.chapterId],
                lit: chapter != null && f.chapterId == chapter,
                dim: chapter != null && f.chapterId != chapter,
                onTap: () => onTap(f),
                onMore: () => onMore(f),
              ),
            ),
        ],
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.file, required this.chapterNumber, required this.lit, required this.dim, required this.onTap, required this.onMore});
  final BackpackFile file;
  final int? chapterNumber;
  final bool lit, dim;
  final VoidCallback onTap, onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final dark = theme.brightness == Brightness.dark;
    final ink = lit ? (dark ? const Color(0xFFFFB3B0) : const Color(0xFF8E0C18)) : scheme.onSurface;
    return AnimatedOpacity(
      opacity: dim ? .55 : 1,
      duration: const Duration(milliseconds: 400),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: lit ? Color.alphaBlend(_red.withValues(alpha: dark ? .22 : .12), scheme.surfaceContainerLow) : scheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: lit ? _red.withValues(alpha: .7) : Colors.transparent),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: onTap,
            onLongPress: onMore,
            child: Padding(
              padding: const EdgeInsets.only(left: 14),
              child: Row(
                children: [
                  Icon(file.icon, color: lit ? ink : scheme.onSurfaceVariant),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(file.filename,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(color: ink, fontWeight: FontWeight.w500)),
                        Text(
                          '${chapterNumber == null ? '' : 'Chapter $chapterNumber · '}${sizeOf(file.bytes)}',
                          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                  IconButton(tooltip: 'More for ${file.filename}', onPressed: onMore, icon: const Icon(Icons.more_vert_rounded)),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
