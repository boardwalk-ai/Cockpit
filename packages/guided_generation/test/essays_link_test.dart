import 'dart:convert';

import 'package:doc_oct/doc_oct.dart' as doc;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/library/essays_bridge.dart';
import 'package:guided_generation/src/library/library_api.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show settle;

/// Essays (GhostWriter), faked: its projects and documents.
class _Essays implements EssaysBridge {
  final seeded = <String, ({String title, String instruction, Map<String, dynamic> document})>{};
  final opened = <String>[];
  List<EssaysProject> list = [];
  Map<String, Map<String, dynamic>> docs = {};

  @override
  Future<List<EssaysProject>> projects() async => list;

  @override
  Future<Map<String, dynamic>> document(String projectId) async => docs[projectId] ?? const {};

  @override
  Future<void> seed(String id, {required String title, required String instruction, required Map<String, dynamic> document}) async =>
      seeded[id] = (title: title, instruction: instruction, document: document);

  @override
  void open(BuildContext context, String id) => opened.add(id);
}

/// The Library server, faked.
class _Shelf {
  final saves = <Map<String, dynamic>>[];
  final locks = <Map<String, dynamic>>[];
  final unlocks = <String>[];
  bool refuseLock = false;
  List<Map<String, dynamic>> rows = [];
  Map<String, Map<String, dynamic>> states = {};

  http.Client client() => MockClient((r) async {
        final path = r.url.path.replaceFirst('/api', '');
        final b = r.body.isEmpty ? <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
        http.Response json(Object v, [int code = 200]) => http.Response(jsonEncode(v), code, headers: {'content-type': 'application/json'});
        if (path == '/v1/library') return json({'essays': rows});
        if (path.endsWith('/lock')) {
          if (r.method == 'DELETE') {
            unlocks.add(path);
            return json({'released': true});
          }
          locks.add({...b, 'path': path});
          if (refuseLock) return json({'error': 'This essay is being edited in Guided Generation on an Android phone.'}, 423);
          return json({'lock': {'mode': b['mode'], 'device': '', 'kind': 'editor', 'expiresAt': 'x', 'mine': true}});
        }
        if (r.method == 'POST' && path == '/v1/essays') {
          saves.add(b);
          return json({'id': b['id']});
        }
        if (r.method == 'GET' && path.startsWith('/v1/essays/')) {
          final id = path.split('/').last;
          final row = rows.firstWhere((x) => x['id'] == id);
          return json({...row, 'content': jsonEncode(states[id] ?? const {})});
        }
        return json({'error': 'nope'}, 404);
      });
}

LibraryApi _api(_Shelf s) => LibraryApi(base: 'https://api.test/api', idToken: () async => 'tok', client: s.client());

Map<String, dynamic> _row(String id, {String mode = 'guided', String status = 'in_progress', String step = '', String updated = '2026-11-22 10:00:00+00', Map<String, dynamic>? lock}) => {
      'id': id,
      'title': 'Essay $id',
      'mode': mode,
      'status': status,
      'step': step,
      'citationStyle': 'apa',
      'wordCount': 500,
      'updatedAt': updated,
      'snippet': '',
      'lock': lock,
    };

/// A Guided essay closed after Generation.
GuidedDraft _guided() => GuidedDraft(
      instructions: 'Write about Bagan.',
      documentId: 'g1',
      analysis: const Analysis(analysis: 'a', essayTopic: 'The temples of Bagan', essayType: 'Informative', scope: 's', structure: 'x'),
      outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Four thousand temples', description: 'Open.', selected: true)],
      step: GuidedStep.preview,
      config: const GuidedConfig(citationStyle: 'MLA', wordCount: 1000, sources: [
        GuidedSource({'url': 'https://whc.unesco.org/bagan', 'title': 'Bagan', 'author': 'UNESCO', 'publishedYear': '2019', 'fullContent': 'T', 'status': 'scraped'}),
      ]),
      format: const GuidedFormat(finalEssayTitle: 'Kings and Temples', studentName: 'Kaung Myat San', essayDate: 'November 22 2026'),
      essay: const GuidedEssay(essay: 'The temples rose.\n\nKings built them.', bibliography: 'UNESCO. Bagan. 2019.', words: 1000),
      updatedAt: DateTime(2026, 11, 22),
    );

const _gwDoc = {
  'rev': 4,
  'style': 'apa',
  'title': 'Teak and trade',
  'fields': {'studentName': 'Aung', 'date': 'November 23, 2026'},
  'body': 'Teak shaped the economy.\n\nForests mattered.',
  'delta': [
    {'insert': 'Teak shaped the economy.\nForests mattered.\n'},
  ],
  'bibliography': 'Bryant, R. (1997). The political ecology of forestry in Burma.',
  'sources': [
    {'url': 'https://u', 'title': 'Forestry in Burma', 'author': 'Bryant', 'year': '1997'},
  ],
};

void main() {
  test('an Essays project on the shelf: Doc Oct keys, the brief, what is done and left', () {
    final p = EssaysProject.fromJson({'id': 'e1', 'title': 'Teak', 'status': 'ready', 'instruction': 'Write about teak.', 'wordCount': 6});
    final s = essaysState(p, Map<String, dynamic>.from(_gwDoc), {'draft': {'step': 'preview'}, 'kind': 'guided'});
    expect(s['kind'], 'essays');
    expect(s['v'], 3);
    expect(s['draft'], {'step': 'preview'}, reason: "another tool's keys are kept");
    expect(s['body'], 'Teak shaped the economy.\nForests mattered.');
    final src = doc.Source.fromJson((s['sources'] as List).single as Map<String, dynamic>);
    expect(src.publishedYear, '1997', reason: 'Doc Oct reads Essays sources');
    final pr = s['progress'] as Map<String, dynamic>;
    expect(pr['tool'], 'essays');
    expect(pr['done'], ['Brief', 'Draft', 'References']);
    expect(pr['todo'], isEmpty);
    expect(essaysProgress(p, true), (status: 'finished', step: ''));
    expect(essaysProgress(EssaysProject.fromJson({'id': 'x', 'status': 'writing'}), false), (status: 'in_progress', step: 'Writing…'));
  });

  test('Guided reopens its essay after Essays wrote on it: its step, with the new text', () {
    final g = guidedState(_guided());
    final p = EssaysProject.fromJson({'id': 'g1', 'title': 'Kings', 'status': 'ready'});
    final s = jsonDecode(jsonEncode(essaysState(p, Map<String, dynamic>.from(_gwDoc), g))) as Map<String, dynamic>;
    final d = draftFromDocument('g1', LibraryEssay.fromJson({'id': 'g1'}), s);
    expect(d.step, GuidedStep.preview);
    expect(d.chosen.single.title, 'Four thousand temples');
    expect(d.essay!.essay, 'Teak shaped the economy.\n\nForests mattered.');
  });

  test("Essays' agent gets a brief of where a Guided essay stands, and its text", () {
    final brief = essaysBrief(_guided());
    expect(brief, contains('Where it stands: Step 6 of 9 · Preview.'));
    expect(brief, contains('Done: Instructions, Outlines, Configuration, Format, Generation.'));
    expect(brief, contains('Left: Preview, Humanizer, Editor, Export.'));
    expect(brief, contains('The essay text is in the document'));
    expect(brief, contains('1. Introduction: Four thousand temples — Open.'));
    expect(brief, contains('1. UNESCO (2019) Bagan — https://whc.unesco.org/bagan'));
    expect(brief, contains('Citation style: MLA. Length: about 1000 words.'));
    final d = essaysDocument(_guided());
    expect(d['style'], 'mla');
    expect(d['body'], 'The temples rose.\n\nKings built them.');
    expect(d['fields'], {'studentName': 'Kaung Myat San', 'date': 'November 22, 2026'});
    expect(d['bibliography'], 'UNESCO. Bagan. 2019.');
  });

  test('changed Essays projects come onto the shelf; one held in Guided is left alone', () async {
    final shelf = _Shelf()
      ..rows = [
        _row('same', mode: 'essays', status: 'finished', updated: '2026-11-22 12:00:00+00'),
        _row('held', mode: 'essays', lock: {'mode': 'guided', 'device': 'a phone', 'kind': 'editor', 'expiresAt': 'x', 'mine': false}),
      ];
    final essays = _Essays()
      ..list = [
        EssaysProject.fromJson({'id': 'new', 'title': 'New one', 'status': 'idle', 'updatedAt': '2026-11-22T13:00:00Z'}),
        EssaysProject.fromJson({'id': 'same', 'title': 'Same', 'status': 'ready', 'updatedAt': '2026-11-22T12:00:00Z'}),
        EssaysProject.fromJson({'id': 'held', 'title': 'Held', 'status': 'ready', 'updatedAt': '2026-11-23T09:00:00Z'}),
        EssaysProject.fromJson({'id': 'run', 'title': 'Running', 'status': 'writing', 'updatedAt': '2026-11-23T09:00:00Z'}),
      ]
      ..docs = {'new': {}, 'run': Map<String, dynamic>.from(_gwDoc)};
    final api = _api(shelf);
    final n = await syncEssays(api, essays, 'me', await api.list('me'));
    expect(n, 2);
    expect(shelf.saves.map((s) => s['id']), ['new', 'run']);
    final run = shelf.saves.last;
    expect(run['mode'], 'essays');
    expect(run['step'], 'Writing…');
    expect(run['status'], 'in_progress');
    expect(run['holder'], 'me');
    final state = jsonDecode(run['content'] as String) as Map<String, dynamic>;
    expect(state['essaysProjectId'], 'run');
  });

  test('a project Essays is writing shows as locked by AI on the shelf', () {
    final e = LibraryEssay.fromJson(_row('run', mode: 'essays', step: 'Writing…'));
    expect(e.aiWriting, isTrue);
    expect(e.lockedElsewhere, isTrue);
    expect(e.effectiveLock!.worker, isTrue);
  });

  testWidgets('Library → Essays: a Guided essay is handed over with its brief, then opened', (tester) async {
    tester.view.physicalSize = const Size(430, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final shelf = _Shelf()
      ..rows = [_row('g1', step: 'Step 6 of 9 · Preview')]
      ..states = {'g1': guidedState(_guided())};
    final essays = _Essays();
    final host = GuidedHost(apiBase: 'https://api.test/api', idToken: () async => 'tok', account: ValueNotifier(null));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        guidedHostProvider.overrideWithValue(host),
        libraryApiProvider.overrideWithValue(_api(shelf)),
        essaysBridgeProvider.overrideWithValue(essays),
      ],
      child: MaterialApp.router(
        routerConfig: GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => const LibraryPage())]),
        builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: w!),
      ),
    ));
    await settle(tester);
    await tester.tap(find.bySemanticsLabel(RegExp(r'^Essay g1')));
    await settle(tester);
    expect(find.bySemanticsLabel('Keep writing in Essays'), findsOneWidget);
    await tester.tap(find.bySemanticsLabel('Keep writing in Essays'));
    await settle(tester);
    final s = essays.seeded['g1']!;
    expect(s.title, 'Kings and Temples');
    expect(s.instruction, contains('Left: Preview, Humanizer, Editor, Export.'));
    expect(s.document['body'], 'The temples rose.\n\nKings built them.');
    expect(essays.opened, ['g1']);
  });

  test('Essays holds the project it has open, and lets go when it closes', () async {
    final shelf = _Shelf()..rows = [_row('e1', mode: 'essays', status: 'finished', updated: '2026-11-23 09:00:00+00')];
    final essays = _Essays()..list = [EssaysProject.fromJson({'id': 'e1', 'title': 'T', 'status': 'ready', 'updatedAt': '2026-11-23T09:00:00Z'})];
    final api = _api(shelf);
    final session = EssaySession(api, holder: 'me', device: 'a phone');
    addTearDown(session.dispose);
    await essaysOpened(api, session, essays, 'e1');
    expect(shelf.locks.single['mode'], 'essays');
    expect(session.state, EssayLockState.holding);
    await essaysOpened(api, session, essays, null);
    expect(shelf.unlocks.single, '/v1/essays/e1/lock');
    expect(session.state, EssayLockState.none);

    shelf.refuseLock = true;
    await essaysOpened(api, session, essays, 'e1');
    expect(session.lost, isTrue, reason: 'another device has it: Essays is told');
  });
}
