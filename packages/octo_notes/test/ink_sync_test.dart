import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:octo_notes/src/application/ink_sync.dart';
import 'package:octo_notes/src/data/api/notes_api_client.dart';
import 'package:octo_notes/src/data/api/octo_notes_api.dart';
import 'package:octo_notes/src/domain/ink_controller.dart';
import 'package:octo_notes/src/domain/ink_models.dart';

Stroke _stroke(InkController ink, double y) => Stroke(
      id: ink.newStrokeId(),
      tool: InkTool.pen,
      points: [Offset(10, y), Offset(40, y + 5), Offset(70, y)],
      pressures: const [1, 0.8, 1],
      color: const Color(0xFF16213E),
      width: 2,
      pageId: ink.page.id,
    );

void main() {
  _pictures();
  test('points survive the v1 encoding', () {
    final pts = [const Offset(1.5, 2), const Offset(300, 400.25)];
    final back = decodePoints(encodePoints(pts, const [0.5, 1]))!;
    expect(back.$1, pts);
    expect(back.$2, [0.5, 1]);
    expect(decodePoints(base64Encode([2, 0, 0, 0, 0])), isNull, reason: 'only format v1');
  });

  test('sends adds, moves and erases; undo of an erase comes back under a new id; lines are read and kept', () async {
    final calls = <String, List<dynamic>>{};
    final api = OctoNotesApi(NotesApiClient(
      baseUrl: 'http://api.test',
      tokenProvider: () async => 'tok',
      httpClient: MockClient((r) async {
        final path = r.url.path;
        final body = r.body.isEmpty ? null : jsonDecode(r.body);
        (calls[path] ??= []).add(body);
        if (path.endsWith('/ink/pages') && r.method == 'GET') return http.Response(jsonEncode({'pages': []}), 200);
        if (path.endsWith('/ink/pages')) return http.Response(jsonEncode({'id': body['id']}), 201);
        if (path.endsWith('/ops')) {
          return http.Response(jsonEncode({
            'rev': 1,
            'results': [
              for (final o in body['ops'] as List)
                {'clientOpId': o['clientOpId'], 'status': 'applied', 'stroke': {'id': o['strokeId'], 'revision': 1}},
            ],
          }), 200);
        }
        if (path.endsWith('/recognitions')) return http.Response(jsonEncode({'id': 'r1'}), 201);
        return http.Response('{}', 404);
      }),
    ));
    final ink = InkController(newId: OctoNotesApi.newId);
    final read = <int>[];
    final sync = InkSync(
      api: api,
      sessionId: 's1',
      ink: ink,
      pause: const Duration(milliseconds: 20),
      read: (strokes) async {
        read.add(strokes.length);
        return (text: 'ATP synthase', confidence: 0.9);
      },
    );
    await sync.load();
    final page = ink.page.id;

    final a = _stroke(ink, 20), b = _stroke(ink, 80);
    ink
      ..addStroke(a)
      ..addStroke(b);
    await sync.flush();
    final ops = calls['/v1/ink/pages/$page/ops']!.last['ops'] as List;
    expect([for (final o in ops) o['op']], ['add', 'add']);
    expect(calls['/v1/sessions/s1/ink/pages']!.whereType<Map>().single['id'], page, reason: 'the first page is created');

    // The pen stopped: both strokes are read as one line, then saved.
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(read, [2]);
    expect(sync.linesOf(ink.page).single.text, 'ATP synthase');
    expect((calls['/v1/ink/pages/$page/recognitions']!.single as Map)['strokeIds'], [a.id, b.id]);

    // Erase one, then undo: an erase goes out, then the stroke again as new.
    ink.beginEdit();
    ink.eraseAt(const Offset(10, 20));
    await sync.flush();
    expect((calls['/v1/ink/pages/$page/ops']!.last['ops'] as List).single['op'], 'erase');
    ink.undo();
    await sync.flush();
    final back = (calls['/v1/ink/pages/$page/ops']!.last['ops'] as List).single as Map;
    expect(back['op'], 'add');
    expect(back['strokeId'], isNot(a.id));
    expect(read, [2], reason: 'ink already read is not read again');
    sync.dispose();
  });

  test('a formula replaces the text read from the same ink', () async {
    final api = OctoNotesApi(NotesApiClient(
      baseUrl: 'http://api.test',
      tokenProvider: () async => 'tok',
      httpClient: MockClient((r) async {
        final path = r.url.path;
        if (path.endsWith('/ink/pages') && r.method == 'GET') return http.Response(jsonEncode({'pages': []}), 200);
        if (path.endsWith('/ink/pages')) return http.Response('{}', 201);
        if (path.endsWith('/ops')) return http.Response(jsonEncode({'rev': 1, 'results': []}), 200);
        if (path.endsWith('/recognitions')) return http.Response(jsonEncode({'id': 'r1'}), 201);
        if (path.endsWith('/formula')) {
          return http.Response(jsonEncode({'id': 'f1', 'text': r'$$E=mc^2$$', 'latex': 'E=mc^2'}), 201);
        }
        return http.Response('{}', 404);
      }),
    ));
    final ink = InkController(newId: OctoNotesApi.newId);
    final sync = InkSync(api: api, sessionId: 's1', ink: ink, pause: const Duration(milliseconds: 10), read: (_) async => (text: 'E=mc', confidence: 0.4));
    await sync.load();
    final a = _stroke(ink, 20);
    ink.addStroke(a);
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(sync.linesOf(ink.page).single.text, 'E=mc');
    expect(await sync.readFormula([a]), 'E=mc^2');
    expect([for (final l in sync.linesOf(ink.page)) l.text], [r'$$E=mc^2$$']);
    sync.dispose();
  });

  test('a read line is proofread; fixes are taken one by one and saved', () async {
    final patches = <Map<String, dynamic>>[];
    final api = OctoNotesApi(NotesApiClient(
      baseUrl: 'http://api.test',
      tokenProvider: () async => 'tok',
      httpClient: MockClient((r) async {
        final path = r.url.path;
        if (path.endsWith('/ink/pages') && r.method == 'GET') return http.Response(jsonEncode({'pages': []}), 200);
        if (path.endsWith('/ink/pages')) return http.Response('{}', 201);
        if (path.endsWith('/ops')) return http.Response(jsonEncode({'rev': 1, 'results': []}), 200);
        if (path.endsWith('/recognitions')) return http.Response(jsonEncode({'id': 'r1'}), 201);
        if (path.endsWith('/r1/proofread')) {
          return http.Response(jsonEncode({
            'id': 'r1',
            'fixes': [
              {'from': 'enter', 'to': 'enters', 'kind': 'grammar'},
              {'from': 'mitocondria', 'to': 'mitochondria', 'kind': 'spelling'},
            ],
          }), 200);
        }
        if (path.endsWith('/recognitions/r1') && r.method == 'PATCH') {
          patches.add(jsonDecode(r.body) as Map<String, dynamic>);
          return http.Response('{}', 200);
        }
        return http.Response('{}', 404);
      }),
    ));
    final ink = InkController(newId: OctoNotesApi.newId);
    final sync = InkSync(
      api: api,
      sessionId: 's1',
      ink: ink,
      pause: const Duration(milliseconds: 10),
      read: (_) async => (text: 'Pyruvate enter the mitocondria', confidence: 0.8),
    );
    await sync.load();
    ink.addStroke(_stroke(ink, 20));
    await Future<void>.delayed(const Duration(milliseconds: 80));
    final line = sync.linesOf(ink.page).single;
    expect([for (final f in line.fixes) f.to], ['enters', 'mitochondria']);
    expect(sync.fixCount(ink.page), 2);

    await sync.acceptFix(line, line.fixes.first);
    expect(line.text, 'Pyruvate enters the mitocondria');
    expect(patches.last['text'], 'Pyruvate enters the mitocondria');
    expect((patches.last['fixes'] as List).single['to'], 'mitochondria', reason: 'the open fix is kept');

    await sync.acceptAll(ink.page);
    expect(line.text, 'Pyruvate enters the mitochondria');
    expect(line.fixes, isEmpty);
    expect(patches.last['fixes'], isEmpty);
    sync.dispose();
  });

  test('a highlighter along a line settles onto it and marks it; one elsewhere stays as drawn', () {
    final ink = InkController(newId: OctoNotesApi.newId);
    final sync = InkSync(api: null, sessionId: 's1', ink: ink, read: (_) async => null);
    final a = _stroke(ink, 20); // ink from y 20 to 25, x 10 to 70
    ink.addStroke(a);
    final line = InkLine(text: 'Glycolysis', strokeIds: [a.id], at: DateTime(2026));
    sync.lines[ink.page.id] = [line];

    Stroke hl(List<Offset> pts) => Stroke(
          id: ink.newStrokeId(),
          tool: InkTool.highlighter,
          points: pts,
          pressures: const [1, 1, 1],
          color: const Color(0xFFE8B84B),
          width: 4,
          pageId: ink.page.id,
        );

    final wobbly = hl(const [Offset(6, 26), Offset(40, 19), Offset(74, 24)]);
    final snapped = sync.snapHighlight(ink.page, wobbly);
    expect(snapped.points, hasLength(2));
    expect(snapped.points.first.dy, snapped.points.last.dy, reason: 'one straight band');
    expect(snapped.points.first.dy, closeTo(22.5, 0.01), reason: 'through the middle of the writing');
    ink.addStroke(snapped);
    expect(sync.highlightedOn(ink.page), {line});

    final away = hl(const [Offset(10, 200), Offset(40, 205), Offset(70, 200)]);
    expect(identical(sync.snapHighlight(ink.page, away), away), isTrue);
    sync.dispose();
  });

  test('a quote goes under the last ink and is kept with the page text', () async {
    final ink = InkController(newId: OctoNotesApi.newId);
    final sync = InkSync(api: null, sessionId: 's1', ink: ink, read: (_) async => null);
    ink.addStroke(_stroke(ink, 20));
    await sync.addQuote('Glycolysis nets two ATP.');
    final q = ink.page.strokes.last;
    expect(q.isQuote, isTrue);
    expect(q.text, '“Glycolysis nets two ATP.”');
    expect(q.points.single.dy, greaterThan(25), reason: 'below the handwriting');
    final line = sync.linesOf(ink.page).single;
    expect(line.isQuote, isTrue);
    expect(sync.lineRect(ink.page, line), isNotNull);
    sync.dispose();
  });
}

void _pictures() {
  OctoNotesApi api(List<(String, String, Object?)> calls, {int readyAfter = 2}) {
    var polls = 0;
    return OctoNotesApi(NotesApiClient(
      baseUrl: 'http://api.test',
      tokenProvider: () async => 'tok',
      httpClient: MockClient((r) async {
        final path = r.url.path;
        final json = r.headers['content-type']?.contains('json') ?? false;
        calls.add((r.method, path, json && r.body.isNotEmpty ? jsonDecode(r.body) : null));
        if (path.endsWith('/ink/pages') && r.method == 'GET') return http.Response(jsonEncode({'pages': []}), 200);
        if (path.endsWith('/ink/pages')) return http.Response('{}', 201);
        if (path.startsWith('/v1/ink/pages/') && r.method == 'PATCH') return http.Response('{}', 200);
        if (path.endsWith('/ops')) return http.Response(jsonEncode({'rev': 1, 'results': []}), 200);
        if (path.endsWith('/materials')) return http.Response(jsonEncode({'id': 'm1'}), 201);
        if (path.endsWith('/materials/m1/pages')) {
          polls++;
          if (polls < readyAfter) return http.Response('[]', 200);
          return http.Response(jsonEncode([
            {'number': 1, 'hasImage': true},
            {'number': 2, 'hasImage': true},
          ]), 200);
        }
        if (path.endsWith('/pages/1/image')) return http.Response(jsonEncode({'url': 'https://x.test/1.png', 'expiresIn': 900}), 200);
        return http.Response('{}', 404);
      }),
    ));
  }

  test('a photo page shows at once, then is kept as the page picture', () async {
    final calls = <(String, String, Object?)>[];
    final ink = InkController(newId: OctoNotesApi.newId);
    final sync = InkSync(api: api(calls), sessionId: 's1', ink: ink, read: (_) async => null);
    await sync.load();
    await sync.flush();
    final page = await sync.addPhotoPage(Uint8List.fromList([1, 2, 3]));
    expect(ink.page, same(page));
    expect(page.localImage, isNotNull, reason: 'shown from the bytes');
    expect(page.imageRef, 'm1:1');
    // A send already under way finishes first; the next one carries it.
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await sync.flush();
    }
    final made = calls.where((c) => c.$1 == 'POST' && c.$2 == '/v1/sessions/s1/ink/pages').map((c) => c.$3 as Map).toList();
    final patched = calls.where((c) => c.$1 == 'PATCH').map((c) => c.$3 as Map).toList();
    final sent = [...made.where((m) => m['id'] == page.id), ...patched];
    expect(sent.any((m) => m['background'] == 'image' && m['backgroundRef'] == 'm1:1'), isTrue);
    sync.dispose();
  });

  test('a PDF becomes one page per PDF page once the server has them', () async {
    final calls = <(String, String, Object?)>[];
    final ink = InkController(newId: OctoNotesApi.newId);
    final sync = InkSync(api: api(calls), sessionId: 's1', ink: ink, read: (_) async => null);
    await sync.load();
    final before = ink.pageCount;
    final said = <String>[];
    final n = await sync.addPdfPages(Uint8List.fromList([37, 80, 68, 70]), every: Duration.zero, onProgress: said.add);
    expect(n, 2);
    expect(ink.pageCount, before + 2);
    expect(ink.page.imageRef, 'm1:1', reason: 'opens on the first of them');
    expect(said.first, 'Uploading the PDF…');
    expect(await sync.imageUrl(ink.page), 'https://x.test/1.png');
    sync.dispose();
  });
}
