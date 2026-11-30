import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/generation_models.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Zuly and Lucas on a fake server.
class GenServer {
  final calls = <String, List<Map<String, dynamic>>>{};
  bool fails = false;
  bool chargeFails = false;
  bool gradeFails = false;
  bool humanizeFails = false;
  bool reciteFails = false;

  List<Map<String, dynamic>> of(String path) => calls[path] ?? const [];

  http.Client client() => MockClient.streaming((r, body) async {
        final path = r.url.path.replaceFirst('/api', '');
        final b = jsonDecode(await body.bytesToString()) as Map<String, dynamic>;
        (calls[path] ??= []).add(b);
        http.StreamedResponse json(Object v, [int code = 200]) =>
            http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(v))), code);
        String ev(Object v) => 'data: ${jsonEncode(v)}\n\n';
        switch (path) {
          case '/v1/guided/generate':
            final sources = b['sources'] as List;
            return http.StreamedResponse(
              Stream.fromIterable([
                for (final (i, s) in sources.indexed)
                  if ((s as Map)['compacted'] == null) ...[
                    ev({'type': 'compacting', 'index': i, 'total': sources.length}),
                    ev({'type': 'compacted', 'index': i, 'content': 'Zuly read ${s['title']}'}),
                  ],
                ev({'type': 'delta', 'text': 'Rising from the plain, '}),
                ev({'type': 'delta', 'text': 'two thousand temples remain.'}),
                if (fails)
                  ev({'type': 'error', 'message': 'The writer stopped before the essay was finished. No OctoCredits were taken.'})
                else
                  ev({'type': 'essay', 'essay': 'Rising from the plain, two thousand temples remain.', 'bibliography': 'UNESCO. (2019).'}),
              ].map(utf8.encode)),
              200,
            );
          case '/v1/guided/humanize':
            if (humanizeFails) return json({'error': 'StealthGPT API error: 503'}, 502);
            return json({'result': 'A plain of temples, told by a person.'});
          case '/v1/guided/recite':
            if (reciteFails) return json({'error': 'nope'}, 502);
            return json({
              'replacements': [
                {'find': '(UNESCO, 2019)', 'replace': '(UNESCO 4)'},
              ],
            });
          case '/v1/guided/grade':
            if (gradeFails) return json({'error': 'nope'}, 502);
            return json({
              'criteria': [
                {'name': 'Thesis', 'score': 9, 'maxPoints': 10, 'feedback': 'Clear and arguable.'},
                {'name': 'Evidence', 'score': 7.2, 'maxPoints': null, 'feedback': 'Use one more source.'},
              ],
              'overallPercentage': 86,
              'summary': 'Strong use of sources.',
            });
          case '/v1/guided/charge':
            if (chargeFails) return json({'error': 'Couldn\'t charge your OctoCredits.'}, 402);
            return json({'success': true});
        }
        return json({'error': 'nope'}, 404);
      });
}

const _analysis = Analysis(analysis: 'a', essayTopic: 'The temples of Bagan', essayType: 'Informative', scope: 's', structure: 'x');

GuidedDraft _draft({List<GuidedSource>? sources, GuidedStep step = GuidedStep.generation}) => GuidedDraft(
      instructions: 'Bagan',
      analysis: _analysis,
      rubric: const [Criterion(name: 'Thesis', description: 'Clear.', points: 10)],
      outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Four thousand temples', description: 'Open.', selected: true)],
      step: step,
      config: GuidedConfig(
        sources: sources ??
            const [
              GuidedSource({'url': 'https://whc.unesco.org/bagan', 'title': 'Bagan', 'publisher': 'UNESCO', 'fullContent': 'Temples', 'status': 'scraped'}),
              GuidedSource({'url': 'https://x.org/empty', 'status': 'scraped', 'fullContent': ''}),
              GuidedSource({'url': '', 'manualSourceType': 'fieldwork', 'status': 'scraped', 'fieldworkMeta': {'title': 'Survey'}}),
            ],
      ),
      updatedAt: DateTime(2026, 11, 22),
    );

/// Animations off: the crawl shows text at once and nothing repeats.
Widget still(Widget child) => MaterialApp(
      builder: (c, w) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: w!),
      home: child,
    );

/// The stream crosses real async (platform messages), so let it run.
Future<void> settle(WidgetTester tester) async {
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
    await tester.pumpAndSettle();
  }
}

Future<GenServer> _pump(WidgetTester tester, {GuidedDraft? draft, int credits = 1240, GenServer? server}) async {
  tester.view.physicalSize = const Size(430, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode((draft ?? _draft()).toJson())});
  final s = server ?? GenServer();
  final host = GuidedHost(
    apiBase: 'https://api.test/api',
    idToken: () async => 'tok',
    account: ValueNotifier(GuidedAccount(name: 'Ada', credits: credits)),
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: s.client())),
    ],
    child: still(const GuidedGenerationPage()),
  ));
  await settle(tester);
  return s;
}

Future<GuidedDraft> _saved() async => (await DraftStore().load())!;

void main() {
  test('OctoCredits follow the web pricing', () {
    expect(octoCharge(wordsGenerated: 1000), 100);
    expect(octoCharge(wordsGenerated: 2000), 100);
    expect(octoCharge(wordsHumanized: 6000), 200);
    expect(octoCharge(sources: 100), 200);
    expect(octoCharge(), 100);
  });

  test('Zuly reads sources the way the web builds them', () {
    final pdf = compactionInput(const GuidedSource({
      'title': 'Pagan',
      'author': 'Luce',
      'manualSourceType': 'pdf',
      'pdfMeta': {'startPage': 2, 'endPage': 3, 'pages': ['one', 'two', 'three'], 'documentTitle': 'Old Burma', 'publicationYear': '1969'},
    }));
    expect(pdf.kind, 'pdf');
    expect(pdf.title, 'Old Burma');
    expect(pdf.content, 'Source Type: PDF excerpt\nDocument Title: Old Burma\nAuthor(s): Luce\nPublication Year: 1969\n'
        'Publisher / Journal: Unknown\nSelected Pages: 2-3\nSelected Text:\ntwo\n\nthree');

    final field = compactionInput(const GuidedSource({
      'manualSourceType': 'fieldwork',
      'fieldworkMeta': {'title': 'Survey', 'researchType': 'Interview', 'customFields': {'Questions': '5', 'Blank': ' '}, 'methodSummary': 'Asked.'},
    }));
    expect(field.content, startsWith('Source Type: Primary fieldwork entry\nResearch Type: Interview\nTitle / Topic: Survey\n'));
    expect(field.content, contains('Participants / Subjects: Unknown\nQuestions: 5\nMethod Summary:\nAsked.\nKey Findings:\n'));

    final link = compactionInput(const GuidedSource({'url': 'u', 'title': 'Bagan', 'fullContent': 'Temples'}));
    expect(link, (kind: 'search', title: 'Bagan', content: 'Source Type: Search / web source\n\nTemples'));
  });

  testWidgets('Zuly, then Lucas: the essay rolls in, credits are taken once it is done', (tester) async {
    final server = await _pump(tester);
    final req = server.of('/v1/guided/generate').single;
    expect(req['wordCount'], 1000);
    expect(req['essayTopic'], 'The temples of Bagan');
    expect(req['citationStyle'], 'APA');
    expect((req['outlines'] as List).single, {'type': 'Introduction', 'title': 'Four thousand temples', 'description': 'Open.'});
    expect((req['rubric'] as List).single['points'], 10);
    final sources = req['sources'] as List;
    expect(sources, hasLength(1), reason: "only the chosen tab's sources that were read");
    expect(sources.single['kind'], 'search');

    expect(find.text('Generation complete'), findsOneWidget);
    expect(find.textContaining('two thousand temples remain.'), findsOneWidget);
    expect(find.text('Continue to Preview'), findsOneWidget);
    expect(find.text('100% complete'), findsOneWidget);

    final charge = server.of('/v1/guided/charge').single;
    expect(charge['creditType'], 'word');
    expect(charge['amount'], 100);
    final d = await _saved();
    expect(d.step, GuidedStep.preview);
    expect(d.essay!.essay, 'Rising from the plain, two thousand temples remain.');
    expect(d.essay!.bibliography, 'UNESCO. (2019).');
    expect(d.config!.sources.first.json['compactedContent'], 'Zuly read Bagan');
  });

  testWidgets('a failure takes nothing; trying again skips sources Zuly has read', (tester) async {
    final server = GenServer()..fails = true;
    await _pump(tester, server: server);
    expect(find.text('Generation failed'), findsOneWidget);
    expect(find.text('The writer stopped before the essay was finished. No OctoCredits were taken.'), findsOneWidget);
    expect(server.of('/v1/guided/charge'), isEmpty);
    expect((await _saved()).step, GuidedStep.generation);

    server.fails = false;
    await tester.tap(find.bySemanticsLabel('Try again'));
    await settle(tester);
    final again = server.of('/v1/guided/generate').last['sources'] as List;
    expect(again.single['compacted'], 'Zuly read Bagan');
    expect(find.text('Generation complete'), findsOneWidget);
    expect(server.of('/v1/guided/charge'), hasLength(1));
  });

  testWidgets('a failed charge is tried again without writing the essay twice', (tester) async {
    final server = GenServer()..chargeFails = true;
    await _pump(tester, server: server);
    expect(find.text('Generation failed'), findsOneWidget);
    expect(find.text("Couldn't charge your OctoCredits."), findsOneWidget);
    final key = server.of('/v1/guided/charge').single['idempotencyKey'];

    server.chargeFails = false;
    await tester.tap(find.bySemanticsLabel('Try again'));
    await settle(tester);
    expect(server.of('/v1/guided/generate'), hasLength(1));
    expect(server.of('/v1/guided/charge').last['idempotencyKey'], key, reason: 'same charge, not a second one');
    expect((await _saved()).step, GuidedStep.preview);
  });

  testWidgets('not enough credits says so before writing anything', (tester) async {
    final server = await _pump(tester, credits: 40);
    expect(find.text('Generating costs 100 OctoCredits, but you only have 40.'), findsOneWidget);
    expect(server.of('/v1/guided/generate'), isEmpty);
  });

  testWidgets('once the essay has rolled in, Preview opens', (tester) async {
    await _pump(tester);
    expect(find.text('Generation complete'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 1000));
    await tester.pumpAndSettle();
    expect(find.text('Essay details'), findsOneWidget);
    expect(find.text('Step 6 of 9'), findsOneWidget);
  });

  testWidgets('an essay already written is shown, not written again', (tester) async {
    final done = _draft(step: GuidedStep.preview).copyWith(essay: const GuidedEssay(essay: 'Kept essay.', bibliography: '', words: 1000));
    final server = await _pump(tester, draft: done);
    expect(server.of('/v1/guided/generate'), isEmpty);
    expect(find.text('Kept essay.'), findsOneWidget);
    expect(find.text('Generation complete'), findsOneWidget);
  });
}
