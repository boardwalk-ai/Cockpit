import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:image_picker/image_picker.dart';

import 'api.dart';
import 'draft_store.dart';
import 'host.dart';
import 'library/essay_session.dart';
import 'library/library_api.dart';
import 'models.dart';
import 'outlines_page.dart';
import 'theme.dart';
import 'widgets.dart';

/// The web's greetings, so both say hello the same way.
const guidedGreetings = [
  'What are we writing today',
  "What's the assignment",
  "Let's craft something great",
  'Ready when you are',
  'Tell me about your essay',
  'What would you like to write',
  'Hey, what are we working on',
  'Drop your instructions below',
];

const maxGuidedFiles = 3;
const _maxFileBytes = 10 * 1024 * 1024;
const _fileTypes = ['pdf', 'docx', 'txt', 'md', 'jpg', 'jpeg', 'png', 'webp'];

/// Guided Generation's first page (phone): a greeting and the assignment
/// box, ChatGPT style. Hein reads what's sent; an essay in progress comes
/// back with Continue. The menu button opens the app's sidebar.
class GuidedStartPage extends ConsumerStatefulWidget {
  const GuidedStartPage({super.key, this.random, this.resume = false});

  /// Opened from the Library: go straight on with the saved essay.
  final bool resume;

  /// Picks the greeting; fixed in tests.
  final math.Random? random;

  @override
  ConsumerState<GuidedStartPage> createState() => _GuidedStartPageState();
}

class _GuidedStartPageState extends ConsumerState<GuidedStartPage> {
  final _text = TextEditingController();
  final _focus = FocusNode();
  late final String _greeting = guidedGreetings[(widget.random ?? math.Random()).nextInt(guidedGreetings.length)];

  final _files = <GuidedFile>[];
  GuidedFile? _rubricFile;
  List<Criterion> _rubric = const [];
  bool _rubricBusy = false;
  bool _imperfect = false;

  /// What was sent to Hein, once it is.
  GuidedDraft? _sent;
  bool _reading = false;

  /// An essay from before, offered by Continue.
  GuidedDraft? _saved;

  @override
  void initState() {
    super.initState();
    _text.addListener(() => setState(() => _notice = null));
    _session = ref.read(essaySessionProvider)..addListener(_onLock);
    ref.read(draftStoreProvider).load().then((d) {
      if (mounted && d?.analysis != null) setState(() => _saved = d);
      final id = d?.documentId;
      if (mounted && id != null) _session.hold(id);
      if (mounted && widget.resume && d != null) _continue();
    });
  }

  late final EssaySession _session;
  bool _lostShown = false;

  /// Another device took the essay over: say so and go back to the Library.
  void _onLock() {
    if (!mounted || !_session.lost || _lostShown) return;
    _lostShown = true;
    HapticFeedback.heavyImpact();
    showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.lock_outline_rounded),
        title: const Text('Editing moved to another device'),
        content: Text('${_session.lostMessage ?? 'This essay is being edited somewhere else.'} Your work up to now is saved in the Library.'),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              Navigator.of(context).popUntil((r) => r.isFirst);
              GoRouter.maybeOf(context)?.go(libraryPath);
            },
            child: const Text('Back to Library'),
          ),
        ],
      ),
    ).whenComplete(() => _lostShown = false);
  }

  @override
  void dispose() {
    _session.removeListener(_onLock);
    _session.release();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// A note above the box (a snackbar would cover the send button).
  String? _notice;

  void _say(String message) {
    HapticFeedback.lightImpact();
    setState(() => _notice = message);
  }

  // ── Files ──────────────────────────────────────────────────────────────

  Future<GuidedFile?> _pick({required bool rubric}) async {
    final how = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
              child: Text(rubric ? 'Add the rubric' : 'Add your assignment', style: Theme.of(context).textTheme.titleMedium),
            ),
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined),
              title: const Text('Take a photo'),
              onTap: () => Navigator.pop(context, 'camera'),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('Choose a photo'),
              onTap: () => Navigator.pop(context, 'gallery'),
            ),
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: const Text('Choose a file'),
              subtitle: const Text('PDF, Word or text'),
              onTap: () => Navigator.pop(context, 'file'),
            ),
          ],
        ),
      ),
    );
    if (how == null) return null;
    try {
      if (how == 'file') {
        final r = await FilePicker.platform.pickFiles(type: FileType.custom, allowedExtensions: _fileTypes, withData: true);
        final f = r?.files.singleOrNull;
        final bytes = f?.bytes;
        if (f == null || bytes == null) return null;
        if (bytes.length > _maxFileBytes) {
          _say('${f.name} is over 10 MB. Try a smaller file.');
          return null;
        }
        return GuidedFile(name: f.name, mime: GuidedFile.mimeOf(f.name), bytes: bytes);
      }
      final shot = await ImagePicker().pickImage(
        source: how == 'camera' ? ImageSource.camera : ImageSource.gallery,
        maxWidth: 2000,
        maxHeight: 2000,
        imageQuality: 85,
      );
      if (shot == null) return null;
      final bytes = await shot.readAsBytes();
      final type = shot.mimeType;
      return GuidedFile(
        name: shot.name,
        mime: type != null && type.startsWith('image/') ? type : GuidedFile.mimeOf(shot.name),
        bytes: bytes,
      );
    } on PlatformException {
      _say("Octopilot can't open that. Check its permissions in Settings.");
      return null;
    }
  }

  Future<void> _attach() async {
    setState(() => _notice = null);
    if (_files.length >= maxGuidedFiles) {
      _say('You can attach up to $maxGuidedFiles files.');
      return;
    }
    final f = await _pick(rubric: false);
    if (f != null && mounted) setState(() => _files.add(f));
  }

  Future<void> _addRubric() async {
    if (_rubricBusy) return;
    setState(() => _notice = null);
    final f = await _pick(rubric: true);
    if (f == null || !mounted) return;
    setState(() {
      _rubricFile = f;
      _rubric = const [];
      _rubricBusy = true;
    });
    try {
      final criteria = await ref.read(guidedApiProvider).rubric(f);
      if (!mounted || _rubricFile != f) return;
      setState(() => _rubric = criteria);
    } on GuidedApiException catch (e) {
      if (!mounted || _rubricFile != f) return;
      setState(() => _rubricFile = null);
      _say(e.message);
    } finally {
      // A rubric swapped in meanwhile keeps its own spinner.
      if (mounted && (_rubricFile == f || _rubricFile == null)) setState(() => _rubricBusy = false);
    }
  }

  void _toggleImperfect(GuidedAccount? account) {
    if (account?.isPro != true) {
      _say('Imperfect mode comes with Pro.');
      return;
    }
    HapticFeedback.selectionClick();
    setState(() => _imperfect = !_imperfect);
  }

  // ── Sending ────────────────────────────────────────────────────────────

  Future<void> _send() async {
    if (_reading) return;
    final text = _text.text.trim();
    if (text.isEmpty && _files.isEmpty) {
      _say('Add your assignment, or attach it.');
      return;
    }
    if (_rubricBusy) {
      _say('Hold on, the rubric is still being read.');
      return;
    }
    final files = List.of(_files);
    final draft = GuidedDraft(
      instructions: text,
      fileNames: [for (final f in files) f.name],
      rubricName: _rubricFile?.name,
      rubric: _rubric,
      imperfect: _imperfect,
      updatedAt: DateTime.now(),
    );
    _focus.unfocus();
    setState(() {
      _notice = null;
      _sent = draft;
      _reading = true;
    });
    try {
      final analysis = await ref.read(guidedApiProvider).analyze(instructions: text, files: files);
      final done = GuidedDraft(
        instructions: draft.instructions,
        fileNames: draft.fileNames,
        rubricName: draft.rubricName,
        rubric: draft.rubric,
        imperfect: draft.imperfect,
        analysis: analysis,
        documentId: newDocumentId(),
        updatedAt: DateTime.now(),
      );
      await ref.read(draftStoreProvider).save(done);
      if (!mounted) return;
      setState(() {
        _sent = done;
        _reading = false;
        _saved = null;
      });
    } on GuidedApiException catch (e) {
      if (!mounted) return;
      // Back to the box, everything still in it.
      setState(() {
        _sent = null;
        _reading = false;
      });
      _say(e.message);
    }
  }

  /// An essay from before picks up where it was: its outline, or Hein's
  /// reading of it.
  void _continue() {
    final saved = _saved;
    if (saved == null) return;
    HapticFeedback.selectionClick();
    setState(() => _sent = saved);
    if (saved.step != GuidedStep.instructions) _toOutlines(resume: true);
  }

  Future<void> _toOutlines({bool resume = false}) async {
    await Navigator.of(context).push(
      PageRouteBuilder<void>(
        transitionDuration: const Duration(milliseconds: 420),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => GuidedOutlinesPage(resume: resume),
        transitionsBuilder: (_, a, _, child) {
          final t = CurvedAnimation(parent: a, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
          return FadeTransition(
            opacity: t,
            child: SlideTransition(position: Tween(begin: const Offset(.06, 0), end: Offset.zero).animate(t), child: child),
          );
        },
      ),
    );
    // Back here: the essay as it now stands.
    final d = await ref.read(draftStoreProvider).load();
    if (mounted && d != null && _sent != null) setState(() => _sent = d);
  }

  Future<void> _startOver() async {
    await _session.release();
    await ref.read(draftStoreProvider).clear();
    if (!mounted) return;
    setState(() {
      _sent = null;
      _saved = null;
      _text.clear();
      _files.clear();
      _rubricFile = null;
      _rubric = const [];
      _imperfect = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final host = ref.watch(guidedHostProvider);
    return Theme(
      data: ggTheme(Theme.of(context).brightness),
      child: Builder(builder: (context) {
        final scheme = Theme.of(context).colorScheme;
        final sent = _sent;
        return ValueListenableBuilder<GuidedAccount?>(
          valueListenable: host.account,
          builder: (context, account, _) => Scaffold(
            backgroundColor: scheme.surface,
            drawer: host.menu?.call(context),
            body: SafeArea(
              child: Column(
                children: [
                  GgTopBar(account: account, hasMenu: host.menu != null),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: ggMotion(context, const Duration(milliseconds: 380)),
                      switchInCurve: Curves.easeOutCubic,
                      transitionBuilder: (child, a) => FadeTransition(
                        opacity: a,
                        child: SlideTransition(
                          position: Tween(begin: const Offset(0, .03), end: Offset.zero).animate(a),
                          child: child,
                        ),
                      ),
                      child: sent == null
                          ? _Welcome(
                              key: const ValueKey('welcome'),
                              greeting: _greeting,
                              name: account?.firstName,
                              saved: _saved,
                              onContinue: _continue,
                            )
                          : _Reading(key: const ValueKey('reading'), draft: sent, reading: _reading),
                    ),
                  ),
                  AnimatedSize(
                    duration: ggSizeMotion(context, const Duration(milliseconds: 300)),
                    curve: Curves.easeOutCubic,
                    child: sent?.analysis != null
                        ? Padding(
                            padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                            child: Row(
                              children: [
                                GgPill(icon: Icons.restart_alt_rounded, label: 'Start over', tonal: true, onTap: _startOver),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: SizedBox(
                                    height: 52,
                                    child: FilledButton.icon(
                                      style: FilledButton.styleFrom(
                                        backgroundColor: GgTokens.red,
                                        foregroundColor: Colors.white,
                                        shape: const StadiumBorder(),
                                      ),
                                      onPressed: _toOutlines,
                                      icon: const Icon(Icons.account_tree_outlined),
                                      label: const Text('Make the outline'),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          )
                        : sent != null
                            ? const SizedBox(width: double.infinity)
                            : _InputCard(
                                text: _text,
                                focus: _focus,
                                files: _files,
                                onRemoveFile: (f) => setState(() => _files.remove(f)),
                                onAttach: _attach,
                                rubricLabel: _rubricBusy
                                    ? 'Reading rubric…'
                                    : _rubricFile == null
                                        ? 'Rubric'
                                        : 'Rubric · ${_rubric.length}',
                                rubricOn: _rubricFile != null,
                                rubricBusy: _rubricBusy,
                                onRubric: _addRubric,
                                onRemoveRubric: () => setState(() {
                                  _rubricFile = null;
                                  _rubric = const [];
                                  _rubricBusy = false;
                                }),
                                imperfect: _imperfect,
                                isPro: account?.isPro == true,
                                onImperfect: () => _toggleImperfect(account),
                                onSend: _send,
                                notice: _notice,
                              ),
                  ),
                ],
              ),
            ),
          ),
        );
      }),
    );
  }
}


class _Welcome extends StatelessWidget {
  const _Welcome({super.key, required this.greeting, required this.name, required this.saved, required this.onContinue});
  final String greeting;
  final String? name;
  final GuidedDraft? saved;
  final VoidCallback onContinue;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final style = theme.textTheme.headlineSmall;
    return LayoutBuilder(
      builder: (context, box) => SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: box.maxHeight),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
                child: Icon(Icons.edit_note_rounded, size: 28, color: scheme.onPrimaryContainer),
              ),
              const SizedBox(height: 18),
              Text.rich(
                TextSpan(children: [
                  TextSpan(text: greeting),
                  if (name != null && name!.isNotEmpty) ...[
                    const TextSpan(text: ', '),
                    TextSpan(text: name, style: const TextStyle(color: GgTokens.red)),
                  ],
                  const TextSpan(text: '?'),
                ]),
                textAlign: TextAlign.center,
                style: style,
              ),
              AnimatedSwitcher(
                duration: ggMotion(context, const Duration(milliseconds: 300)),
                child: saved == null
                    ? const SizedBox(height: 0)
                    : Padding(
                        padding: const EdgeInsets.only(top: 20),
                        child: GgPill(
                          icon: Icons.history_rounded,
                          label: 'Continue · ${saved!.title}',
                          trailing: Icons.chevron_right_rounded,
                          onTap: onContinue,
                          tonal: true,
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// What was sent, and Hein's reading of it.
class _Reading extends StatelessWidget {
  const _Reading({super.key, required this.draft, required this.reading});
  final GuidedDraft draft;
  final bool reading;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final analysis = draft.analysis;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      children: [
        // The student's message.
        Align(
          alignment: Alignment.centerRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 320),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (draft.fileNames.isNotEmpty || draft.rubricName != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Wrap(
                      alignment: WrapAlignment.end,
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final n in draft.fileNames) GgFileChip(name: n),
                        if (draft.rubricName != null) GgFileChip(name: draft.rubricName!, rubric: true),
                      ],
                    ),
                  ),
                if (draft.instructions.isNotEmpty)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(24)),
                    child: Text(
                      draft.instructions,
                      maxLines: 8,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        // Hein.
        Row(
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(color: scheme.primaryContainer, shape: BoxShape.circle),
              child: Icon(Icons.auto_awesome_rounded, size: 16, color: scheme.onPrimaryContainer),
            ),
            const SizedBox(width: 10),
            Text('Hein', style: theme.textTheme.titleSmall),
            if (reading) ...[
              const SizedBox(width: 10),
              Text('Reading your assignment…', style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant)),
            ],
          ],
        ),
        const SizedBox(height: 10),
        AnimatedSwitcher(
          duration: ggMotion(context, const Duration(milliseconds: 420)),
          child: analysis == null
              ? ClipRRect(
                  key: const ValueKey('wait'),
                  borderRadius: BorderRadius.circular(99),
                  child: LinearProgressIndicator(minHeight: 4, color: GgTokens.red, backgroundColor: scheme.surfaceContainerHigh),
                )
              : GgAnalysisCard(key: const ValueKey('done'), draft: draft, analysis: analysis),
        ),
      ],
    );
  }
}

class _InputCard extends StatelessWidget {
  const _InputCard({
    required this.text,
    required this.focus,
    required this.files,
    required this.onRemoveFile,
    required this.onAttach,
    required this.rubricLabel,
    required this.rubricOn,
    required this.rubricBusy,
    required this.onRubric,
    required this.onRemoveRubric,
    required this.imperfect,
    required this.isPro,
    required this.onImperfect,
    required this.onSend,
    this.notice,
  });

  final String? notice;
  final TextEditingController text;
  final FocusNode focus;
  final List<GuidedFile> files;
  final ValueChanged<GuidedFile> onRemoveFile;
  final VoidCallback onAttach;
  final String rubricLabel;
  final bool rubricOn, rubricBusy;
  final VoidCallback onRubric, onRemoveRubric;
  final bool imperfect, isPro;
  final VoidCallback onImperfect;
  final VoidCallback onSend;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final ready = text.text.trim().isNotEmpty || files.isNotEmpty;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 10),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          AnimatedSize(
            duration: ggSizeMotion(context, const Duration(milliseconds: 220)),
            curve: Curves.easeOutCubic,
            child: notice == null
                ? const SizedBox(width: double.infinity)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
                    child: Semantics(
                      liveRegion: true,
                      child: Row(
                        children: [
                          Icon(Icons.info_outline_rounded, size: 18, color: scheme.error),
                          const SizedBox(width: 8),
                          Expanded(child: Text(notice!, style: theme.textTheme.bodyMedium?.copyWith(color: scheme.error))),
                        ],
                      ),
                    ),
                  ),
          ),
          Container(
            padding: const EdgeInsets.fromLTRB(10, 12, 10, 10),
            decoration: BoxDecoration(color: scheme.surfaceContainerHigh, borderRadius: BorderRadius.circular(28)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (files.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [for (final f in files) GgFileChip(name: f.name, onRemove: () => onRemoveFile(f))],
                    ),
                  ),
                TextField(
                  controller: text,
                  focusNode: focus,
                  minLines: 2,
                  maxLines: 7,
                  textCapitalization: TextCapitalization.sentences,
                  style: theme.textTheme.bodyLarge,
                  decoration: InputDecoration(
                    isCollapsed: true,
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 8),
                    hintText: 'Paste your assignment, essay topic, or anything you need help writing',
                    hintMaxLines: 2,
                    hintStyle: theme.textTheme.bodyLarge?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    GgCircle(
                      icon: Icons.add_rounded,
                      tooltip: 'Attach a file or photo',
                      background: scheme.surfaceContainerLowest,
                      foreground: scheme.onSurface,
                      onTap: onAttach,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            GgPill(
                              icon: Icons.checklist_rounded,
                              label: rubricLabel,
                              selected: rubricOn,
                              busy: rubricBusy,
                              onTap: rubricOn ? onRemoveRubric : onRubric,
                              trailing: rubricOn && !rubricBusy ? Icons.close_rounded : null,
                              semantics: rubricOn ? 'Remove the rubric' : 'Add a rubric',
                            ),
                            const SizedBox(width: 6),
                            GgPill(
                              icon: Icons.gesture_rounded,
                              label: 'Imperfect',
                              selected: imperfect,
                              badge: isPro ? null : 'Pro',
                              onTap: onImperfect,
                              semantics: imperfect ? 'Imperfect mode on' : 'Imperfect mode off',
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    GgCircle(
                      icon: Icons.arrow_upward_rounded,
                      tooltip: 'Analyze',
                      size: 44,
                      background: ready ? GgTokens.red : scheme.surfaceContainerHighest,
                      foreground: ready ? Colors.white : scheme.onSurfaceVariant,
                      onTap: onSend,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Up to $maxGuidedFiles files: documents or photos of the assignment',
            style: theme.textTheme.labelSmall?.copyWith(color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

