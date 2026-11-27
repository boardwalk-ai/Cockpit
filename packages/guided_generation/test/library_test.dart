import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/library/essay_session.dart';
import 'package:guided_generation/src/library/library_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show settle;

/// The Library on a fake server.
class _Shelf {
  final calls = <String>[];
  final bodies = <String, List<Map<String, dynamic>>>{};
  String? lockedBy;
  bool lockRefused = false;
  bool saveRefused = false;
  late List<Map<String, dynamic>> essays = [
    {
      'id': 'a1',
      'title': 'Kings and temples of Pagan',
      'mode': 'guided',
      'status': 'in_progress',
      'step': 'Step 5 of 9 · Generation',
      'citationStyle': 'MLA',
      'wordCount': 640,
      'updatedAt': '2026-11-22 10:00:00+00',
      'snippet': '',
      'lock': null,
    },
    {
      'id': 'b2',
      'title': 'Teak, trade and the colonial forest',
      'mode': 'essays',
      'status': 'in_progress',
      'step': '',
      'citationStyle': 'harvard',
      'wordCount': 2100,
      'updatedAt': '2026-11-22 09:00:00+00',
      'snippet': '',
      'lock': {'mode': 'essays', 'device': 'a Mac', 'kind': 'editor', 'expiresAt': 'x', 'mine': false},
    },
    {
      'id': 'c3',
      'title': 'Climate migration in the Ayeyarwady',
      'mode': 'dococt',
      'status': 'finished',
      'step': '',
      'citationStyle': 'apa',
      'wordCount': 1012,
      'updatedAt': '2026-11-21 09:00:00+00',
      'snippet': '',
      'lock': null,
    },
  ];

  static const docOctState = {
    'v': 2,
    'style': 'apa',
    'title': 'Climate migration in the Ayeyarwady',
    'fields': {'studentName': 'Kaung Myat San', 'courseName': 'GEOG 210', 'date': 'November 22, 2026'},
    'body': 'Each monsoon, families leave.\nSome stay.',
    'delta': [
      {'insert': 'Each monsoon, families leave.\nSome stay.\n'},
    ],
    'sources': [
      {'url': 'https://u', 'title': 'Delta', 'author': 'Brakenridge', 'publishedYear': '2021'},
    ],
  };

  http.Client client() => MockClient((r) async {
        calls.add('${r.method} ${r.url.path}');
        final b = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
        (bodies['${r.method} ${r.url.path}'] ??= []).add({...b, ...r.url.queryParameters});
        http.Response json(Object v, [int code = 200]) => http.Response(jsonEncode(v), code, headers: {'content-type': 'application/json'});
        final path = r.url.path.replaceFirst('/api', '');
        if (path == '/v1/library') return json({'essays': essays});
        if (path.endsWith('/lock')) {
          if (r.method == 'DELETE') return json({'released': true});
          if (lockRefused && b['takeOver'] != true) {
            return json({'error': 'This essay is being edited in Essays on a Mac.', 'lock': {'mode': 'essays', 'device': 'a Mac', 'kind': 'editor', 'expiresAt': 'x', 'mine': false}}, 423);
          }
          lockedBy = b['holder'] as String?;
          return json({'lock': {'mode': b['mode'], 'device': b['device'], 'kind': 'editor', 'expiresAt': 'x', 'mine': true}});
        }
        if (r.method == 'POST' && path == '/v1/essays') {
          if (saveRefused) return json({'error': 'This essay is being edited in Essays on a Mac.'}, 423);
          return json({'id': b['id'], 'title': b['title'], 'content': b['content'], 'wordCount': 0, 'mode': 'guided', 'status': 'in_progress', 'step': ''});
        }
        if (r.method == 'DELETE' && path.startsWith('/v1/essays/')) return json({'deleted': 1});
        if (r.method == 'GET' && path.startsWith('/v1/essays/')) {
          final id = path.split('/').last;
          final e = essays.firstWhere((x) => x['id'] == id);
          final state = id == 'a1'
              ? {
                  'kind': 'guided',
                  'draft': GuidedDraft(
                    instructions: 'Pagan',
                    step: GuidedStep.generation,
                    config: const GuidedConfig(citationStyle: 'MLA'),
                    updatedAt: DateTime(2026, 11, 22),
                  ).toJson(),
                }
              : docOctState;
          return json({...e, 'content': jsonEncode(state)});
        }
        return json({'error': 'nope'}, 404);
      });
}

LibraryApi _api(_Shelf s) => LibraryApi(base: 'https://api.test/api', idToken: () async => 'tok', client: s.client());

Future<_Shelf> _pump(WidgetTester tester, {_Shelf? shelf}) async {
  tester.view.physicalSize = const Size(430, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({});
  final s = shelf ?? _Shelf();
  final host = GuidedHost(apiBase: 'https://api.test/api', idToken: () async => 'tok', account: ValueNotifier(const GuidedAccount(name: 'Ada')));
  final router = GoRouter(routes: [
    GoRoute(path: '/', builder: (_, _) => const LibraryPage()),
    GoRoute(path: '/guided', builder: (_, st) => Scaffold(body: Text('Guided ${st.uri.query}'))),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [guidedHostProvider.overrideWithValue(host), libraryApiProvider.overrideWithValue(_api(s))],
    child: MaterialApp.router(
      routerConfig: router,
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: w!),
    ),
  ));
  await settle(tester);
  return s;
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await settle(tester);
}

void main() {
  test('shelf rows read as the server sends them', () {
    final e = LibraryEssay.fromJson({'id': 'x', 'title': 'T', 'mode': 'guided', 'status': 'in_progress', 'step': 'Step 5 of 9 · Generation', 'citationStyle': 'harvard', 'wordCount': 3, 'updatedAt': '2026-11-22 10:00:00+00', 'snippet': ''});
    expect(e.style, 'Harvard');
    expect(e.progress, closeTo(5 / 9, .001));
    expect(e.lockedElsewhere, isFalse);
    expect(newDocumentId(), matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')));
  });

  test('a draft goes to the shelf and comes back as it was; Doc Oct essays open at the Editor', () {
    final d = GuidedDraft(instructions: 'Pagan', step: GuidedStep.format, documentId: 'a1', updatedAt: DateTime(2026));
    expect(draftProgress(d), (status: 'in_progress', step: 'Step 4 of 9 · Format'));
    final state = guidedState(d);
    final back = draftFromDocument('a1', LibraryEssay.fromJson({'id': 'a1'}), jsonDecode(jsonEncode(state)) as Map<String, dynamic>);
    expect(back.step, GuidedStep.format);
    expect(back.documentId, 'a1');

    final doc = draftFromDocument('c3', LibraryEssay.fromJson({'id': 'c3', 'title': 'Climate'}), _Shelf.docOctState.cast<String, dynamic>());
    expect(doc.step, GuidedStep.editor);
    expect(doc.config!.citationStyle, 'APA');
    expect(doc.format!.studentName, 'Kaung Myat San');
    expect(doc.format!.essayDate, 'November 22 2026');
    expect(doc.essay!.essay, 'Each monsoon, families leave.\n\nSome stay.');
    expect(doc.essay!.bibliography, startsWith('Brakenridge'));
    expect(doc.document!.delta.single['insert'], 'Each monsoon, families leave.\nSome stay.\n');
  });

  test('a saved draft is pushed with the holder, then held; a refusal stops saving', () async {
    final shelf = _Shelf();
    final api = _api(shelf);
    final session = EssaySession(api, holder: 'me', device: 'a phone');
    addTearDown(session.dispose);
    final sync = LibrarySync(api, session);
    sync.push(GuidedDraft(instructions: 'x', documentId: 'a1', updatedAt: DateTime(2026)));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    final saved = shelf.bodies['POST /api/v1/essays']!.single;
    expect(saved['holder'], 'me');
    expect(saved['mode'], 'guided');
    expect(saved['step'], 'Step 1 of 9 · Instructions');
    expect(shelf.lockedBy, 'me');
    expect(session.state, EssayLockState.holding);

    shelf.saveRefused = true;
    sync.push(GuidedDraft(instructions: 'y', documentId: 'a1', updatedAt: DateTime(2026)));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(session.lost, isTrue);
    expect(session.lostMessage, 'This essay is being edited in Essays on a Mac.');
    final before = shelf.calls.length;
    sync.push(GuidedDraft(instructions: 'z', documentId: 'a1', updatedAt: DateTime(2026)));
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(shelf.calls.length, before, reason: 'nothing more is saved once lost');

    await session.release();
    expect(shelf.calls.last, isNot(contains('DELETE')), reason: 'a lost lock is not ours to free');
  });

  testWidgets('the shelf: pick up, in progress, finished, locked', (tester) async {
    await _pump(tester);
    expect(find.text('Library'), findsOneWidget);
    expect(find.text('3 essays · 2 in progress'), findsOneWidget);
    expect(find.text('Pick up where you left off'), findsOneWidget);
    expect(find.text('In progress'), findsWidgets);
    expect(find.text('Finished'), findsWidgets);
    expect(find.bySemanticsLabel(RegExp(r'^Teak, trade.*locked$')), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Finished').first);
    expect(find.bySemanticsLabel(RegExp(r'^Kings and temples')), findsNothing);
    expect(find.bySemanticsLabel(RegExp(r'^Climate migration')), findsOneWidget);
  });

  testWidgets('a locked essay can be read, exported or taken over', (tester) async {
    final shelf = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel(RegExp(r'^Teak, trade.*locked$')));
    expect(find.text('Being edited in Essays on a Mac. You can still read and export it.'), findsOneWidget);
    expect(find.bySemanticsLabel('Read'), findsOneWidget);
    expect(find.bySemanticsLabel('Export'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Take over editing'));
    expect(find.text('Take over editing?'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Take over'));
    final lock = shelf.bodies['POST /api/v1/essays/b2/lock']!.last;
    expect(lock['takeOver'], isTrue);
    expect(find.text('Guided resume=1'), findsOneWidget);
    final local = (await DraftStore().load())!;
    expect(local.documentId, 'b2');
  });

  testWidgets('a finished essay changes format straight into the Editor', (tester) async {
    final shelf = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel(RegExp(r'^Climate migration')));
    expect(find.text('Change format'), findsOneWidget);
    expect(find.bySemanticsLabel('Keep writing in Guided Generation'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Change to MLA'));
    expect(shelf.calls, contains('GET /api/v1/essays/c3'));
    final local = (await DraftStore().load())!;
    expect(local.document!.style, 'MLA');
    expect(local.step, GuidedStep.editor);
    expect(find.text('Guided resume=1'), findsOneWidget);
  });

  testWidgets('deleting asks first, then the essay leaves the shelf', (tester) async {
    final shelf = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel(RegExp(r'^Climate migration')));
    await _tap(tester, find.bySemanticsLabel('Delete'));
    expect(find.text('Delete this essay?'), findsOneWidget);
    await _tap(tester, find.widgetWithText(FilledButton, 'Delete essay'));
    expect(shelf.calls, contains('DELETE /api/v1/essays/c3'));
    expect(find.bySemanticsLabel(RegExp(r'^Climate migration')), findsNothing);
  });

  testWidgets('an empty shelf invites the first essay', (tester) async {
    await _pump(tester, shelf: _Shelf()..essays = []);
    expect(find.text('Your essays will gather here'), findsOneWidget);
    expect(find.bySemanticsLabel('Start in Guided Generation'), findsOneWidget);
  });
}
