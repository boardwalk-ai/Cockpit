import 'dart:async';

import 'package:cockpit_ui/cockpit_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../application/session_providers.dart';
import '../../domain/pairing.dart';
import '../notebooks/notebooks_page.dart' show notebookColor;
import 'pair_panel.dart';
import 'pairing_widgets.dart';

const _red = Color(0xFFE11D2E);
const _gold = Color(0xFFE8B84B);
const _serif = 'packages/cockpit_ui/Literata';
const _loose = Color(0xFF8A8F8F);

/// New session on a computer (the phone has its own sheet,
/// `new_session_sheet.dart`). Two columns: what the session is (title,
/// notebook, slides) and where it records (this computer, or my phone by QR).
/// Only what works: no switches that do nothing. Shown by
/// `showNewSessionDialog`.

/// A notebook to file the lecture in; `id == null` is Loose pages.
class _Course {
  const _Course(this.id, this.name, this.color);
  final String? id;
  final String name;
  final Color color;
}

/// Settings kept for "Use last settings" here (notebook name, -, my phone).
const _lastKey = 'octonotes.lastSession.pc';

class PcNewSession extends ConsumerStatefulWidget {
  const PcNewSession({super.key, required this.scroll, this.courseId, this.phone = false});

  final ScrollController scroll;
  final String? courseId;

  /// Start with my phone as the recorder.
  final bool phone;

  @override
  ConsumerState<PcNewSession> createState() => _PcNewSessionState();
}

class _PcNewSessionState extends ConsumerState<PcNewSession> {
  final _title = TextEditingController();
  bool _titleEdited = false;
  List<_Course> _courses = const [];
  int _course = 0;
  late bool _otherPhone = widget.phone;
  final _files = <PlatformFile>[];
  bool _usedLast = false;
  bool _starting = false;
  Pairing? _pairing;

  /// Read once: the sheet still cancels an unused pairing while it closes.
  late final _api = ref.read(octoNotesApiProvider);

  _Course? get _picked => _courses.isEmpty ? null : _courses[_course];
  bool get _paired => _pairing?.isPaired ?? false;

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
    // Without a server (the in-memory demo) a few sample notebooks.
    var list = const [
      _Course(null, 'Biology 101', Color(0xFFE11D2E)),
      _Course(null, 'Macroeconomics', Color(0xFF5B8DEF)),
      _Course(null, 'Contract Law', Color(0xFF3FB27F)),
    ];
    if (api != null) {
      try {
        final raw = await api.courses();
        list = [
          for (var i = 0; i < raw.length; i++)
            if (raw[i] is Map)
              _Course((raw[i] as Map)['id'] as String?, '${(raw[i] as Map)['name']}',
                  notebookColor((raw[i] as Map)['color'] as String?, i)),
        ];
      } on Object {
        // Offline: only Loose pages; the title still works.
        list = const [];
      }
    }
    if (!mounted) return;
    setState(() {
      _courses = [...list, const _Course(null, 'Loose pages', _loose)];
      final want = list.indexWhere((c) => c.id != null && c.id == widget.courseId);
      _course = want >= 0 ? want : 0;
      if (!_titleEdited) _title.text = _autoTitle();
    });
  }

  String _autoTitle() {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final h = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final when = '${months[now.month - 1]} ${now.day}, $h:${now.minute.toString().padLeft(2, '0')} '
        '${now.hour < 12 ? 'AM' : 'PM'}';
    final c = _picked;
    return c == null || (c.id == null && c.name == 'Loose pages') ? 'Lecture · $when' : '${c.name} · $when';
  }

  void _pickCourse(int i) {
    HapticFeedback.selectionClick();
    setState(() {
      _course = i;
      if (!_titleEdited) _title.text = _autoTitle();
    });
  }

  /// A new notebook: asks its name, makes it on the server, picks it.
  Future<void> _newNotebook() async {
    final name = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('New notebook'),
        content: TextField(
          controller: name,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          decoration: const InputDecoration(hintText: 'Organic Chemistry'),
          onSubmitted: (_) => Navigator.pop(c, true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Add')),
        ],
      ),
    );
    final n = name.text.trim();
    name.dispose();
    if (ok != true || n.isEmpty) return;
    String? id;
    Color color = notebookColor(null, _courses.length - 1);
    final api = ref.read(octoNotesApiProvider);
    if (api != null) {
      try {
        final made = await api.createCourse(n);
        id = made['id'] as String?;
        color = notebookColor(made['color'] as String?, _courses.length - 1);
      } on Object catch (e) {
        if (mounted) _say("Couldn't add the notebook: $e");
        return;
      }
    }
    if (!mounted) return;
    final at = _courses.length - 1; // before Loose pages
    setState(() => _courses = [..._courses.sublist(0, at), _Course(id, n, color), _courses.last]);
    _pickCourse(at);
  }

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

  /// What the server takes as a material (it checks the bytes too).
  static const _kinds = ['pdf', 'pptx', 'docx', 'txt', 'md', 'png', 'jpg', 'jpeg', 'webp', 'mp3', 'wav'];
  static const _maxBytes = 50 << 20;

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

  Future<void> _useLast() async {
    final p = await SharedPreferences.getInstance();
    final saved = p.getStringList(_lastKey);
    if (saved == null || saved.length < 3) {
      _say('No earlier session here yet.');
      return;
    }
    setState(() {
      final i = _courses.indexWhere((c) => c.name == saved[0]);
      if (i >= 0 && widget.courseId == null) _course = i;
      _otherPhone = saved[2] == '1';
      if (!_titleEdited) _title.text = _autoTitle();
      _usedLast = true;
    });
  }

  Future<void> _saveLast() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(_lastKey, [_picked?.name ?? '', '2', _otherPhone ? '1' : '0']);
  }

  void _say(String m) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  Future<void> _start() async {
    if (_otherPhone && !_paired) {
      _say('Pair your phone first, or record with this computer.');
      return;
    }
    final title = _title.text.trim().isEmpty ? _autoTitle() : _title.text.trim();
    setState(() => _starting = true);
    final router = GoRouter.of(context);
    final navigator = Navigator.of(context);
    final api = ref.read(octoNotesApiProvider);
    // This device records and works the session (solo), or the phone
    // records and this one receives the transcript.
    final role = _otherPhone ? 'receiver' : 'solo';
    var target = '/notes/session?role=$role';
    if (api != null) {
      try {
        final session = await api.createSession(
          title: title,
          courseId: _picked?.id,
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

  // ---------------------------------------------------------------------------

  Widget _eyebrow(String t) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: CockpitSpacing.sm),
      child: Text(t.toUpperCase(),
          style: theme.textTheme.labelSmall?.copyWith(color: theme.colorScheme.onSurfaceVariant, letterSpacing: 1.2)),
    );
  }

  Widget _header() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    final now = DateTime.now();
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${days[now.weekday - 1]}, ${months[now.month - 1]} ${now.day}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: _serif,
                    fontStyle: FontStyle.italic,
                    color: scheme.onSurfaceVariant,
                  )),
              Text('New Session',
                  style: theme.textTheme.headlineMedium?.copyWith(fontWeight: FontWeight.w800, letterSpacing: -1)),
            ],
          ),
        ),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
          onPressed: _useLast,
          icon: Icon(_usedLast ? Icons.check_rounded : Icons.history_rounded, size: 16),
          label: Text(_usedLast ? 'Last settings used' : 'Use last settings'),
        ),
        IconButton(
            tooltip: 'Close',
            icon: const Icon(Icons.close_rounded),
            onPressed: () => Navigator.of(context).pop(),
          ),
      ],
    );
  }

  Widget _titleField() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _eyebrow('Title'),
        TextField(
          controller: _title,
          textInputAction: TextInputAction.done,
          style: theme.textTheme.titleLarge?.copyWith(fontFamily: _serif, fontWeight: FontWeight.w500),
          decoration: InputDecoration(
            isDense: true,
            filled: false,
            contentPadding: const EdgeInsets.symmetric(vertical: 8),
            border: UnderlineInputBorder(borderSide: BorderSide(color: scheme.outlineVariant)),
            enabledBorder: UnderlineInputBorder(borderSide: BorderSide(color: scheme.outlineVariant)),
            focusedBorder: const UnderlineInputBorder(borderSide: BorderSide(color: _red, width: 1.5)),
          ),
        ),
      ],
    );
  }

  Widget _shelf() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _eyebrow('Notebook'),
        SizedBox(
          height: 104,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
              for (var i = 0; i < _courses.length; i++) ...[
                _Spine(
                  name: _courses[i].name,
                  color: _courses[i].color,
                  selected: i == _course,
                  onTap: () => _pickCourse(i),
                ),
                const SizedBox(width: CockpitSpacing.xs),
              ],
              _Spine(name: 'New', color: null, selected: false, onTap: _newNotebook),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _materials() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _eyebrow('Slides and materials'),
        for (final f in _files)
          Container(
            margin: const EdgeInsets.only(bottom: CockpitSpacing.sm),
            padding: const EdgeInsets.fromLTRB(CockpitSpacing.md, 4, 4, 4),
            decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(14)),
            child: Row(
              children: [
                Icon(_icon(f.name), size: 20, color: _red),
                const SizedBox(width: CockpitSpacing.sm),
                Expanded(child: Text(f.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodyMedium)),
                Text(_size(f.size), style: muted),
                IconButton(
                  tooltip: 'Remove ${f.name}',
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.close_rounded, size: 18),
                  onPressed: () => setState(() => _files.remove(f)),
                ),
              ],
            ),
          ),
        // The whole box adds files; full width, so the column lines up.
        _DashedBox(
          color: scheme.outlineVariant,
          child: Material(
            type: MaterialType.transparency,
            child: InkWell(
              borderRadius: BorderRadius.circular(16),
              onTap: _addFiles,
              child: Padding(
                padding: const EdgeInsets.all(CockpitSpacing.md),
                child: Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(color: scheme.surfaceContainerHigh, shape: BoxShape.circle),
                      child: Icon(Icons.upload_file_rounded, size: 20, color: scheme.onSurfaceVariant),
                    ),
                    const SizedBox(width: CockpitSpacing.md),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(_files.isEmpty ? 'Add slides, documents, pictures or audio' : 'Add more',
                              style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                          Text('PDF, PPTX, DOCX, TXT, MD, PNG, JPEG, WEBP, MP3, WAV · up to 50 MB', style: muted),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _recordOn() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _eyebrow('Record on'),
        _PickCard(
          icon: Icons.laptop_rounded,
          title: 'This computer',
          subtitle: 'Its microphone records',
          tint: _red,
          selected: !_otherPhone,
          onTap: () => setState(() {
            _otherPhone = false;
            _cancelPairing();
          }),
        ),
        const SizedBox(height: CockpitSpacing.sm),
        _PickCard(
          icon: Icons.qr_code_2_rounded,
          title: 'My phone',
          subtitle: 'It records, you write here',
          tint: _gold,
          selected: _otherPhone,
          onTap: () => setState(() => _otherPhone = true),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 520),
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: _otherPhone
              ? Padding(
                  padding: const EdgeInsets.only(top: CockpitSpacing.md),
                  child: PairPanel(qrFirst: true, onChanged: (p) => _pairing = p, onPaired: () => setState(() {})),
                )
              : const SizedBox(width: double.infinity),
        ),
      ],
    );
  }

  Widget _footer() {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final waiting = _otherPhone && !_paired;
    final label = _starting
        ? 'Starting…'
        : waiting
            ? 'Pair your phone first'
            : _otherPhone
                ? 'Start · record on ${_pairing!.recorderName ?? 'your phone'}'
                : 'Start session';
    final start = AnimatedContainer(
      duration: const Duration(milliseconds: 450),
      curve: Curves.easeOutCubic,
      height: 52,
      decoration: BoxDecoration(
        color: waiting ? scheme.surfaceContainerHighest : _red,
        borderRadius: BorderRadius.circular(99),
        boxShadow: [if (!waiting) BoxShadow(color: _red.withValues(alpha: 0.35), blurRadius: 20, offset: const Offset(0, 8))],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: _starting ? null : _start,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_starting)
                  const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                else if (!waiting)
                  const Icon(Icons.fiber_manual_record_rounded, size: 14, color: Colors.white),
                if (_starting || !waiting) const SizedBox(width: CockpitSpacing.sm),
                Flexible(
                  child: Text(label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                        color: waiting ? scheme.onSurfaceVariant : Colors.white,
                      )),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    final summary = [
      _picked?.name ?? 'Loose pages',
      _otherPhone ? 'My phone records' : 'This computer records',
      if (_files.isNotEmpty) '${_files.length} ${_files.length == 1 ? 'file' : 'files'}',
    ].join(' · ');
    return Container(
      padding: const EdgeInsets.fromLTRB(CockpitSpacing.xl, CockpitSpacing.md, CockpitSpacing.xl, CockpitSpacing.lg),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)))),
      child: Row(
        children: [
          Expanded(
            child: Text(summary,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: scheme.onSurfaceVariant),
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancel'),
          ),
          const SizedBox(width: CockpitSpacing.sm),
          start,
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const gap = SizedBox(height: CockpitSpacing.xl);
    return Material(
        color: scheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(28),
        clipBehavior: Clip.antiAlias,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(CockpitSpacing.xl, CockpitSpacing.lg, CockpitSpacing.md, CockpitSpacing.md),
              child: _Rise(index: 0, child: _header()),
            ),
            Flexible(
              child: SingleChildScrollView(
                controller: widget.scroll,
                padding: const EdgeInsets.fromLTRB(CockpitSpacing.xl, CockpitSpacing.sm, CockpitSpacing.xl, CockpitSpacing.xl),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 11,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _Rise(index: 1, child: _titleField()),
                          gap,
                          _Rise(index: 2, child: _shelf()),
                          gap,
                          _Rise(index: 3, child: _materials()),
                        ],
                      ),
                    ),
                    const SizedBox(width: CockpitSpacing.xxl),
                    Expanded(flex: 10, child: _Rise(index: 2, child: _recordOn())),
                  ],
                ),
              ),
            ),
            _footer(),
          ],
        ),
      );
  }
}

/// Rises into place a moment after the one before it.
class _Rise extends StatelessWidget {
  const _Rise({required this.index, required this.child});
  final int index;
  final Widget child;

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: Duration(milliseconds: 700 + 110 * index),
        curve: Interval(index * 0.1, 1, curve: Curves.easeOutCubic),
        builder: (_, t, child) => Opacity(
          opacity: t,
          child: Transform.translate(offset: Offset(0, (1 - t) * 16), child: child),
        ),
        child: child,
      );
}

/// A notebook on the shelf: its spine in its colour; the picked one stands
/// up, ringed, with a check. [color] null: the "New" one, dashed.
class _Spine extends StatefulWidget {
  const _Spine({required this.name, required this.color, required this.selected, required this.onTap});
  final String name;
  final Color? color;
  final bool selected;
  final VoidCallback onTap;

  @override
  State<_Spine> createState() => _SpineState();
}

class _SpineState extends State<_Spine> {
  bool _hover = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final c = widget.color;
    final up = widget.selected ? -8.0 : (_hover ? -4.0 : 0.0);
    return Semantics(
      button: true,
      selected: widget.selected,
      label: c == null ? 'New notebook' : widget.name,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hover = true),
        onExit: (_) => setState(() => _hover = false),
        child: GestureDetector(
          onTap: widget.onTap,
          child: SizedBox(
            width: 76,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                AnimatedContainer(
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOutBack,
                  transform: Matrix4.translationValues(0, up, 0),
                  width: 44,
                  height: 64,
                  alignment: Alignment.bottomCenter,
                  padding: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: c,
                    gradient: c == null
                        ? null
                        : LinearGradient(colors: [Color.lerp(c, Colors.black, 0.25)!, c, c], stops: const [0, 0.22, 1]),
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(4), right: Radius.circular(9)),
                    border: c == null
                        ? Border.all(color: scheme.outline)
                        : widget.selected
                            ? Border.all(color: Colors.white.withValues(alpha: 0.85), width: 2)
                            : null,
                    boxShadow: [
                      if (c != null)
                        BoxShadow(
                          color: (widget.selected ? c : Colors.black).withValues(alpha: widget.selected ? 0.5 : 0.25),
                          blurRadius: widget.selected ? 18 : 8,
                          offset: const Offset(0, 6),
                        ),
                    ],
                  ),
                  child: c == null
                      ? Center(child: Icon(Icons.add_rounded, color: scheme.onSurfaceVariant))
                      : AnimatedOpacity(
                          opacity: widget.selected ? 1 : 0,
                          duration: const Duration(milliseconds: 300),
                          child: const Icon(Icons.check_rounded, size: 18, color: Colors.white),
                        ),
                ),
                const SizedBox(height: 6),
                Text(widget.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: widget.selected ? scheme.onSurface : scheme.onSurfaceVariant,
                      fontWeight: widget.selected ? FontWeight.w700 : FontWeight.w500,
                    )),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Where the lecture records: a card that fills with its colour when picked.
class _PickCard extends StatelessWidget {
  const _PickCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tint,
    required this.selected,
    required this.onTap,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final Color tint;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Semantics(
      button: true,
      selected: selected,
      label: title,
      excludeSemantics: true,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 450),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          color: selected ? Color.alphaBlend(tint.withValues(alpha: 0.14), scheme.surfaceContainerLow) : scheme.surfaceContainerHigh,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: selected ? tint : Colors.transparent, width: 1.5),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              HapticFeedback.selectionClick();
              onTap();
            },
            child: Padding(
              padding: const EdgeInsets.all(CockpitSpacing.md),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 450),
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: selected ? tint : scheme.surfaceContainerHighest,
                    ),
                    child: Icon(icon, size: 20, color: selected ? Colors.white : scheme.onSurfaceVariant),
                  ),
                  const SizedBox(width: CockpitSpacing.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                        Text(subtitle, style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
                      ],
                    ),
                  ),
                  AnimatedScale(
                    scale: selected ? 1 : 0,
                    duration: const Duration(milliseconds: 400),
                    curve: Curves.easeOutBack,
                    child: Icon(Icons.check_circle_rounded, color: tint, size: 20),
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

/// A rounded box with a dashed edge: a place to put files.
class _DashedBox extends StatelessWidget {
  const _DashedBox({required this.color, required this.child});
  final Color color;
  final Widget child;

  @override
  Widget build(BuildContext context) => CustomPaint(painter: _Dashes(color), child: child);
}

class _Dashes extends CustomPainter {
  const _Dashes(this.color);
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius((Offset.zero & size).deflate(0.75), const Radius.circular(16)));
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (var d = 0.0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, d + 5), paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _Dashes old) => old.color != color;
}
