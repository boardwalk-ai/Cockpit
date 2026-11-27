import 'dart:convert';
import 'dart:ui' show Tristate;

import 'package:doc_oct/doc_oct.dart' show IndentedText;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/editor_page.dart';
import 'package:guided_generation/src/generation_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show GenServer, settle, still;

const _essay = 'The temples rose (UNESCO, 2019).\n\nKings built them for merit.';

GuidedDraft _draft({GuidedStep step = GuidedStep.editor}) => GuidedDraft(
      instructions: 'Bagan',
      outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Temples', selected: true)],
      step: step,
      config: const GuidedConfig(
        citationStyle: 'APA',
        sources: [
          GuidedSource({
            'url': 'https://whc.unesco.org/bagan',
            'title': 'Bagan',
            'author': 'UNESCO',
            'publishedYear': '2019',
            'publisher': 'World Heritage Centre',
            'fullContent': 'Temples',
            'status': 'scraped',
          }),
        ],
      ),
      format: const GuidedFormat(finalEssayTitle: 'Kings and Temples', studentName: 'Kaung Myat San', courseInfo: 'HIST 210', essayDate: 'November 22 2026'),
      essay: const GuidedEssay(essay: _essay, bibliography: 'UNESCO. (2019). Bagan. World Heritage Centre.', words: 1000),
      updatedAt: DateTime(2026, 11, 22),
    );

Future<GenServer> _pump(WidgetTester tester, {GuidedDraft? draft, GenServer? server}) async {
  tester.view.physicalSize = const Size(430, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode((draft ?? _draft()).toJson())});
  final s = server ?? GenServer();
  final host = GuidedHost(
    apiBase: 'https://api.test/api',
    idToken: () async => 'tok',
    account: ValueNotifier(const GuidedAccount(name: 'Ada', credits: 1040)),
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: s.client())),
    ],
    child: still(const GuidedEditorPage()),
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

Future<GuidedDraft> _saved() async => (await DraftStore().load())!;

Finder _text(String s) => find.textContaining(s, findRichText: true);

/// A reference entry (Doc Oct paints them with a hanging indent).
Finder _reference(String start) => find.byWidgetPredicate((w) => w is IndentedText && w.text.startsWith(start));

bool _selected(WidgetTester tester, String label) =>
    tester.getSemantics(find.bySemanticsLabel(label)).flagsCollection.isSelected == Tristate.isTrue;

void main() {
  test('the first document: paragraphs as lines, in the essay\'s style', () {
    final d = GuidedDocument.start('One.\r\n\r\n  \nTwo.\n', 'MLA');
    expect(d.delta, [
      {'insert': 'One.\nTwo.\n'},
    ]);
    expect(d.style, 'MLA');
    expect(d.citationsBehind, isFalse);
    expect(GuidedDocument.start('x', 'None').style, 'APA');
    expect(GuidedDocument.start('x', 'None').copyWith(style: 'MLA').citationsBehind, isFalse, reason: 'no citations to change');
    expect(titlePageDate('November 22 2026'), 'November 22, 2026');
  });

  test("references: Lucas's list in his style, the sources formatted in another", () {
    const sources = [
      GuidedSource({'url': 'u', 'title': 'Zeta', 'author': 'Zaw'}),
      GuidedSource({'url': 'u', 'title': 'Alpha', 'author': 'Aung'}),
    ];
    expect(referenceEntries(style: 'APA', writtenStyle: 'APA', bibliography: 'A.\n\nB.', sources: sources), ['A.', 'B.']);
    final mla = referenceEntries(style: 'MLA', writtenStyle: 'APA', bibliography: 'A.', sources: sources);
    expect(mla.first, startsWith('Aung'), reason: 'alphabetical');
    final ieee = referenceEntries(style: 'IEEE', writtenStyle: 'APA', bibliography: 'A.', sources: sources);
    expect(ieee.first, contains('Zaw'), reason: 'IEEE keeps order');
    expect(editorSections('MLA'), ['Essay', 'Works Cited']);
  });

  test('new essay text starts the document afresh', () {
    final d = _draft().copyWith(document: GuidedDocument.start(_essay, 'APA'));
    expect(d.copyWith(clearDocument: true).document, isNull);
    expect(GuidedDraft.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>).document!.delta, d.document!.delta);
  });

  testWidgets("opens laid out in Lucas's style, from Doc Oct's formatter", (tester) async {
    await _pump(tester);
    expect(find.text('Step 8 of 9'), findsOneWidget);
    expect(_selected(tester, 'APA style'), isTrue);
    expect(_text('Kings and Temples'), findsWidgets);
    expect(_text('Kaung Myat San'), findsOneWidget);
    expect(_text('November 22, 2026'), findsOneWidget);
    expect(_text('The temples rose (UNESCO, 2019).'), findsOneWidget);
    expect(_reference('UNESCO. (2019). Bagan. World Heritage Centre.'), findsOneWidget);
    expect(find.text('Abstract'), findsNothing, reason: 'no abstract page in a guided essay');
    final saved = (await _saved()).document!;
    expect(saved.style, 'APA');
    expect(saved.delta.single['insert'], 'The temples rose (UNESCO, 2019).\nKings built them for merit.\n');
  });

  testWidgets('switching style re-lays the pages; citations are updated on request', (tester) async {
    final server = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('MLA style'));
    expect(_selected(tester, 'MLA style'), isTrue);
    expect((await _saved()).document!.style, 'MLA');
    expect(_text('Works Cited'), findsOneWidget);
    expect(_reference('UNESCO. (2019). Bagan.'), findsNothing, reason: 'references now come from the sources, in MLA');
    expect(_reference('UNESCO'), findsOneWidget);
    expect(find.text('Laid out in MLA. Citations in the text are still APA.'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Update citations'));
    final req = server.of('/v1/guided/recite').single;
    expect(req['from'], 'APA');
    expect(req['to'], 'MLA');
    expect(req['essay'], 'The temples rose (UNESCO, 2019).\nKings built them for merit.\n');
    expect((req['sources'] as List).single['author'], 'UNESCO');

    expect(_text('The temples rose (UNESCO 4).'), findsOneWidget);
    expect(find.text('Citations updated to MLA (1 change).'), findsOneWidget);
    expect(find.textContaining('Citations in the text are still'), findsNothing);
    final d = await _saved();
    expect(d.document!.citationsStyle, 'MLA');
    expect(d.essay!.essay, 'The temples rose (UNESCO 4).\n\nKings built them for merit.');
  });

  testWidgets('a failed citation update says so and changes nothing', (tester) async {
    final server = GenServer()..reciteFails = true;
    await _pump(tester, server: server);
    await _tap(tester, find.bySemanticsLabel('MLA style'));
    await _tap(tester, find.bySemanticsLabel('Update citations'));
    expect(find.text("The citations couldn't be updated just now."), findsOneWidget);
    expect(_text('(UNESCO, 2019)'), findsOneWidget);
    expect((await _saved()).document!.citationsStyle, 'APA');
  });

  testWidgets('edit text full width with the text tools, then back to the pages', (tester) async {
    await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Edit text'));
    for (final t in ['Bold', 'Italic', 'Underline', 'Strikethrough', 'Bulleted list', 'Numbered list', 'Increase indent', 'Clear formatting', 'Undo', 'Done']) {
      expect(find.bySemanticsLabel(t), findsOneWidget, reason: t);
    }
    expect(find.bySemanticsLabel('APA style'), findsNothing, reason: 'the pages are put away while editing');
    await _tap(tester, find.bySemanticsLabel('Bold'));
    expect(tester.getSemantics(find.bySemanticsLabel('Bold')).flagsCollection.isToggled, Tristate.isTrue);
    await _tap(tester, find.bySemanticsLabel('Done'));
    expect(find.bySemanticsLabel('APA style'), findsOneWidget);
  });

  testWidgets('the pages sheet lists the sections; Export saves the step', (tester) async {
    await _pump(tester);
    await _tap(tester, find.byTooltip('Pages'));
    for (final s in ['Title page', 'Essay', 'References']) {
      expect(find.widgetWithText(ListTile, s), findsOneWidget, reason: s);
    }
    await _tap(tester, find.widgetWithText(ListTile, 'References'));
    expect(find.widgetWithText(ListTile, 'Title page'), findsNothing, reason: 'the sheet closes and the view moves');

    await _tap(tester, find.bySemanticsLabel('Export'));
    expect((await _saved()).step, GuidedStep.export);
    expect(find.text('Ready to submit'), findsOneWidget, reason: 'Export opens');
    await tester.pump(const Duration(seconds: 3));
  });
}
