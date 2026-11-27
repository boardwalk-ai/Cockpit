import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import '../octo_slides_api.dart';
import 'models.dart';
import 'octo_slides_repository.dart';

/// The designer on the server: `octoslides-api` (backend-rs), which shares
/// decks with octopilotai.app. Events come as server-sent events; a dropped
/// stream reconnects and skips what was already delivered.
class ApiOctoSlidesRepository implements OctoSlidesRepository {
  ApiOctoSlidesRepository({String? baseUrl, this.idToken, http.Client? client})
      : baseUrl = baseUrl ?? OctoSlidesApi.defaultBaseUrl,
        _http = client ?? http.Client();

  final String baseUrl;
  final IdToken? idToken;
  final http.Client _http;
  final _summaries = <String, Map<String, dynamic>>{};

  Future<Map<String, String>> _headers([Map<String, String> extra = const {}]) async {
    final token = await idToken?.call();
    return {
      'Accept': 'application/json',
      if (token != null) 'Authorization': 'Bearer $token',
      ...extra,
    };
  }

  Uri _u(String path) => Uri.parse('$baseUrl$path');

  Never _fail(http.Response res) {
    String message;
    try {
      message = (jsonDecode(res.body) as Map)['error']?.toString() ?? res.body;
    } catch (_) {
      message = res.body;
    }
    throw OctoSlidesApiException(res.statusCode, message);
  }

  Future<Map<String, dynamic>> _json(Future<http.Response> req) async {
    final res = await req.timeout(const Duration(seconds: 30));
    if (res.statusCode < 200 || res.statusCode >= 300) _fail(res);
    return res.body.isEmpty ? {} : jsonDecode(res.body) as Map<String, dynamic>;
  }

  static DeckStatus _status(String? s) => switch (s) {
        'designing' => DeckStatus.designing,
        'waiting' => DeckStatus.waiting,
        'failed' => DeckStatus.failed,
        _ => DeckStatus.ready,
      };

  @override
  Future<List<DeckSummary>> decks() async {
    final data = await _json(_http.get(_u('/v1/decks'), headers: await _headers()));
    return [
      for (final d in (data['decks'] as List? ?? []).cast<Map<String, dynamic>>())
        DeckSummary(
            id: d['id'] as String,
            title: d['title'] as String? ?? 'Deck',
            status: _status(d['status'] as String?),
            updatedAt: DateTime.tryParse(d['updatedAt'] as String? ?? '')?.toLocal() ?? DateTime.now(),
            slideCount: (d['slideCount'] as num?)?.toInt() ?? 0,
            themeName: d['themeName'] as String?,
            progress: d['progress'] as String?,
            fromWeb: d['busyOn'] == 'web',
          ),
    ];
  }

  @override
  Future<String> start(String prompt, List<Attachment> files) async {
    final req = http.MultipartRequest('POST', _u('/v1/decks'))
      ..headers.addAll(await _headers())
      ..fields['prompt'] = prompt;
    for (final f in files) {
      if (f.bytes != null) {
        req.files.add(http.MultipartFile.fromBytes('files', f.bytes!, filename: f.name));
      } else if (f.path != null) {
        req.files.add(await http.MultipartFile.fromPath('files', f.path!, filename: f.name));
      }
    }
    final res = await http.Response.fromStream(await _http.send(req).timeout(const Duration(minutes: 3)));
    if (res.statusCode < 200 || res.statusCode >= 300) _fail(res);
    return (jsonDecode(res.body) as Map)['id'] as String;
  }

  @override
  Stream<RunEvent> events(String deckId) {
    late final StreamController<RunEvent> out;
    var delivered = 0;
    var closed = false;
    StreamSubscription<String>? lines;
    Completer<void>? dropped;

    Future<void> connect() async {
      var attempt = 0;
      while (!closed) {
        // the server replays everything on connect: skip what we already passed on
        var seen = 0;
        try {
          final req = http.Request('GET', _u('/v1/decks/$deckId/events'))..headers.addAll(await _headers({'Accept': 'text/event-stream'}));
          final res = await _http.send(req);
          if (res.statusCode == 404) {
            out.addError(OctoSlidesApiException(404, 'Deck not found.'));
            return;
          }
          if (res.statusCode != 200) throw OctoSlidesApiException(res.statusCode, 'event stream');
          attempt = 0;
          final done = dropped = Completer<void>();
          lines = res.stream.transform(utf8.decoder).transform(const LineSplitter()).listen(
            (line) {
              if (closed || !line.startsWith('data:')) return;
              final Map<String, dynamic> json;
              try {
                json = jsonDecode(line.substring(5).trim()) as Map<String, dynamic>;
              } catch (_) {
                return;
              }
              final e = RunEvent.fromJson(json);
              if (e == null) return;
              seen++;
              if (seen <= delivered) return;
              delivered++;
              out.add(e);
            },
            onDone: () => done.isCompleted ? null : done.complete(),
            onError: (Object _) => done.isCompleted ? null : done.complete(),
            cancelOnError: true,
          );
          await done.future;
        } catch (_) {
          // dropped (network change, server restart): try again
        }
        if (closed) return;
        attempt++;
        await Future<void>.delayed(Duration(milliseconds: attempt > 5 ? 10000 : 500 * attempt));
      }
    }

    out = StreamController<RunEvent>(
      onListen: () => unawaited(connect()),
      onCancel: () async {
        closed = true;
        await lines?.cancel();
        final d = dropped;
        if (d != null && !d.isCompleted) d.complete();
      },
    );
    return out.stream;
  }

  @override
  Future<void> answer(String deckId, String text) async {
    await _json(_http.post(_u('/v1/decks/$deckId/answer'), headers: await _headers({'Content-Type': 'application/json'}), body: jsonEncode({'answer': text})));
  }

  @override
  Future<void> send(String deckId, String text) async {
    await _json(_http.post(_u('/v1/decks/$deckId/messages'), headers: await _headers({'Content-Type': 'application/json'}), body: jsonEncode({'text': text})));
  }

  @override
  Future<void> stop(String deckId) async {
    await _json(_http.post(_u('/v1/decks/$deckId/stop'), headers: await _headers()));
  }

  @override
  Future<DeckFile> file(String deckId) async {
    final res = await _http.get(_u('/v1/decks/$deckId/file'), headers: await _headers()).timeout(const Duration(minutes: 2));
    if (res.statusCode != 200) _fail(res);
    final disposition = res.headers['content-disposition'] ?? '';
    final name = RegExp(r'filename="([^"]+)"').firstMatch(disposition)?.group(1) ?? '${await title(deckId)}.pptx';
    return DeckFile(name: name, bytes: Uint8List.fromList(res.bodyBytes));
  }

  Future<Map<String, dynamic>> _summary(String deckId) async =>
      _summaries[deckId] ??= await _json(_http.get(_u('/v1/decks/$deckId'), headers: await _headers()));

  @override
  Future<String> title(String deckId) async => (await _summary(deckId))['title'] as String? ?? 'Deck';

  @override
  Future<Uint8List?> slideImage(String deckId, int n) async {
    try {
      final res = await _http.get(_u('/v1/decks/$deckId/slides/$n'), headers: await _headers()).timeout(const Duration(seconds: 30));
      return res.statusCode == 200 && res.bodyBytes.isNotEmpty ? res.bodyBytes : null;
    } on Object {
      return null;
    }
  }

  @override
  Future<String?> themeName(String deckId) async {
    _summaries.remove(deckId); // the theme may have been picked since
    return (await _summary(deckId))['themeName'] as String?;
  }
}
