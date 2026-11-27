import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show settle, still;

/// The server with Generation jobs (and the Library) faked.
class _Server {
  final calls = <String>[];
  final bodies = <String, List<Map<String, dynamic>>>{};
  bool jobs = true;
  bool charged = true;
  String? latest;
  Map<String, dynamic>? serverDraft;

  http.Client client() => MockClient.streaming((r, body) async {
        final path = r.url.path.replaceFirst('/api', '');
        final raw = await body.bytesToString();
        final b = raw.isEmpty ? <String, dynamic>{} : jsonDecode(raw) as Map<String, dynamic>;
        calls.add('${r.method} $path');
        (bodies['${r.method} $path'] ??= []).add(b);
        http.StreamedResponse json(Object v, [int code = 200]) => http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(v))), code);
        String ev(Object v) => 'data: ${jsonEncode(v)}\n\n';
        http.StreamedResponse sse(List<Object> events) => http.StreamedResponse(Stream.fromIterable(events.map(ev).map(utf8.encode)), 200);
        final essay = [
          {'type': 'delta', 'text': 'Rising from the plain.'},
          {'type': 'essay', 'essay': 'Rising from the plain.', 'bibliography': 'UNESCO.', 'charged': charged, 'saved': charged, 'chargeKey': 'guided:job:j1:generation'},
        ];
        if (path == '/v1/guided/jobs' && r.method == 'GET') {
          if (!jobs) return json({'error': 'nope'}, 404);
          return json({'jobId': latest, 'done': false});
        }
        if (path == '/v1/guided/jobs' && r.method == 'POST') return json({'jobId': 'j1', 'joined': false});
        if (path == '/v1/guided/jobs/j1/events') return sse(essay);
        if (path == '/v1/guided/generate') return sse([{'type': 'essay', 'essay': 'Direct essay.', 'bibliography': ''}]);
        if (path == '/v1/guided/charge') return json({'success': true});
        if (path == '/v1/essays/doc1' && r.method == 'GET') {
          final state = serverDraft == null ? <String, dynamic>{} : {'kind': 'guided', 'v': 1, 'draft': serverDraft};
          return json({'id': 'doc1', 'title': 'T', 'mode': 'guided', 'status': 'in_progress', 'step': '', 'citationStyle': 'apa', 'wordCount': 0, 'content': jsonEncode(state)});
        }
        if (path == '/v1/essays' && r.method == 'POST') return json({'id': b['id']});
        if (path.endsWith('/lock')) return json({'lock': {'mode': 'guided', 'device': '', 'kind': 'editor', 'expiresAt': 'x', 'mine': true}});
        return json({'error': 'nope'}, 404);
      });
}

GuidedDraft _draft({String? documentId = 'doc1'}) => GuidedDraft(
      instructions: 'Bagan',
      documentId: documentId,
      outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Temples', selected: true)],
      step: GuidedStep.generation,
      config: const GuidedConfig(wordCount: 1000),
      updatedAt: DateTime(2026, 11, 22),
    );

Future<_Server> _pump(WidgetTester tester, {_Server? server, GuidedDraft? draft}) async {
  tester.view.physicalSize = const Size(430, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode((draft ?? _draft()).toJson())});
  final s = server ?? _Server();
  final host = GuidedHost(apiBase: 'https://api.test/api', idToken: () async => 'tok', account: ValueNotifier(const GuidedAccount(name: 'Ada', credits: 1240)));
  final client = s.client();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: client)),
      libraryApiProvider.overrideWithValue(LibraryApi(base: host.apiBase, idToken: host.idToken, client: client)),
    ],
    child: still(const GuidedGenerationPage()),
  ));
  await settle(tester);
  return s;
}

Future<GuidedDraft> _saved() async => (await DraftStore().load())!;

void main() {
  testWidgets('a Library essay is written by a server job, which takes the credits itself', (tester) async {
    final s = await _pump(tester);
    final start = s.bodies['POST /v1/guided/jobs']!.single;
    expect(start['documentId'], 'doc1');
    expect(start['holder'], isNotEmpty);
    expect((start['request'] as Map)['wordCount'], 1000);
    expect(s.calls, contains('GET /v1/guided/jobs/j1/events'));
    expect(s.calls, isNot(contains('POST /v1/guided/charge')), reason: 'the job charged');
    expect(find.text('Generation complete'), findsOneWidget);
    final d = await _saved();
    expect(d.step, GuidedStep.preview);
    expect(d.essay!.essay, 'Rising from the plain.');
  });

  testWidgets('coming back to a running job follows it, without starting another', (tester) async {
    final s = await _pump(tester, server: _Server()..latest = 'j1');
    expect(s.calls, isNot(contains('POST /v1/guided/jobs')));
    expect(s.calls, contains('GET /v1/guided/jobs/j1/events'));
    expect((await _saved()).essay!.essay, 'Rising from the plain.');
  });

  testWidgets('an essay the server wrote while the app was away is taken as it is', (tester) async {
    final server = _Server()
      ..serverDraft = _draft().copyWith(
        step: GuidedStep.preview,
        essay: const GuidedEssay(essay: 'Written while away.', bibliography: '', words: 1000),
      ).toJson();
    final s = await _pump(tester, server: server);
    expect(s.calls, isNot(contains('POST /v1/guided/jobs')));
    expect(s.calls, isNot(contains('POST /v1/guided/charge')));
    expect(find.text('Generation complete'), findsOneWidget);
    expect((await _saved()).essay!.essay, 'Written while away.');
  });

  testWidgets("if the job couldn't take the credits, the app takes them with the job's key", (tester) async {
    final s = await _pump(tester, server: _Server()..charged = false);
    final charge = s.bodies['POST /v1/guided/charge']!.single;
    expect(charge['idempotencyKey'], 'guided:job:j1:generation');
    expect((await _saved()).step, GuidedStep.preview);
  });

  testWidgets('a server without jobs streams directly', (tester) async {
    final s = await _pump(tester, server: _Server()..jobs = false);
    expect(s.calls, contains('POST /v1/guided/generate'));
    expect((await _saved()).essay!.essay, 'Direct essay.');
  });

  testWidgets('a draft from before the Library streams directly', (tester) async {
    final s2 = await _pump(tester, draft: _draft(documentId: null));
    expect(s2.calls, isNot(contains('GET /v1/guided/jobs')));
    expect(s2.calls, contains('POST /v1/guided/generate'));
  });
}
