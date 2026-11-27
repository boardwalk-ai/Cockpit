import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../config_models.dart';
import '../generation_models.dart';
import '../models.dart';
import '../widgets.dart' show guidedSteps;
import 'essay_session.dart';
import 'library_api.dart';

/// An Essays (GhostWriter) project, as its list gives it.
@immutable
class EssaysProject {
  const EssaysProject({required this.id, required this.title, required this.status, this.wordCount = 0, this.updatedAt, this.instruction = ''});

  factory EssaysProject.fromJson(Map<String, dynamic> j) => EssaysProject(
        id: j['id'].toString(),
        title: j['title']?.toString() ?? 'Untitled essay',
        status: j['status']?.toString() ?? 'idle',
        wordCount: (j['wordCount'] as num?)?.toInt() ?? 0,
        updatedAt: DateTime.tryParse(j['updatedAt']?.toString() ?? '')?.toLocal(),
        instruction: j['instruction']?.toString() ?? '',
      );

  final String id, title, instruction;

  /// idle | writing | ready
  final String status;
  final int wordCount;
  final DateTime? updatedAt;

  bool get writing => status == 'writing';
}

/// What the app gives the Library to reach Essays (GhostWriter has its own
/// server and database): its projects and documents, making one, opening one.
abstract class EssaysBridge {
  Future<List<EssaysProject>> projects();

  /// `{ rev, style, title, fields, body, delta, bibliography, sources }`
  Future<Map<String, dynamic>> document(String projectId);

  /// Makes (or refreshes) project [id] with [instruction] as its brief and
  /// [document] as its text.
  Future<void> seed(String id, {required String title, required String instruction, required Map<String, dynamic> document});

  /// Opens Essays on project [id].
  void open(BuildContext context, String id);
}

/// Null until the app provides it (then Essays shows on the shelf).
final essaysBridgeProvider = Provider<EssaysBridge?>((ref) => null, dependencies: const []);

/// What a Library row says about an Essays project.
({String status, String step}) essaysProgress(EssaysProject p, bool hasText) {
  if (p.writing) return (status: 'in_progress', step: 'Writing…');
  if (p.status == 'ready' || hasText) return (status: 'finished', step: '');
  return (status: 'in_progress', step: 'Brief');
}

/// An Essays document as a Library state: Doc Oct's keys (which Essays
/// shares), the project's brief, and the progress checklist. Keys another
/// tool left in [previous] (Guided's draft) are kept.
Map<String, dynamic> essaysState(EssaysProject p, Map<String, dynamic> doc, [Map<String, dynamic> previous = const {}]) {
  final body = (doc['body'] as String? ?? '').trim();
  final sources = [
    for (final s in (doc['sources'] as List? ?? const []))
      if (s is Map)
        {
          'url': s['url'] ?? '',
          'title': s['title'] ?? '',
          'author': s['author'],
          'publishedYear': s['publishedYear'] ?? s['year'],
          'publisher': s['publisher'],
          'fullContent': s['fullContent'] ?? s['content'] ?? '',
        },
  ];
  final progress = essaysProgress(p, body.isNotEmpty);
  return {
    ...previous,
    'v': 3,
    'kind': 'essays',
    'essaysProjectId': p.id,
    'style': (doc['style'] as String? ?? 'apa').toLowerCase(),
    'docTitle': (doc['title'] as String? ?? '').trim().isNotEmpty ? doc['title'] : p.title,
    'title': (doc['title'] as String? ?? '').trim().isNotEmpty ? doc['title'] : p.title,
    'fields': Map<String, dynamic>.from(doc['fields'] as Map? ?? const {}),
    'body': [for (final l in body.split('\n')) if (l.trim().isNotEmpty) l.trim()].join('\n'),
    if (doc['delta'] is List) 'delta': doc['delta'] else 'delta': null,
    'bibliography': doc['bibliography'] ?? '',
    'onboardingTopic': p.instruction.isNotEmpty ? p.instruction : (previous['onboardingTopic'] ?? ''),
    'sources': sources.isNotEmpty ? sources : (previous['sources'] ?? const []),
    'progress': {
      'tool': 'essays',
      'status': progress.status,
      'step': progress.status == 'finished' ? 'Finished' : progress.step,
      'done': [if (p.instruction.isNotEmpty) 'Brief', if (body.isNotEmpty) 'Draft', if ((doc['bibliography'] as String? ?? '').isNotEmpty) 'References'],
      'todo': [if (body.isEmpty) 'Draft', if (p.writing) 'AI is writing'],
      'hasEssay': body.isNotEmpty,
      'sources': sources.length,
      'citationStyle': (doc['style'] as String? ?? 'apa').toUpperCase(),
    },
  };
}

/// Brings changed Essays projects onto the shelf: a project newer than its
/// row (or with none) is read and saved. A row someone else holds is left.
/// Returns how many rows changed.
Future<int> syncEssays(LibraryApi api, EssaysBridge bridge, String holder, List<LibraryEssay> shelf, {String? only}) async {
  final rows = {for (final e in shelf) e.id: e};
  var changed = 0;
  for (final p in await bridge.projects()) {
    if (only != null && p.id != only) continue;
    final row = rows[p.id];
    final newer = row == null ||
        row.updatedAt == null ||
        (p.updatedAt != null && p.updatedAt!.isAfter(row.updatedAt!.add(const Duration(seconds: 2)))) ||
        (row.step == 'Writing…') != p.writing;
    if (!newer || (row != null && row.lockedElsewhere && !(row.effectiveLock?.worker ?? false))) continue;
    try {
      final doc = await bridge.document(p.id);
      final previous = row == null ? const <String, dynamic>{} : (await api.get(p.id)).state;
      final state = essaysState(p, doc, previous);
      final pr = essaysProgress(p, (state['body'] as String).isNotEmpty);
      await api.save(
        id: p.id,
        title: state['title'] as String,
        state: state,
        wordCount: p.wordCount > 0 ? p.wordCount : countWords(state['body'] as String),
        citationStyle: state['style'] as String,
        mode: 'essays',
        status: pr.status,
        step: pr.step,
        holder: holder,
      );
      changed++;
    } on Object {
      // Held elsewhere or unreachable: next time.
    }
  }
  return changed;
}

/// The brief Essays' agent starts from when an essay comes over from Guided
/// Generation or Doc Oct: where it stands, what's done and left, and what
/// was gathered (analysis, outline, sources, title page).
String essaysBrief(GuidedDraft d, {String from = 'Guided Generation'}) {
  final b = StringBuffer()
    ..writeln('Continue this essay. It was started in $from (Octopilot) and is already saved in this project.');
  final p = draftProgress(d);
  final at = d.step.index;
  final finished = p.status == 'finished';
  b
    ..writeln()
    ..writeln('Where it stands: ${finished ? 'Finished' : p.step}.')
    ..writeln('Done: ${[for (var i = 0; i < guidedSteps.length; i++) if (finished || i < at) guidedSteps[i]].join(', ')}.');
  final left = [for (var i = 0; i < guidedSteps.length; i++) if (!finished && i >= at) guidedSteps[i]];
  if (left.isNotEmpty) b.writeln('Left: ${left.join(', ')}.');
  b.writeln(d.essay == null || d.essay!.essay.trim().isEmpty ? 'The essay text is not written yet.' : 'The essay text is in the document; keep its citations and references.');
  if (d.instructions.trim().isNotEmpty) {
    b
      ..writeln()
      ..writeln('Assignment:')
      ..writeln(d.instructions.trim());
  }
  final a = d.analysis;
  if (a != null) {
    b
      ..writeln()
      ..writeln('Topic: ${a.essayTopic}. Type: ${a.essayType}. Scope: ${a.scope}. Structure: ${a.structure}.');
  }
  final c = d.config;
  if (c != null) {
    b
      ..writeln()
      ..writeln('Citation style: ${d.document?.style ?? c.citationStyle}. Length: about ${c.wordCount} words. Tone: ${c.tone}.');
    if (c.specifyKeywords && c.keywords.trim().isNotEmpty) b.writeln('Keywords to include: ${c.keywords.trim()}.');
  }
  final outline = d.chosen;
  if (outline.isNotEmpty) {
    b
      ..writeln()
      ..writeln('Outline:');
    for (final (i, o) in outline.indexed) {
      b.writeln('${i + 1}. ${o.type}: ${o.title}${o.description.trim().isEmpty ? '' : ' — ${o.description.trim()}'}');
    }
  }
  final sources = c == null ? const <GuidedSource>[] : sourcesForWriting(c);
  if (sources.isNotEmpty) {
    b
      ..writeln()
      ..writeln('Sources gathered:');
    for (final (i, s) in sources.indexed) {
      final who = [s.author, if (s.publishedYear != null) '(${s.publishedYear})'].whereType<String>().join(' ');
      b.writeln('${i + 1}. ${who.isEmpty ? '' : '$who '}${s.title ?? 'Untitled'}${s.url.startsWith('http') ? ' — ${s.url}' : ''}');
    }
  }
  return b.toString().trim();
}

/// The document Essays is seeded with: the essay's text, title page and
/// references, in Essays' own fields.
Map<String, dynamic> essaysDocument(GuidedDraft d) {
  final state = guidedState(d);
  final text = d.essay?.essay.trim() ?? '';
  return {
    'style': state['style'],
    'title': state['title'],
    'fields': {
      for (final e in (state['fields'] as Map).entries)
        if ((e.value as String).trim().isNotEmpty) e.key: e.value,
    },
    'body': text,
    if (text.isNotEmpty) 'delta': state['delta'],
    'bibliography': d.essay?.bibliography ?? '',
  };
}

/// Essays opened project [id] (null: none, or Essays closed). Its row is
/// brought up to date and held for this session, as Guided holds its own.
Future<void> essaysOpened(LibraryApi api, EssaySession session, EssaysBridge bridge, String? id) async {
  if (id == null) {
    await session.release();
    return;
  }
  try {
    final shelf = await api.list(session.holder);
    await syncEssays(api, bridge, session.holder, shelf, only: id);
  } on Object {
    // Offline: hold anyway; the heartbeat keeps trying.
  }
  await session.hold(id, mode: 'essays');
}

/// Around Essays: holds the open project's Library row for this session,
/// and if another device takes it over, says so and goes back to the Library.
class EssaysLibraryLink extends ConsumerStatefulWidget {
  const EssaysLibraryLink({super.key, required this.build});

  /// Essays' screen, given the handler for the open project.
  final Widget Function(void Function(String? projectId) onProject) build;

  @override
  ConsumerState<EssaysLibraryLink> createState() => _EssaysLibraryLinkState();
}

class _EssaysLibraryLinkState extends ConsumerState<EssaysLibraryLink> {
  late final EssaySession _session = ref.read(essaySessionProvider);
  late final LibraryApi _api = ref.read(libraryApiProvider);
  late final EssaysBridge? _bridge = ref.read(essaysBridgeProvider);
  bool _shown = false;

  @override
  void initState() {
    super.initState();
    _session.addListener(_check);
  }

  @override
  void dispose() {
    _session.removeListener(_check);
    super.dispose();
  }

  void _opened(String? id) {
    final bridge = _bridge;
    if (bridge == null) return;
    essaysOpened(_api, _session, bridge, id);
  }

  void _check() {
    if (!mounted || !_session.lost || _shown) return;
    _shown = true;
    HapticFeedback.heavyImpact();
    showDialog<void>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: false,
      builder: (dialogContext) => AlertDialog(
        icon: const Icon(Icons.lock_outline_rounded),
        title: const Text('Editing moved to another device'),
        content: Text('${_session.lostMessage ?? 'This essay is being edited somewhere else.'} Your work up to now is saved.'),
        actions: [
          FilledButton(
            onPressed: () {
              Navigator.of(dialogContext).pop();
              GoRouter.maybeOf(context)?.go(libraryPath);
            },
            child: const Text('Back to Library'),
          ),
        ],
      ),
    ).whenComplete(() => _shown = false);
  }

  @override
  Widget build(BuildContext context) => widget.build(_opened);
}
