import 'dart:async';

import 'package:cockpit_ui/cockpit_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../application/session_providers.dart';
import '../../domain/pairing.dart';
import '../../theme/octo_notes_theme.dart';
import 'pair_panel.dart';
import 'pairing_widgets.dart';

/// New session on a phone: a sheet that rises over Home, with what the
/// computer's dialog has (`pc_new_session.dart`): title, notebook, where to
/// record, slides and materials; Start stays at the bottom. Only what works.
/// [courseId] picks the notebook (course) up front, e.g. "New page in Biology 101".
Future<void> showNewSessionSheet(BuildContext context, {String? courseId}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    builder: (sheetContext) => OctoNotesTheme.wrap(
      context: context,
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: .84,
        minChildSize: .5,
        maxChildSize: 1,
        snap: true,
        snapSizes: const [.84],
        builder: (_, scroll) => NewSessionSheet(scroll: scroll, courseId: courseId),
      ),
    ),
  );
}

class _Course {
  const _Course(this.id, this.name);
  final String? id;
  final String name;
}

/// Lectures without a notebook.
const _loose = _Course(null, 'Loose pages');

/// Settings kept for "Use last settings".
const _lastKey = 'octonotes.lastSession';

class NewSessionSheet extends ConsumerStatefulWidget {
  const NewSessionSheet({super.key, required this.scroll, this.courseId});

  final ScrollController scroll;
  final String? courseId;

  @override
  ConsumerState<NewSessionSheet> createState() => _NewSessionSheetState();
}

class _NewSessionSheetState extends ConsumerState<NewSessionSheet> {
  final _title = TextEditingController();
  bool _titleEdited = false;
  List<_Course> _courses = const [];
  _Course? _course;
  bool _otherPhone = false;
  final _files = <PlatformFile>[];
  bool _usedLast = false;
  bool _starting = false;
  Pairing? _pairing;

  /// Read once: the sheet still cancels an unused pairing while it closes.
  late final _api = ref.read(octoNotesApiProvider);

  void _cancelPairing() {
    final p = _pairing;
    _pairing = null;
    if (p != null && !p.isStarted) {
      unawaited(_api?.cancelPairing(p.id).catchError((_) {}));
    }
  }

  @override
  void initState() {
    super.initState();
    _title.addListener(() => _titleEdited = _title.text != _autoTitle());
    _loadCourses();
  }

  Future<void> _loadCourses() async {
    final api = ref.read(octoNotesApiProvider);
    var list = const [
      _Course(null, 'Biology 101'),
      _Course(null, 'Macroeconomics'),
      _Course(null, 'Contract Law'),
    ];
    if (api != null) {
      try {
        list = [
          for (final c in await api.courses())
            if (c is Map) _Course(c['id'] as String?, '${c['name']}'),
        ];
      } on Object {
        // Offline: no courses to pick; the title still works.
        list = const [];
      }
    }
    if (!mounted) return;
    setState(() {
      _courses = [...list, _loose];
      _course = list.where((c) => c.id != null && c.id == widget.courseId).firstOrNull ?? (list.isEmpty ? _loose : list.first);
      if (!_titleEdited) _title.text = _autoTitle();
    });
  }

  String _autoTitle() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final when = '${months[now.month - 1]} ${now.day}, $h:${now.minute.toString().padLeft(2, '0')} '
        '${now.hour < 12 ? 'AM' : 'PM'}';
    return _course == null || identical(_course, _loose) ? 'Lecture · $when' : '${_course!.name} · $when';
  }

  void _pickCourse(_Course c) {
    setState(() {
      _course = c;
      if (!_titleEdited) _title.text = _autoTitle();
    });
  }

  Future<void> _addCourse() async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('New notebook'),
        content: TextField(
          controller: name,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'Organic Chemistry'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add')),
        ],
      ),
    );
    final n = name.text.trim();
    if (ok != true || n.isEmpty) return;
    String? id;
    final api = ref.read(octoNotesApiProvider);
    if (api != null) {
      try {
        id = (await api.createCourse(n))['id'] as String?;
      } on Object catch (e) {
        if (mounted) _say("Couldn't add the notebook: $e");
        return;
      }
    }
    final c = _Course(id, n);
    setState(() => _courses = [..._courses.where((x) => !identical(x, _loose)), c, _loose]);
    _pickCourse(c);
  }

  Future<void> _useLast() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getStringList(_lastKey);
    if (saved == null || saved.length < 6) {
      _say('No earlier session on this phone yet.');
      return;
    }
    setState(() {
      final course = _courses.where((c) => c.name == saved[0]).firstOrNull;
      if (course != null && widget.courseId == null) _course = course;
      _otherPhone = saved[2] == '1';
      if (!_titleEdited) _title.text = _autoTitle();
      _usedLast = true;
    });
  }

  Future<void> _saveLast() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_lastKey, [
      _course?.name ?? '',
      '2', // was the workspace; kept so saved settings still read
      _otherPhone ? '1' : '0',
      // Were the AI switches; kept so older saved settings still read.
      '1',
      '1',
      '0',
    ]);
  }

  /// What the server takes as a material (it checks the bytes too).
  static const _kinds = ['pdf', 'pptx', 'docx', 'txt', 'md', 'png', 'jpg', 'jpeg', 'webp', 'mp3', 'wav'];
  static const _maxBytes = 50 << 20;

  Future<void> _addFiles() async {
    final picked = await FilePicker.platform.pickFiles(
      allowMultiple: true,
      type: FileType.custom,
      allowedExtensions: _kinds,
      withData: true,
    );
    if (picked == null || !mounted) return;
    final big = [for (final f in picked.files) if (f.size > _maxBytes) f.name];
    setState(() {
      for (final f in picked.files) {
        if (f.bytes != null && f.size <= _maxBytes && !_files.any((g) => g.name == f.name && g.size == f.size)) _files.add(f);
      }
    });
    if (big.isNotEmpty) _say('${big.join(', ')}: over 50 MB, too big to upload here.');
  }

  static String _type(String name) {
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

  static IconData _icon(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.pdf')) return Icons.picture_as_pdf_rounded;
    if (n.endsWith('.pptx')) return Icons.slideshow_rounded;
    if (n.endsWith('.docx') || n.endsWith('.txt') || n.endsWith('.md')) return Icons.description_outlined;
    if (n.endsWith('.mp3') || n.endsWith('.wav')) return Icons.audiotrack_rounded;
    return Icons.image_outlined;
  }

  static String _size(int bytes) =>
      bytes >= 1 << 20 ? '${(bytes / (1 << 20)).toStringAsFixed(1)} MB' : '${(bytes / 1024).ceil()} KB';

  void _say(String m) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _start() async {
    if (_otherPhone && !(_pairing?.isPaired ?? false)) {
      _say('Pair the other phone first, or record on this phone.');
      return;
    }
    final title = _title.text.trim().isEmpty ? _autoTitle() : _title.text.trim();
    setState(() => _starting = true);
    final router = GoRouter.of(context);
    final navigator = Navigator.of(context);
    final api = ref.read(octoNotesApiProvider);
    // This phone records and works the session (solo), or another phone
    // records and this one receives the transcript.
    final role = _otherPhone ? 'receiver' : 'solo';
    var target = '/notes/session?role=$role';
    if (api != null) {
      try {
        final session = await api.createSession(
          title: title,
          courseId: _course?.id,
          workspaceMode: 'both',
          config: const {'record': true},
        );
        if (_otherPhone) {
          await api.startPairing(_pairing!.id, session.id);
          PairHaptics.start();
        }
        // The slides go up with the session; one that fails doesn't stop it.
        final failed = <String>[];
        for (final f in _files) {
          try {
            await api.uploadMaterial(session.id, f.bytes!, f.name, _type(f.name));
          } on Object {
            failed.add(f.name);
          }
        }
        if (failed.isNotEmpty) _say("Couldn't upload ${failed.join(', ')}. Add it from the session.");
        target = '/notes/session?id=${session.id}&role=$role';
      } on Object catch (e) {
        if (mounted) {
          setState(() => _starting = false);
          _say('Could not start the session: $e');
        }
        return;
      }
    }
    _pairing = null; // Handed over: not cancelled on close.
    await _saveLast();
    navigator.pop();
    router.go(target);
  }

  @override
  void dispose() {
    _cancelPairing();
    _title.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fill = scheme.surfaceContainerHigh;
    final label = theme.textTheme.labelMedium?.copyWith(
      color: scheme.onSurfaceVariant,
      letterSpacing: .6,
    );
    Widget heading(String t) => Padding(
          padding: const EdgeInsets.only(top: CockpitSpacing.lg, bottom: CockpitSpacing.sm),
          child: Text(t.toUpperCase(), style: label),
        );

    return Material(
      color: scheme.surface,
      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          Expanded(
            child: ListView(
              controller: widget.scroll,
              padding: const EdgeInsets.fromLTRB(CockpitSpacing.lg, 0, CockpitSpacing.lg, CockpitSpacing.lg),
              children: [
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: CockpitSpacing.sm, bottom: CockpitSpacing.md),
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: scheme.outlineVariant,
                      borderRadius: BorderRadius.circular(9),
                    ),
                  ),
                ),
                Row(
                  children: [
                    Expanded(child: Text('New session', style: theme.textTheme.titleLarge)),
                    ActionChip(
                      avatar: Icon(_usedLast ? Icons.check_rounded : Icons.history_rounded, size: 16),
                      label: Text(_usedLast ? 'Last settings used' : 'Use last settings'),
                      onPressed: _useLast,
                    ),
                  ],
                ),
                heading('Title'),
                TextField(controller: _title, textInputAction: TextInputAction.done),
                heading('Notebook'),
                Wrap(
                  spacing: CockpitSpacing.sm,
                  runSpacing: CockpitSpacing.sm,
                  children: [
                    for (final c in _courses)
                      ChoiceChip(
                        label: Text(c.name),
                        selected: identical(c, _course),
                        onSelected: (_) => _pickCourse(c),
                        showCheckmark: false,
                        selectedColor: scheme.primary,
                        labelStyle: TextStyle(color: identical(c, _course) ? scheme.onPrimary : null),
                      ),
                    ActionChip(
                      avatar: const Icon(Icons.add_rounded, size: 16),
                      label: const Text('Notebook'),
                      onPressed: _addCourse,
                    ),
                  ],
                ),
                heading('Record on'),
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('This phone'), icon: Icon(Icons.smartphone_rounded)),
                    ButtonSegment(value: true, label: Text('Another phone'), icon: Icon(Icons.phonelink_ring_rounded)),
                  ],
                  selected: {_otherPhone},
                  onSelectionChanged: (s) => setState(() {
                    _otherPhone = s.first;
                    if (!_otherPhone) _cancelPairing();
                  }),
                ),
                const SizedBox(height: CockpitSpacing.sm),
                if (!_otherPhone)
                  _InfoRow(
                    fill: fill,
                    icon: Icons.mic_none_rounded,
                    text: 'This phone records the lecture',
                    trailing: Text('Ready', style: theme.textTheme.labelMedium?.copyWith(color: CockpitColors.brand.success)),
                  )
                else
                  PairPanel(onChanged: (p) => _pairing = p, onPaired: () => setState(() {})),
                const SizedBox(height: CockpitSpacing.sm),
                heading('Slides and materials'),
                for (final f in _files)
                  Padding(
                    padding: const EdgeInsets.only(bottom: CockpitSpacing.sm),
                    child: _InfoRow(
                      fill: fill,
                      icon: _icon(f.name),
                      text: f.name,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(_size(f.size), style: theme.textTheme.labelMedium?.copyWith(color: scheme.onSurfaceVariant)),
                          IconButton(
                            tooltip: 'Remove ${f.name}',
                            visualDensity: VisualDensity.compact,
                            icon: const Icon(Icons.close_rounded, size: 18),
                            onPressed: () => setState(() => _files.remove(f)),
                          ),
                        ],
                      ),
                    ),
                  ),
                Material(
                  color: Colors.transparent,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                    side: BorderSide(color: scheme.outlineVariant),
                  ),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(14),
                    onTap: _addFiles,
                    child: Padding(
                      padding: const EdgeInsets.all(CockpitSpacing.md),
                      child: Row(
                        children: [
                          const Icon(Icons.upload_file_rounded, size: 20),
                          const SizedBox(width: CockpitSpacing.sm),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(_files.isEmpty ? 'Add slides, documents, pictures or audio' : 'Add more',
                                    style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600)),
                                Text('PDF, PPTX, DOCX, TXT, MD, PNG, JPEG, WEBP, MP3, WAV · up to 50 MB',
                                    style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          // Start stays put while the options scroll.
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(CockpitSpacing.lg, CockpitSpacing.sm, CockpitSpacing.lg, CockpitSpacing.md),
              child: SizedBox(
                width: double.infinity,
                height: 52,
                child: FilledButton.icon(
                  onPressed: _starting ? null : _start,
                  icon: _starting
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.fiber_manual_record_rounded),
                  label: Text(
                    _otherPhone && (_pairing?.isPaired ?? false)
                        ? 'Start · record on ${_pairing!.recorderName ?? 'the other phone'}'
                        : 'Start session',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.fill, required this.icon, required this.text, this.trailing});

  final Color fill;
  final IconData icon;
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Container(
        padding: const EdgeInsets.symmetric(horizontal: CockpitSpacing.md, vertical: CockpitSpacing.md),
        decoration: BoxDecoration(color: fill, borderRadius: BorderRadius.circular(14)),
        child: Row(
          children: [
            Icon(icon, size: 20),
            const SizedBox(width: CockpitSpacing.sm),
            Expanded(child: Text(text, style: Theme.of(context).textTheme.bodyMedium)),
            ?trailing,
          ],
        ),
      );
}
