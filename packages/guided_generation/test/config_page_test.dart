import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/fieldwork_flow.dart';
import 'package:guided_generation/src/image_flow.dart';
import 'package:guided_generation/src/pdf_flow.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The step 3 endpoints on a fake server.
class _Server {
  final calls = <String, List<Map<String, dynamic>>>{};
  bool scrapeFails = false;

  List<Map<String, dynamic>> of(String path) => calls[path] ?? const [];

  http.Client client() => MockClient.streaming((r, body) async {
        final path = r.url.path.replaceFirst('/api', '');
        final b = jsonDecode(await body.bytesToString()) as Map<String, dynamic>;
        (calls[path] ??= []).add(b);
        http.StreamedResponse json(Object v, [int code = 200]) =>
            http.StreamedResponse(Stream.value(utf8.encode(jsonEncode(v))), code);
        switch (path) {
          case '/v1/guided/sources':
            String ev(Object v) => 'data: ${jsonEncode(v)}\n\n';
            return http.StreamedResponse(
              Stream.fromIterable([
                ev({
                  'type': 'source',
                  'source': {
                    'url': 'https://whc.unesco.org/bagan',
                    'title': 'Bagan, World Heritage nomination',
                    'publisher': 'UNESCO',
                    'publishedYear': '2019',
                    'outlineIndex': 1,
                    'fullContent': 'A' * 2500,
                  },
                }),
                ev({
                  'type': 'source',
                  'source': {'url': 'https://example.org/pagan', 'title': 'Pagan', 'fullContent': 'Kings'},
                }),
                ev({'type': 'done', 'count': 2}),
              ].map(utf8.encode)),
              200,
            );
          case '/v1/guided/scrape':
            if (scrapeFails) return json({'error': "That page couldn't be read."}, 502);
            return json({'url': b['url'], 'title': 'A typed link', 'publisher': 'Example', 'fullContent': 'Body'});
          case '/v1/guided/spoonie':
            if (b['task'] == 'OCR_EXTRACT') return json({'extracted_text': 'Text read from the page'});
            return json({'citation': 'Spoonie (${b['task']}) citation'});
          case '/v1/guided/charge':
            return json({'success': true});
        }
        return json({'error': 'nope'}, 404);
      });
}

const _analysis = Analysis(analysis: 'a', essayTopic: 'The temples of Bagan', essayType: 'Informative', scope: 's', structure: 'x');

Future<_Server> _pump(WidgetTester tester, {GuidedConfig? config, int credits = 12400, Widget? page}) async {
  tester.view.physicalSize = const Size(430, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final draft = GuidedDraft(
    instructions: 'Bagan',
    analysis: _analysis,
    outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Four thousand temples', selected: true)],
    step: GuidedStep.configuration,
    config: config,
    updatedAt: DateTime(2026, 11, 22),
  );
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode(draft.toJson())});
  final server = _Server();
  final host = GuidedHost(
    apiBase: 'https://api.test/api',
    idToken: () async => 'tok',
    account: ValueNotifier(GuidedAccount(name: 'Ada', credits: credits)),
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: server.client())),
    ],
    child: MaterialApp(home: page ?? const GuidedConfigPage()),
  ));
  await tester.pumpAndSettle();
  return server;
}

Future<void> _tap(WidgetTester tester, Finder f) async {
  await tester.ensureVisible(f);
  await tester.pumpAndSettle();
  await tester.tap(f);
  await tester.pumpAndSettle();
}

Future<GuidedDraft> _saved() async => (await DraftStore().load())!;

void main() {
  testWidgets('length, style and tone are kept; too long for the balance says so', (tester) async {
    await _pump(tester, credits: 120);
    expect(find.text('Configuration'), findsOneWidget);
    expect(find.text('Step 3 of 9'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('1500 words'));
    expect(find.text('Shape the draft to fit your current balance'), findsOneWidget);
    await _tap(tester, find.text('Got it'));

    await _tap(tester, find.text('MLA'));
    await _tap(tester, find.text('Persuasive'));
    final c = (await _saved()).config!;
    expect(c.wordCount, 1500);
    expect(c.citationStyle, 'MLA');
    expect(c.tone, 'Persuasive');

    await _tap(tester, find.text('Custom'));
    await tester.enterText(find.widgetWithText(TextField, 'Custom word count'), '5000');
    await tester.pumpAndSettle();
    expect(find.text('2000'), findsOneWidget, reason: 'capped like the web');
    await _tap(tester, find.text('Got it'));
  });

  testWidgets('Alvin streams sources in; details show the page a thousand characters at a time', (tester) async {
    final server = await _pump(tester);
    await _tap(tester, find.text('Let AI find sources'));
    expect(server.of('/v1/guided/sources').single['essayTopic'], 'The temples of Bagan');
    expect((server.of('/v1/guided/sources').single['outlines'] as List).single['title'], 'Four thousand temples');
    expect(find.text('Bagan, World Heritage nomination'), findsOneWidget);
    expect(find.text('Matches with Outline 1: Four thousand temples'), findsOneWidget);
    expect(find.text('2 sources'), findsOneWidget);

    await _tap(tester, find.text('Bagan, World Heritage nomination'));
    expect(find.text('Source data'), findsOneWidget);
    expect(find.text('https://whc.unesco.org/bagan'), findsOneWidget);
    expect(find.text('Page 1 of 3'), findsOneWidget);
    await _tap(tester, find.text('Next'));
    expect(find.text('Page 2 of 3'), findsOneWidget);
  });

  testWidgets('a typed link is read; one that fails can be filled in by hand', (tester) async {
    final server = await _pump(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Add a source'), 'https://example.org/typed');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('A typed link'), findsOneWidget);

    server.scrapeFails = true;
    await tester.enterText(find.widgetWithText(TextField, 'Add another source'), 'https://example.org/broken');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('We tried our best getting information from the following source:'), findsOneWidget);
    await _tap(tester, find.text('Save'));
    expect(find.text('Paste the source text to keep it'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Content'), 'What the page says');
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'Broken page');
    await _tap(tester, find.text('Save'));
    final broken = (await _saved()).config!.sources.firstWhere((s) => s.url == 'https://example.org/broken');
    expect(broken.status, 'scraped');
    expect(broken.fullContent, 'What the page says');
  });

  testWidgets('continue charges only new sources, once', (tester) async {
    final server = await _pump(tester);
    await _tap(tester, find.text('Let AI find sources'));
    await _tap(tester, find.bySemanticsLabel('Continue'));
    expect(server.of('/v1/guided/charge').single['amount'], 2);
    expect(server.of('/v1/guided/charge').single['creditType'], 'source');
    var d = await _saved();
    expect(d.step, GuidedStep.format);
    expect(d.config!.chargedSourceCounts['Octopilot Search'], 2);
    expect(d.config!.selectedSourceCount, 2);
    expect(find.text('Format your essay'), findsOneWidget, reason: 'Format opens next');

    // Back, and again: nothing new to pay for.
    await _tap(tester, find.byTooltip('Back').last);
    expect(find.text('Configuration'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Continue'));
    expect(server.of('/v1/guided/charge'), hasLength(1));
    d = await _saved();
    expect(d.step, GuidedStep.format);
  });

  testWidgets('no sources asks first', (tester) async {
    final server = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Continue'));
    expect(find.text('Are you sure you want to proceed without sources?'), findsOneWidget);
    await _tap(tester, find.text('Add sources'));
    expect((await _saved()).step, GuidedStep.configuration);
    await _tap(tester, find.bySemanticsLabel('Continue'));
    await _tap(tester, find.text('Continue without sources'));
    expect((await _saved()).step, GuidedStep.format);
    expect(server.of('/v1/guided/charge'), isEmpty);
  });

  testWidgets('fieldwork: asked once about the style, required fields, Spoonie cites it', (tester) async {
    final server = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Fieldwork Mode, 0 sources'));
    expect(find.text('No fieldwork logged yet'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Add new entry'));
    expect(find.text('Are you sure you want to add manual sources in APA format?'), findsOneWidget);
    await _tap(tester, find.text('Yes, continue'));
    expect(find.text('New fieldwork entry'), findsOneWidget);

    await _tap(tester, find.text('Google Forms, questionnaires, structured polls'));
    await _tap(tester, find.text('Interview'));
    expect(find.text('Interviewee'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Save entry'));
    expect(find.text('Title / topic, date conducted, and method summary are required.'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Title / topic *'), 'Talking to temple guides');
    await tester.enterText(find.widgetWithText(TextField, 'Method summary *'), 'Three interviews in Old Bagan');
    await tester.enterText(find.widgetWithText(TextField, 'Interviewee'), 'Ko Aung');
    await _tap(tester, find.text('Pick a date'));
    await _tap(tester, find.text('OK'));
    await _tap(tester, find.bySemanticsLabel('Save entry'));

    final spoonie = server.of('/v1/guided/spoonie').single;
    expect(spoonie['task'], 'FIELDWORK_CITATION');
    expect((spoonie['input'] as Map)['researchType'], 'Interview');
    expect(((spoonie['input'] as Map)['customFields'] as Map)['Interviewee'], 'Ko Aung');
    expect(find.text('Talking to temple guides'), findsOneWidget);
    expect(find.text('1 sources'), findsOneWidget);
    final f = (await _saved()).config!.sources.single;
    expect(f.kind, 'fieldwork');
    expect(f.fieldworkMeta!['citationPreview'], 'Spoonie (FIELDWORK_CITATION) citation');

    // A second entry isn't asked about again.
    await _tap(tester, find.bySemanticsLabel('Add new entry'));
    expect(find.text('New fieldwork entry'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a PDF: pages, what it is, then the text and the citation', (tester) async {
    GuidedSource? made;
    final server = await _pump(
      tester,
      page: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => made = await Navigator.of(context).push<GuidedSource>(MaterialPageRoute(
                builder: (_) => const PdfSourcePage(fileName: 'Pagan.pdf', pageCount: 3, pages: ['One', 'Two', 'Three'], citationStyle: 'APA'),
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await _tap(tester, find.text('open'));
    expect(find.text('Pagan.pdf'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Review pages'));
    expect(find.text('Journal name or publisher is required.'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Publication year *'), '1985');
    await tester.enterText(find.widgetWithText(TextField, 'Publisher'), 'University of Hawaii Press');
    await tester.enterText(find.widgetWithText(TextField, 'Last name'), 'Aung-Thwin');
    await _tap(tester, find.bySemanticsLabel('Review pages'));
    expect(find.text('Spoonie (CITATION_PREVIEW) citation'), findsOneWidget);
    final input = server.of('/v1/guided/spoonie').single['input'] as Map;
    expect(input['pageRange'], '1-3');
    expect(input['publisher'], 'University of Hawaii Press');

    await tester.enterText(find.widgetWithText(TextField, 'Page 1'), 'One, fixed');
    await _tap(tester, find.text('Next'));
    expect(find.widgetWithText(TextField, 'Page 2'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Save source'));
    expect(made!.kind, 'pdf');
    expect(made!.url, 'pdf://Pagan.pdf#pages=1-3');
    expect(made!.fullContent, 'One, fixed\n\nTwo\n\nThree');
    expect(made!.author, 'Aung-Thwin');
    expect(made!.pdfMeta!['citationPreview'], 'Spoonie (CITATION_PREVIEW) citation');
  });

  testWidgets('photos: read text into the buffer, confirm it, cite, save', (tester) async {
    GuidedSource? made;
    final png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==');
    final server = await _pump(
      tester,
      page: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => made = await Navigator.of(context).push<GuidedSource>(MaterialPageRoute(
                builder: (_) => ImageSourcePage(photos: [SourcePhoto('page.png', png, 'image/png')], citationStyle: 'MLA'),
              )),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    );
    await _tap(tester, find.text('open'));
    await _tap(tester, find.bySemanticsLabel('Next'));
    expect(find.text('Confirm some text into the final snippet first.'), findsOneWidget);

    await _tap(tester, find.text('Extract text'));
    expect((server.of('/v1/guided/spoonie').single['input'] as Map)['imageDataUrl'], startsWith('data:image/png;base64,'));
    expect(find.text('Text read from the page'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Confirm into the final snippet'));
    expect(find.text('Every photo has been read.'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Next'));
    expect(find.text('Citation builder'), findsOneWidget);
    await _tap(tester, find.text('Journal'));
    await tester.enterText(find.widgetWithText(TextField, 'Article title'), 'Temple murals');
    await _tap(tester, find.text('Ask Spoonie · MLA'));
    await _tap(tester, find.bySemanticsLabel('Next'));
    expect(find.text('Review before saving'), findsOneWidget);
    await _tap(tester, find.bySemanticsLabel('Save source'));
    expect(made!.kind, 'image');
    expect(made!.fullContent, 'Text read from the page');
    expect(made!.imageMeta!['citationKind'], 'journal');
    expect(made!.imageMeta!['imageCount'], 1);
    expect((made!.imageMeta!['citationData'] as Map)['articleTitle'], 'Temple murals');
  });

  group('the web rules', () {
    test('credits are a tenth of the words', () {
      expect(creditsFromWords(1500), 150);
      expect(creditsFromWords(4), 1);
      expect(creditsFromWords(0), 0);
    });

    test('tabs count their own sources', () {
      final all = [
        GuidedSource.empty(),
        const GuidedSource({'url': 'https://a', 'status': 'scraped'}),
        const GuidedSource({'url': 'pdf://x', 'status': 'scraped', 'manualSourceType': 'pdf'}),
        const GuidedSource({'url': 'image://y', 'status': 'scraped', 'manualSourceType': 'image'}),
        const GuidedSource({'url': 'fieldwork://z', 'status': 'scraped', 'manualSourceType': 'fieldwork'}),
      ];
      expect(GuidedSource.countFor('Octopilot Search', all), 1);
      expect(GuidedSource.countFor('Use My Source', all), 2);
      expect(GuidedSource.countFor('Fieldwork Mode', all), 1);
    });

    test('template references match the web', () {
      const s = GuidedSource({'url': 'https://u', 'title': 'Pagan', 'author': 'Michael Aung-Thwin', 'publishedYear': 'c. 1985', 'publisher': 'UHP'});
      expect(formatReference('APA', s, 1), 'Aung-Thwin. (1985). Pagan. UHP. https://u');
      expect(formatReference('IEEE', s, 2), '[2] Michael Aung-Thwin, "Pagan," UHP, 1985. [Online]. Available: https://u');
      expect(formatReference('Harvard', s, 1), 'Aung-Thwin, 1985. Pagan. UHP. Available at: https://u');
      expect(formatReference('None', const GuidedSource({'url': ''}), 1), 'Unknown. Untitled Source.');
    });

    test('settings survive a round trip', () {
      final c = GuidedConfig(
        wordCount: 750,
        custom: true,
        citationStyle: 'IEEE',
        sources: const [GuidedSource({'url': 'https://a', 'status': 'scraped'})],
        specifyKeywords: true,
        keywords: 'Pagan, stupa',
        chargedSourceCounts: const {'Octopilot Search': 1},
      );
      final back = GuidedConfig.fromJson(jsonDecode(jsonEncode(c.toJson())) as Map<String, dynamic>);
      expect(back.wordCount, 750);
      expect(back.custom, isTrue);
      expect(back.citationStyle, 'IEEE');
      expect(back.sources.single.url, 'https://a');
      expect(back.keywords, 'Pagan, stupa');
      expect(back.chargedSourceCounts['Octopilot Search'], 1);
    });
  });

  test('fieldwork has the web\'s nine types', () {
    expect(fieldworkTypes.map((t) => t.label), [
      'Survey',
      'Interview',
      'Observation',
      'Lab Experiment',
      'Case Study',
      'Content Analysis',
      'Action Research',
      'Fieldwork Project',
      'Creative-Based Research',
    ]);
    expect(FieldworkPage, isNotNull);
  });
}
