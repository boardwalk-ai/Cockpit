import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;

import 'host.dart';
import 'config_models.dart';
import 'generation_models.dart';
import 'models.dart';

// Server-Sent Events: events end with a blank line.
const _crlf = '\r\n';
const _lf = '\n';
const _eventGap = '\n\n';

/// A failure in words for the student.
class GuidedApiException implements Exception {
  const GuidedApiException(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Guided Generation's API on octopilot-rs (shared with OctopilotWeb).
class GuidedApi {
  GuidedApi({required this.base, required this.idToken, http.Client? client}) : _client = client ?? http.Client();

  final String base;
  final Future<String?> Function() idToken;
  final http.Client _client;

  Future<Map<String, dynamic>> _post(
    String path,
    Map<String, dynamic> body, {
    String trouble = "Hein couldn't read that just now. Try again.",
    Duration timeout = const Duration(seconds: 120),
  }) async {
    if (base.trim().isEmpty) {
      throw const GuidedApiException("Guided Generation isn't available in this version of the app.");
    }
    final token = await idToken();
    if (token == null || token.isEmpty) {
      throw const GuidedApiException('Sign in to use Guided Generation.');
    }
    final http.Response r;
    try {
      r = await _client
          .post(
            Uri.parse('${base.replaceAll(RegExp(r'/$'), '')}$path'),
            headers: {'Content-Type': 'application/json', 'Authorization': 'Bearer $token'},
            body: jsonEncode(body),
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const GuidedApiException('That took too long. Try again.');
    } on Exception {
      throw const GuidedApiException("Couldn't reach Octopilot. Check your connection and try again.");
    }
    Map<String, dynamic>? json;
    try {
      json = jsonDecode(r.body) as Map<String, dynamic>;
    } on Object {
      json = null;
    }
    if (r.statusCode >= 400) {
      final said = json?['error'];
      // Our own messages are written for students; a gateway's aren't.
      if (r.statusCode < 500 && said is String && said.isNotEmpty) throw GuidedApiException(said);
      if (r.statusCode == 401) throw const GuidedApiException('Sign in again to continue.');
      throw GuidedApiException(trouble);
    }
    if (json == null) throw GuidedApiException(trouble);
    return json;
  }

  Future<Map<String, dynamic>> _get(String path, Map<String, String> query) async {
    if (base.trim().isEmpty) throw const GuidedApiException("Guided Generation isn't available in this version of the app.");
    final token = await idToken();
    if (token == null || token.isEmpty) throw const GuidedApiException('Sign in to use Guided Generation.');
    final http.Response r;
    try {
      r = await _client
          .get(Uri.parse('${base.replaceAll(RegExp(r'/$'), '')}$path').replace(queryParameters: query), headers: {'Authorization': 'Bearer $token'})
          .timeout(const Duration(seconds: 30));
    } on Object {
      throw const GuidedApiException("Couldn't reach Octopilot. Check your connection and try again.");
    }
    if (r.statusCode >= 400) throw GuidedApiException(r.statusCode == 404 ? 'not found' : "Couldn't reach Octopilot.");
    try {
      return jsonDecode(r.body) as Map<String, dynamic>;
    } on Object {
      throw const GuidedApiException("Couldn't reach Octopilot.");
    }
  }

  /// Hein reads the assignment: the text and up to three files.
  Future<Analysis> analyze({required String instructions, List<GuidedFile> files = const []}) async =>
      Analysis.fromJson(await _post('/v1/guided/analyze', {
        'instructions': instructions,
        'files': [for (final f in files) f.toJson()],
      }));

  /// Lily's outline sections: a whole outline (`auto`), one section of
  /// [type] (`single`), or one on the student's [title] (`build`).
  Future<List<OutlineCard>> outlines(
    Analysis analysis, {
    required String mode,
    String? type,
    String? title,
  }) async {
    final j = await _post('/v1/guided/outlines', {
      ...analysis.toJson(),
      'mode': mode,
      'requestedType': ?type,
      'customTitle': ?title,
    });
    final stamp = DateTime.now().microsecondsSinceEpoch;
    return [
      for (final (i, o) in (j['outlines'] as List? ?? const []).indexed)
        OutlineCard.fromJson({...o as Map<String, dynamic>, 'id': 'o$stamp-$i', 'isNew': true}),
    ];
  }

  // ── Step 3: sources ──────────────────────────────────────────────────

  /// Server-Sent Events from [path], each one's JSON.
  Stream<Map<String, dynamic>> _events(String path, Map<String, dynamic>? body, {required String trouble}) async* {
    if (base.trim().isEmpty) {
      throw const GuidedApiException("Guided Generation isn't available in this version of the app.");
    }
    final token = await idToken();
    if (token == null || token.isEmpty) throw const GuidedApiException('Sign in to use Guided Generation.');
    final req = http.Request(body == null ? 'GET' : 'POST', Uri.parse('${base.replaceAll(RegExp(r'/$'), '')}$path'))
      ..headers.addAll({'Content-Type': 'application/json', 'Authorization': 'Bearer $token', 'Accept': 'text/event-stream'});
    if (body != null) req.body = jsonEncode(body);
    final http.StreamedResponse r;
    try {
      r = await _client.send(req).timeout(const Duration(seconds: 30));
    } on Exception {
      throw const GuidedApiException("Couldn't reach Octopilot. Check your connection and try again.");
    }
    if (r.statusCode >= 400) {
      final text = await r.stream.bytesToString();
      String? said;
      try {
        said = (jsonDecode(text) as Map<String, dynamic>)['error'] as String?;
      } on Object {
        said = null;
      }
      if (r.statusCode == 401) throw const GuidedApiException('Sign in again to continue.');
      throw GuidedApiException(r.statusCode < 500 && said != null ? said : trouble);
    }
    var buffer = '';
    try {
      await for (final chunk in r.stream.transform(utf8.decoder)) {
        buffer += chunk.replaceAll(_crlf, _lf);
        final parts = buffer.split(_eventGap);
        buffer = parts.removeLast();
        for (final part in parts) {
          final line = part.trim();
          if (!line.startsWith('data:')) continue;
          try {
            yield jsonDecode(line.substring(5).trim()) as Map<String, dynamic>;
          } on FormatException {
            continue;
          }
        }
      }
    } on http.ClientException {
      throw GuidedApiException(trouble);
    }
  }

  /// Alvin's sources, each as soon as it's been read (the web's stream).
  Stream<GuidedSource> findSources({
    required String essayTopic,
    required List<OutlineCard> outlines,
    int targetCount = 12,
  }) async* {
    await for (final event in _events('/v1/guided/sources', {
      'essayTopic': essayTopic,
      'outlines': [for (final o in outlines) {'type': o.type, 'title': o.title, 'description': o.description}],
      'targetCount': targetCount,
    }, trouble: 'Source search failed. Try again.')) {
      switch (event['type']) {
        case 'source':
          final src = event['source'] as Map<String, dynamic>;
          yield GuidedSource({
            'url': src['url'] ?? '',
            'title': ?src['title'],
            'author': ?src['author'],
            'publishedYear': ?src['publishedYear'],
            'publisher': ?src['publisher'],
            'fullContent': src['fullContent'] ?? '',
            'outlineMatchIndex': ?src['outlineIndex'],
            'status': 'scraped',
          });
        case 'error':
          throw GuidedApiException('Source search failed: ${event['message'] ?? 'try again'}');
      }
    }
  }

  // ── Step 5: generation ───────────────────────────────────────────────

  /// Zuly reads the sources, then Lucas writes: [GenerationEvent]s as they
  /// come. A failure ends the stream with a [GuidedApiException].
  Stream<GenerationEvent> generate(Map<String, dynamic> request) =>
      _generation(_events('/v1/guided/generate', request, trouble: _writerStopped));

  static const _writerStopped = 'The writer stopped before the essay was finished. No OctoCredits were taken.';

  // ── Step 5 as a server job ───────────────────────────────────────────

  /// Starts (or joins) the Generation job for Library row [documentId]: it
  /// keeps writing if the app closes, takes the credits and saves the essay.
  Future<String> startJob({required String documentId, required String holder, required Map<String, dynamic> request}) async {
    final j = await _post('/v1/guided/jobs', {'documentId': documentId, 'holder': holder, 'request': request}, trouble: _writerStopped);
    return j['jobId'] as String;
  }

  /// The latest job for [documentId] (running, or ended in the last half hour).
  Future<({String id, bool done})?> latestJob(String documentId) async {
    final j = await _get('/v1/guided/jobs', {'documentId': documentId});
    final id = j['jobId'];
    return id is String ? (id: id, done: j['done'] == true) : null;
  }

  /// A job's events from the start (a reader who comes back sees it all).
  Stream<GenerationEvent> followJob(String jobId) => _generation(_events('/v1/guided/jobs/$jobId/events', null, trouble: _writerStopped));

  Stream<GenerationEvent> _generation(Stream<Map<String, dynamic>> source) async* {
    const trouble = _writerStopped;
    var finished = false;
    await for (final e in source) {
      switch (e['type']) {
        case 'compacting':
          yield ReadingSource((e['index'] as num).toInt(), (e['total'] as num).toInt());
        case 'compacted':
          yield SourceRead((e['index'] as num).toInt(), e['content'] as String?);
        case 'delta':
          yield EssayText(e['text'] as String? ?? '');
        case 'essay':
          finished = true;
          yield EssayDone(
            e['essay'] as String? ?? '',
            e['bibliography'] as String? ?? '',
            charged: e['charged'] == true,
            chargeKey: e['chargeKey'] as String?,
          );
        case 'error':
          throw GuidedApiException(e['message'] as String? ?? trouble);
      }
    }
    if (!finished) throw const GuidedApiException(trouble);
  }

  /// One link, read.
  Future<GuidedSource> scrape(String url) async {
    final j = await _post('/v1/guided/scrape', {'url': url}, trouble: "That page couldn't be read.");
    return GuidedSource({
      'url': j['url'] ?? url,
      'title': ?j['title'],
      'author': ?j['author'],
      'publishedYear': ?j['publishedYear'],
      'publisher': ?j['publisher'],
      'fullContent': j['fullContent'] ?? '',
      'status': 'scraped',
    });
  }

  /// A PDF's text, page by page.
  Future<({String fileName, int pageCount, List<String> pages})> pdfPages(String name, List<int> bytes) async {
    final j = await _post('/v1/guided/pdf', {'name': name, 'data': base64Encode(bytes)}, trouble: 'Failed to process PDF');
    final pages = [for (final p in (j['pages'] as List? ?? const [])) p as String];
    return (fileName: j['fileName'] as String? ?? name, pageCount: (j['pageCount'] as num?)?.toInt() ?? pages.length, pages: pages);
  }

  /// Spoonie: `CITATION_PREVIEW` or `FIELDWORK_CITATION`, a citation line.
  Future<String> citation(String task, Map<String, dynamic> input) async {
    final j = await _post('/v1/guided/spoonie', {'task': task, 'input': input}, trouble: "Spoonie couldn't write that citation.");
    final c = (j['citation'] as String? ?? '').trim();
    if (c.isEmpty) throw const GuidedApiException("Spoonie couldn't write that citation.");
    return c;
  }

  /// Spoonie reads the text in a photo.
  Future<String> readPhoto(String imageDataUrl) async {
    final j = await _post('/v1/guided/spoonie', {
      'task': 'OCR_EXTRACT',
      'input': {'imageDataUrl': imageDataUrl},
    }, trouble: 'No text could be read from that photo.');
    final t = (j['extracted_text'] as String? ?? '').trim();
    if (t.isEmpty) throw const GuidedApiException('No text could be read from that photo.');
    return t;
  }

  /// The rubric grade of [essay] (the web's `/api/rubric/grade`).
  Future<RubricGrade> grade(String essay, List<Criterion> criteria) async => RubricGrade.fromJson(await _post('/v1/guided/grade', {
        'essay': essay,
        'criteria': [for (final c in criteria) {'name': c.name, 'points': ?c.points, 'description': c.description}],
      }, trouble: "Your essay couldn't be graded just now."));

  /// StealthGPT's rewrite of [text] (the web's `/api/humanize/stealthgpt`).
  Future<String> humanize(String text, StealthSettings settings) async {
    final j = await _post('/v1/guided/humanize', {
      'prompt': text,
      'rephrase': settings.rephrase,
      'educationLevel': settings.educationLevel,
      'strength': settings.strength,
      'detector': settings.detector,
    }, trouble: "StealthGPT couldn't humanize your essay just now. No OctoCredits were taken.", timeout: const Duration(seconds: 170));
    final r = (j['result'] as String? ?? '').trim();
    if (r.isEmpty) throw const GuidedApiException("StealthGPT returned nothing. No OctoCredits were taken.");
    return r;
  }

  /// The in-text citations of [essay] to swap for style [to]: each `find`
  /// is in the essay as written.
  Future<List<({String find, String replace})>> recite({
    required String essay,
    required String from,
    required String to,
    required List<GuidedSource> sources,
  }) async {
    final j = await _post('/v1/guided/recite', {
      'essay': essay,
      'from': from,
      'to': to,
      'sources': [
        for (final s in sources)
          {'author': s.author ?? '', 'title': s.title ?? '', 'publishedYear': s.publishedYear ?? '', 'publisher': s.publisher ?? ''},
      ],
    }, trouble: "The citations couldn't be updated just now.");
    return [
      for (final r in (j['replacements'] as List? ?? const []))
        (find: (r as Map)['find'] as String? ?? '', replace: r['replace'] as String? ?? ''),
    ];
  }

  /// Charges credits the way the web does (legacy ledger, same idempotency).
  Future<void> charge({required String creditType, required int amount, required String key}) async {
    if (amount <= 0) return;
    await _post('/v1/guided/charge', {'creditType': creditType, 'amount': amount, 'idempotencyKey': key},
        trouble: "Couldn't charge your OctoCredits. Try again.");
  }

  /// The rubric's criteria.
  Future<List<Criterion>> rubric(GuidedFile file) async {
    final j = await _post('/v1/guided/rubric', {'file': file.toJson()});
    return [for (final c in (j['criteria'] as List? ?? const [])) Criterion.fromJson(c as Map<String, dynamic>)];
  }
}

// The app overrides the host (and the bridge) in a nested ProviderScope;
// providers that read them say so, or they'd be made in the root scope.
final guidedApiProvider = Provider<GuidedApi>((ref) {
  final host = ref.watch(guidedHostProvider);
  return GuidedApi(base: host.apiBase, idToken: host.idToken);
}, dependencies: [guidedHostProvider]);
