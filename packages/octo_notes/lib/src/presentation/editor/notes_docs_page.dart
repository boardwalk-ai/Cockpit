import 'package:cockpit_module/cockpit_module.dart' show HostMenuButton;
import 'package:cockpit_ui/cockpit_ui.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../application/session_providers.dart';
import '../../data/api/notes_api_client.dart';
import '../widgets/octo_widgets.dart';

/// Reading column from DESIGN.md.
const _reading = 760.0;

/// Your notes: the notes you edit, newest first; a new note; and opening a
/// `.notes` file someone saved or sent.
class NotesDocsPage extends ConsumerStatefulWidget {
  const NotesDocsPage({super.key});

  @override
  ConsumerState<NotesDocsPage> createState() => _NotesDocsPageState();
}

class _NotesDocsPageState extends ConsumerState<NotesDocsPage> {
  List<Map<String, dynamic>>? _notes;
  String? _error;
  var _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = ref.read(octoNotesApiProvider);
    if (api == null) {
      setState(() => _error = 'Sign in to see your notes.');
      return;
    }
    try {
      final n = await api.notesDocs();
      if (mounted) setState(() => _notes = n);
    } on Object {
      if (mounted) setState(() => _error = "Couldn't load your notes. Check your connection and try again.");
    }
  }

  Future<void> _open(String id) async {
    HapticFeedback.selectionClick();
    await context.push('/notes/doc?id=$id');
    if (mounted) _load();
  }

  Future<void> _new() async {
    final api = ref.read(octoNotesApiProvider);
    if (api == null || _busy) return;
    setState(() => _busy = true);
    try {
      final d = await api.createNotesDoc(title: 'Untitled note');
      if (mounted) await _open(d.id);
    } on NotesApiException catch (e) {
      _say(e.message);
    } on Object {
      _say("Couldn't make a note. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import() async {
    final api = ref.read(octoNotesApiProvider);
    if (api == null || _busy) return;
    final picked = await FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    final f = picked?.files.singleOrNull;
    if (f == null || f.bytes == null) return;
    if (!f.name.toLowerCase().endsWith('.notes')) {
      _say('Only Notes files (.notes) open here.');
      return;
    }
    setState(() => _busy = true);
    try {
      final d = await api.importNotesFile(f.bytes!, f.name);
      HapticFeedback.mediumImpact();
      if (mounted) await _open(d.id);
    } on NotesApiException catch (e) {
      _say(e.message);
    } on Object {
      _say("Couldn't open that file. Try again.");
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _say(String m) => ScaffoldMessenger.maybeOf(context)
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final notes = _notes;
    return Scaffold(
      backgroundColor: scheme.surface,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: _reading),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(CockpitSpacing.xl, CockpitSpacing.sm, CockpitSpacing.xl, CockpitSpacing.lg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      IconButton(
                        tooltip: 'Back',
                        icon: const Icon(Icons.arrow_back_rounded),
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          context.canPop() ? context.pop() : context.go('/notes');
                        },
                      ),
                      const HostMenuButton(),
                      const SizedBox(width: CockpitSpacing.sm),
                      Expanded(child: Text('Your notes', style: theme.textTheme.headlineSmall)),
                      IconButton(
                        tooltip: 'Open a .notes file',
                        onPressed: _busy ? null : _import,
                        icon: const Icon(Icons.file_open_outlined),
                      ),
                    ],
                  ),
                  const SizedBox(height: CockpitSpacing.lg),
                  const Eyebrow('Notes you edit'),
                  const SizedBox(height: CockpitSpacing.lg),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 300),
                      child: _body(theme, scheme, notes),
                    ),
                  ),
                  const SizedBox(height: CockpitSpacing.lg),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton.icon(
                      onPressed: _busy ? null : _new,
                      icon: _busy
                          ? SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2, color: scheme.onPrimary),
                            )
                          : const Icon(Icons.edit_outlined),
                      label: const Text('New note'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(ThemeData theme, ColorScheme scheme, List<Map<String, dynamic>>? notes) {
    if (_error != null) {
      return Center(
        key: const ValueKey('e'),
        child: Text(_error!, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
      );
    }
    if (notes == null) {
      return const Center(key: ValueKey('l'), child: CircularProgressIndicator(strokeWidth: 2.5));
    }
    if (notes.isEmpty) {
      return Align(
        key: const ValueKey('none'),
        alignment: Alignment.topLeft,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Your first note', style: theme.textTheme.titleMedium),
            const SizedBox(height: CockpitSpacing.xs),
            Text(
              'Open a finalized lecture to edit its notes, or start a new one.',
              style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      );
    }
    return RefreshIndicator(
      key: const ValueKey('list'),
      onRefresh: _load,
      child: ListView.separated(
        itemCount: notes.length,
        separatorBuilder: (_, _) => const SizedBox(height: CockpitSpacing.xs),
        itemBuilder: (context, i) {
          final n = notes[i];
          final when = DateTime.tryParse(n['modifiedAt'] as String? ?? '')?.toLocal();
          final fromLecture = (n['source'] as Map?)?['finalNotesId'] != null;
          final muted = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
          return OctoHoverRow(
            onTap: () => _open(n['id'] as String),
            child: Row(
              children: [
                Icon(
                  fromLecture ? Icons.school_outlined : Icons.sticky_note_2_outlined,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: CockpitSpacing.lg),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        n['title'] as String? ?? 'Untitled note',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleSmall,
                      ),
                      if (when != null || fromLecture) ...[
                        const SizedBox(height: CockpitSpacing.xxs),
                        Text.rich(
                          TextSpan(children: [
                            if (when != null)
                              TextSpan(text: MaterialLocalizations.of(context).formatMediumDate(when), style: muted),
                            if (when != null && fromLecture) TextSpan(text: ' · ', style: muted),
                            if (fromLecture)
                              TextSpan(
                                text: 'Lecture',
                                style: theme.textTheme.bodySmall?.copyWith(color: scheme.primary),
                              ),
                          ]),
                        ),
                      ],
                    ],
                  ),
                ),
                Icon(Icons.chevron_right_rounded, color: scheme.onSurfaceVariant),
              ],
            ),
          );
        },
      ),
    );
  }
}
