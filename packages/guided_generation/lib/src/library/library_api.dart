import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import '../config_models.dart';
import '../generation_models.dart';
import '../host.dart';
import '../models.dart';
import '../widgets.dart' show guidedSteps;

/// Where the Library module lives.
const libraryPath = '/library';

const _lf = '\n';

/// A new document's id, picked by the app (the server upserts by it, so a
/// retried first save can't make two).
String newDocumentId() {
  final r = math.Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

/// What the other devices see as this one's name.
String deviceLabel() {
  if (kIsWeb) return 'the web';
  return switch (defaultTargetPlatform) {
    TargetPlatform.android => 'an Android phone',
    TargetPlatform.iOS => 'an iPhone',
    TargetPlatform.macOS => 'a Mac',
    TargetPlatform.windows => 'a Windows PC',
    _ => 'another device',
  };
}

/// Who holds an essay, and where.
@immutable
class EssayLock {
  const EssayLock({required this.mode, required this.device, required this.kind, required this.mine});

  factory EssayLock.fromJson(Map<String, dynamic> j) => EssayLock(
        mode: j['mode'] as String? ?? '',
        device: j['device'] as String? ?? '',
        kind: j['kind'] as String? ?? 'editor',
        mine: j['mine'] as bool? ?? false,
      );

  final String mode, device, kind;
  final bool mine;

  /// AI is still writing it: it can't be taken over.
  bool get worker => kind == 'worker';
}

/// One essay on the shelf.
@immutable
class LibraryEssay {
  const LibraryEssay({
    required this.id,
    required this.title,
    required this.mode,
    required this.status,
    required this.step,
    required this.citationStyle,
    required this.wordCount,
    required this.updatedAt,
    required this.snippet,
    this.lock,
  });

  factory LibraryEssay.fromJson(Map<String, dynamic> j) => LibraryEssay(
        id: j['id'] as String,
        title: j['title'] as String? ?? 'Untitled document',
        mode: j['mode'] as String? ?? 'dococt',
        status: j['status'] as String? ?? 'finished',
        step: j['step'] as String? ?? '',
        citationStyle: j['citationStyle'] as String? ?? 'none',
        wordCount: (j['wordCount'] as num?)?.toInt() ?? 0,
        updatedAt: DateTime.tryParse(j['updatedAt'] as String? ?? '')?.toLocal(),
        snippet: j['snippet'] as String? ?? '',
        lock: j['lock'] == null ? null : EssayLock.fromJson(j['lock'] as Map<String, dynamic>),
      );

  final String id, title, mode, status, step, citationStyle, snippet;
  final int wordCount;
  final DateTime? updatedAt;
  final EssayLock? lock;

  bool get finished => status == 'finished';

  /// Essays' agent is writing it (its server keeps it until the run ends).
  bool get aiWriting => (lock?.worker ?? false) || (mode == 'essays' && step == 'Writing…');

  /// The lock that counts: the server's, or Essays' run.
  EssayLock? get effectiveLock =>
      lock ?? (aiWriting ? EssayLock(mode: mode, device: '', kind: 'worker', mine: false) : null);

  /// Held somewhere else (not by this session).
  bool get lockedElsewhere => effectiveLock != null && !effectiveLock!.mine;

  /// "APA", "MLA" … from either way it's stored.
  String get style => switch (citationStyle.toLowerCase()) {
        'apa' => 'APA',
        'mla' => 'MLA',
        'chicago' => 'Chicago',
        'harvard' => 'Harvard',
        'ieee' => 'IEEE',
        _ => 'None',
      };

  /// Step 5 of 9 → .55; 1 when finished.
  double get progress {
    if (finished) return 1;
    final m = RegExp(r'Step (\d+) of (\d+)').firstMatch(step);
    if (m == null) return 0;
    return int.parse(m[1]!) / int.parse(m[2]!);
  }
}

/// A refusal because someone else holds the essay.
class EssayLockedException implements Exception {
  const EssayLockedException(this.message, [this.lock]);
  final String message;
  final EssayLock? lock;

  @override
  String toString() => message;
}

class LibraryException implements Exception {
  const LibraryException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// The Essay Library on octopilot-rs: the shelf, the documents, the lock.
class LibraryApi {
  LibraryApi({required this.base, required this.idToken, http.Client? client}) : _client = client ?? http.Client();

  final String base;
  final Future<String?> Function() idToken;
  final http.Client _client;

  Uri _u(String path, [Map<String, String>? q]) => Uri.parse('${base.replaceAll(RegExp(r'/$'), '')}$path').replace(queryParameters: q);

  Future<Map<String, dynamic>> _send(String method, Uri uri, [Object? body]) async {
    if (base.trim().isEmpty) throw const LibraryException("The Library isn't available in this version of the app.");
    final token = await idToken();
    if (token == null || token.isEmpty) throw const LibraryException('Sign in to see your essays.');
    final req = http.Request(method, uri)..headers.addAll({'Authorization': 'Bearer $token', 'Content-Type': 'application/json'});
    if (body != null) req.body = jsonEncode(body);
    final http.Response r;
    try {
      r = await http.Response.fromStream(await _client.send(req).timeout(const Duration(seconds: 30)));
    } on Object {
      throw const LibraryException("Couldn't reach your Library. Check your connection.");
    }
    Map<String, dynamic>? j;
    try {
      j = jsonDecode(r.body) as Map<String, dynamic>;
    } on Object {
      j = null;
    }
    if (r.statusCode == 423) {
      final lock = j?['lock'];
      throw EssayLockedException(j?['error'] as String? ?? 'This essay is being edited somewhere else.', lock is Map<String, dynamic> ? EssayLock.fromJson(lock) : null);
    }
    if (r.statusCode >= 400) {
      final said = j?['error'];
      throw LibraryException(r.statusCode < 500 && said is String ? said : "Your Library couldn't be reached just now.");
    }
    return j ?? const {};
  }

  Future<List<LibraryEssay>> list(String holder) async {
    final j = await _send('GET', _u('/v1/library', {'holder': holder}));
    return [for (final e in (j['essays'] as List? ?? const [])) LibraryEssay.fromJson(e as Map<String, dynamic>)];
  }

  /// One document: its library fields and its saved state.
  Future<({LibraryEssay essay, Map<String, dynamic> state})> get(String id) async {
    final j = await _send('GET', _u('/v1/essays/$id'));
    Map<String, dynamic> state;
    try {
      state = jsonDecode(j['content'] as String? ?? '{}') as Map<String, dynamic>;
    } on Object {
      state = const {};
    }
    return (
      essay: LibraryEssay.fromJson({...j, 'snippet': '', 'updatedAt': j['updatedAt']}),
      state: state,
    );
  }

  Future<void> save({
    required String id,
    required String title,
    required Map<String, dynamic> state,
    required int wordCount,
    required String citationStyle,
    required String mode,
    required String status,
    required String step,
    required String holder,
  }) =>
      _send('POST', _u('/v1/essays'), {
        'id': id,
        'title': title,
        'content': jsonEncode(state),
        'wordCount': wordCount,
        'citationStyle': citationStyle,
        'mode': mode,
        'status': status,
        'step': step,
        'holder': holder,
      });

  Future<EssayLock> lock(String id, {required String holder, required String mode, required String device, bool takeOver = false}) async {
    final j = await _send('POST', _u('/v1/essays/$id/lock'), {'holder': holder, 'mode': mode, 'device': device, 'takeOver': takeOver});
    return EssayLock.fromJson(j['lock'] as Map<String, dynamic>);
  }

  Future<void> unlock(String id, String holder) => _send('DELETE', _u('/v1/essays/$id/lock', {'holder': holder}));

  Future<void> delete(String id, String holder) => _send('DELETE', _u('/v1/essays/$id', {'holder': holder}));
}

final libraryApiProvider = Provider<LibraryApi>((ref) {
  final host = ref.watch(guidedHostProvider);
  return LibraryApi(base: host.apiBase, idToken: host.idToken);
}, dependencies: [guidedHostProvider]);

// ── Guided drafts on the shelf ───────────────────────────────────────────

/// Where a draft is, as the shelf shows it.
({String status, String step}) draftProgress(GuidedDraft d) {
  if (d.step.index >= GuidedStep.export.index && d.essay != null) return (status: 'finished', step: '');
  final n = d.step.index + 1;
  return (status: 'in_progress', step: 'Step $n of ${guidedSteps.length} · ${guidedSteps[d.step.index]}');
}

/// The document a Guided draft saves as: the draft itself, plus the plain
/// body (the shelf's preview) and the title page, so any tool can read it.
///
/// Besides the whole draft (what Guided reopens), it carries the same keys
/// Doc Oct saves (style, title page fields, body and delta, sources, the
/// chosen outlines, the assignment analysis), so Doc Oct and any other tool
/// find them where they look; and `progress`, a plain checklist of what is
/// done and what is left, for a tool or an agent that picks the essay up.
Map<String, dynamic> guidedState(GuidedDraft d) {
  final f = d.format ?? const GuidedFormat();
  final c = d.config ?? const GuidedConfig();
  final style = d.document?.style ?? c.citationStyle;
  final text = d.essay?.essay ?? '';
  final lines = [for (final l in text.split('\n')) if (l.trim().isNotEmpty) l.trim()];
  final chosen = d.chosen;
  final used = sourcesForWriting(c);
  final p = draftProgress(d);
  final at = d.step.index;
  final finished = p.status == 'finished';
  return {
    'v': 1,
    'kind': 'guided',
    'draft': d.toJson(),
    // ── Doc Oct's keys ──
    'style': switch (style) {
      'MLA' => 'mla',
      'Chicago' => 'chicago',
      'Harvard' => 'harvard',
      'IEEE' => 'ieee',
      _ => 'apa',
    },
    'docTitle': draftTitle(d),
    'title': draftTitle(d),
    'fields': {
      'studentName': f.studentName,
      'institutionName': f.institutionName,
      'courseName': f.subjectCode.trim().isEmpty ? f.courseInfo : '${f.courseInfo} (${f.subjectCode.trim()})',
      'instructorName': f.instructorName,
      'date': _titleDate(f.essayDate),
    },
    'body': text.isEmpty ? d.instructions : lines.join('\n'),
    if (d.document != null) 'delta': d.document!.delta else if (lines.isNotEmpty) 'delta': [{'insert': '${lines.join('\n')}\n'}],
    'bibliography': d.essay?.bibliography ?? '',
    'onboardingTopic': d.instructions,
    'analyzedTopic': d.analysis?.essayTopic ?? '',
    'assignmentAnalysis': d.analysis?.toJson(),
    'outlines': [
      for (final o in chosen) {'type': o.type, 'title': o.title, 'description': o.description, 'bullets': o.bullets},
    ],
    'sources': [
      for (final s in used)
        {
          'url': s.url,
          'title': s.title ?? '',
          'author': s.author,
          'publishedYear': s.publishedYear,
          'publisher': s.publisher,
          'fullContent': s.fullContent,
        },
    ],
    // ── What's done, what's left ──
    'progress': {
      'tool': 'guided',
      'status': p.status,
      'step': finished ? 'Finished' : p.step,
      'done': [for (var i = 0; i < guidedSteps.length; i++) if (finished || i < at) guidedSteps[i]],
      'todo': [for (var i = 0; i < guidedSteps.length; i++) if (!finished && i >= at) guidedSteps[i]],
      'hasEssay': text.trim().isNotEmpty,
      'humanized': d.essay?.humanized ?? false,
      'edited': d.document != null,
      'rubricGraded': d.grade != null,
      'outlines': chosen.length,
      'sources': used.length,
      'citationStyle': style,
    },
  };
}

/// "November 22 2026" as a title page writes it.
String _titleDate(String essayDate) {
  final parts = essayDate.trim().split(RegExp(r'\s+'));
  return parts.length < 3 ? essayDate.trim() : '${parts[0]} ${parts[1]}, ${parts[2]}';
}

String draftTitle(GuidedDraft d) {
  final t = d.format?.finalEssayTitle.trim() ?? '';
  return t.isNotEmpty ? t : d.title;
}

/// A shelf document as a Guided draft. A Guided one comes back as it was
/// (with Doc Oct's edits on top when Doc Oct saved it last); a Doc Oct one
/// becomes a written essay at the Editor step, keeping its analysis,
/// outlines and sources.
GuidedDraft draftFromDocument(String id, LibraryEssay e, Map<String, dynamic> state) {
  final fromDocOct = _fromDocOct(id, e, state);
  if (state['draft'] is Map) {
    final d = GuidedDraft.fromJson(Map<String, dynamic>.from(state['draft'] as Map)).copyWith(documentId: id);
    // Guided writes v 1. Saved last by Doc Oct (v 2) or Essays (v 3): their
    // text, style and title page are the newer ones.
    if (state['v'] == 1 || d.essay == null) return d;
    final o = fromDocOct;
    return d.copyWith(
      essay: d.essay!.withText(o.essay!.essay),
      document: o.document ?? GuidedDocument.start(o.essay!.essay, o.config!.citationStyle),
      format: o.format,
      clearGrade: true,
    );
  }
  return fromDocOct;
}

GuidedDraft _fromDocOct(String id, LibraryEssay e, Map<String, dynamic> state) {
  final style = switch ((state['style'] as String? ?? e.citationStyle).toLowerCase()) {
    'mla' => 'MLA',
    'chicago' => 'Chicago',
    'harvard' => 'Harvard',
    'ieee' => 'IEEE',
    _ => 'APA',
  };
  final fields = Map<String, dynamic>.from(state['fields'] as Map? ?? const {});
  String f(String k) => (fields[k] as String? ?? '').trim();
  final body = (state['body'] as String? ?? '').split(_lf).where((l) => l.trim().isNotEmpty).join('$_lf$_lf');
  final sources = [
    for (final s in (state['sources'] as List? ?? const []))
      if (s is Map) GuidedSource({...Map<String, dynamic>.from(s), 'status': 'scraped'}),
  ];
  final title = (state['title'] as String? ?? '').trim().isNotEmpty ? (state['title'] as String).trim() : e.title;
  final delta = state['delta'];
  final analysis = state['assignmentAnalysis'];
  final bibliography = (state['bibliography'] as String? ?? '').trim().isNotEmpty
      ? state['bibliography'] as String
      : referenceEntries(style: style, writtenStyle: '', bibliography: '', sources: sources).join(_lf);
  return GuidedDraft(
    instructions: (state['onboardingTopic'] as String? ?? '').trim().isNotEmpty ? state['onboardingTopic'] as String : title,
    documentId: id,
    analysis: analysis is Map ? Analysis.fromJson(Map<String, dynamic>.from(analysis)) : null,
    outlines: [
      for (final (i, o) in (state['outlines'] as List? ?? const []).indexed)
        if (o is Map)
          OutlineCard.fromJson({...Map<String, dynamic>.from(o), 'id': 'o$i', 'selected': true}),
    ],
    step: GuidedStep.editor,
    config: GuidedConfig(citationStyle: style, sources: sources),
    format: GuidedFormat(
      finalEssayTitle: title,
      studentName: f('studentName'),
      institutionName: f('institutionName'),
      courseInfo: f('courseName'),
      instructorName: f('instructorName'),
      essayDate: f('date').replaceAll(',', ''),
    ),
    essay: GuidedEssay(essay: body, bibliography: bibliography, words: countWords(body)),
    document: delta is List
        ? GuidedDocument(style: style, citationsStyle: style, delta: [for (final op in delta) Map<String, dynamic>.from(op as Map)])
        : null,
    updatedAt: e.updatedAt ?? DateTime.now(),
  );
}
