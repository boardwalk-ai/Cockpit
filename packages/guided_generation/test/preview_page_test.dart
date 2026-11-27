import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/generation_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show GenServer, settle, still;

const _analysis = Analysis(analysis: 'a', essayTopic: 'The temples of Bagan', essayType: 'Informative', scope: 's', structure: 'x');

GuidedDraft _draft({bool rubric = true, RubricGrade? grade, String keywords = 'temples, Pagan'}) => GuidedDraft(
      instructions: 'Bagan',
      analysis: _analysis,
      rubric: rubric ? const [Criterion(name: 'Thesis', description: 'Clear.', points: 10), Criterion(name: 'Evidence', description: 'Sources.')] : const [],
      outlines: const [
        OutlineCard(id: 'i', type: 'Introduction', title: 'Four thousand temples', selected: true),
        OutlineCard(id: 'c', type: 'Conclusion', title: 'What remains', selected: true),
      ],
      step: GuidedStep.preview,
      config: GuidedConfig(
        citationStyle: 'MLA',
        tone: 'Analytical',
        specifyKeywords: true,
        keywords: keywords,
        sources: const [
          GuidedSource({'url': 'https://whc.unesco.org/bagan', 'title': 'Bagan nomination', 'author': 'UNESCO', 'fullContent': 'Temples', 'status': 'scraped'}),
          GuidedSource({'url': '', 'manualSourceType': 'pdf', 'title': 'Not this tab', 'fullContent': 'x', 'status': 'scraped'}),
        ],
      ),
      format: const GuidedFormat(finalEssayTitle: 'Kings and temples', instructorName: 'Dr. Thant', essayDate: 'November 22 2026'),
      essay: const GuidedEssay(essay: 'The temples of Pagan rise from the plain.', bibliography: 'UNESCO. Bagan. 2019.', words: 1000),
      grade: grade,
      updatedAt: DateTime(2026, 11, 22),
    );

Future<GenServer> _pump(WidgetTester tester, {GuidedDraft? draft, GenServer? server}) async {
  tester.view.physicalSize = const Size(430, 2600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode((draft ?? _draft()).toJson())});
  final s = server ?? GenServer();
  final host = GuidedHost(
    apiBase: 'https://api.test/api',
    idToken: () async => 'tok',
    account: ValueNotifier(const GuidedAccount(name: 'Ada', credits: 1140)),
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: s.client())),
    ],
    child: still(const GuidedPreviewPage()),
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

void main() {
  test('grades and colours follow the web', () {
    expect(letterGrade(97), 'A+');
    expect(letterGrade(86), 'B');
    expect(letterGrade(59), 'F');
    expect(scoreColor(86), const Color(0xFF22C55E));
    expect(scoreColor(70), const Color(0xFFEAB308));
    expect(scoreColor(50), const Color(0xFFF97316));
    expect(scoreColor(49), const Color(0xFFEF4444));
    expect(keywordList(' temples, ,Pagan '), ['temples', 'Pagan']);
  });

  testWidgets('details, the essay, and the references the essay was written from', (tester) async {
    await _pump(tester, draft: _draft(rubric: false));
    expect(find.text('Step 6 of 9'), findsOneWidget);
    expect(find.bySemanticsLabel('Essay title: Kings and temples'), findsOneWidget);
    expect(find.bySemanticsLabel('Citation format: MLA'), findsOneWidget);
    expect(find.bySemanticsLabel('Paragraph count: 2'), findsOneWidget);
    expect(find.bySemanticsLabel('References count: 1'), findsOneWidget);
    expect(find.bySemanticsLabel('Instructor: Dr. Thant'), findsNothing);
    await _tap(tester, find.text('5 more details'));
    expect(find.bySemanticsLabel('Instructor: Dr. Thant'), findsOneWidget);

    expect(find.text('UNESCO. Bagan. 2019.'), findsOneWidget);
    expect(find.text('Bagan nomination'), findsOneWidget);
    expect(find.text('Not this tab'), findsNothing);
    expect(find.text('Cached: November 22 2026'), findsOneWidget);
    expect(find.text('Rubric evaluation'), findsNothing);
  });

  testWidgets('keywords are lit up', (tester) async {
    await _pump(tester, draft: _draft(rubric: false));
    final text = tester.widget<SelectableText>(find.byType(SelectableText).first);
    final spans = (text.textSpan!.children!).cast<TextSpan>();
    final lit = [for (final s in spans) if (s.style?.color == const Color(0xFFFDE047)) s.text];
    expect(lit, ['temples', 'Pagan']);
  });

  testWidgets('graded once against the rubric; the grade is kept', (tester) async {
    final server = await _pump(tester);
    final req = server.of('/v1/guided/grade').single;
    expect(req['essay'], 'The temples of Pagan rise from the plain.');
    expect((req['criteria'] as List).first, {'name': 'Thesis', 'points': 10.0, 'description': 'Clear.'});
    expect(find.text('Rubric evaluation'), findsOneWidget);
    expect(find.text('Strong use of sources.'), findsOneWidget);
    expect(find.text('B'), findsOneWidget);
    expect(find.text('9/10'), findsOneWidget);
    expect(find.text('7.2/10'), findsOneWidget, reason: 'no points: out of ten');
    expect((await _saved()).grade!.overallPercentage, 86);

    // Opened again: not graded twice.
    final again = GenServer();
    await _pump(tester, draft: await _saved(), server: again);
    expect(again.of('/v1/guided/grade'), isEmpty);
    expect(find.text('Strong use of sources.'), findsOneWidget);
  });

  testWidgets('a failed grade can be tried again', (tester) async {
    final server = GenServer()..gradeFails = true;
    await _pump(tester, server: server);
    expect(find.text("Your essay couldn't be graded just now."), findsOneWidget);
    server.gradeFails = false;
    await _tap(tester, find.text('Grade again'));
    expect(find.text('Strong use of sources.'), findsOneWidget);
  });

  testWidgets('the text can be edited and saved; continuing keeps it', (tester) async {
    await _pump(tester, draft: _draft(rubric: false));
    await _tap(tester, find.bySemanticsLabel('Edit text'));
    await tester.enterText(find.byType(TextField), 'A new opening.');
    await _tap(tester, find.bySemanticsLabel('Save changes'));
    expect((await _saved()).essay!.essay, 'A new opening.');
    expect((await _saved()).essay!.bibliography, 'UNESCO. Bagan. 2019.');

    await _tap(tester, find.bySemanticsLabel('Continue to Humanizer'));
    expect((await _saved()).step, GuidedStep.humanizer);
    expect(find.text('Humanizer umbrella'), findsOneWidget);
    expect(find.text('A new opening.'), findsOneWidget, reason: 'the edited text goes on');
  });

  testWidgets('leaving with an unsaved edit asks first', (tester) async {
    await _pump(tester, draft: _draft(rubric: false));
    await _tap(tester, find.bySemanticsLabel('Edit text'));
    await tester.enterText(find.byType(TextField), 'Half an edit');
    await tester.pump();
    await _tap(tester, find.byTooltip('Back').last);
    expect(find.text('Save your changes?'), findsOneWidget);
    await _tap(tester, find.text('Discard'));
    expect((await _saved()).essay!.essay, 'The temples of Pagan rise from the plain.');
  });
}
