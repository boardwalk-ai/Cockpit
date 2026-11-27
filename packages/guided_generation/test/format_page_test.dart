import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:guided_generation/src/format_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show GenServer, settle, still;

const _analysis = Analysis(analysis: 'a', essayTopic: 'The temples of Bagan', essayType: 'Informative', scope: 's', structure: 'x');
final _today = DateTime(2026, 11, 22);

Future<GenServer> _pump(WidgetTester tester, {String style = 'APA', GuidedFormat? format}) async {
  tester.view.physicalSize = const Size(430, 2000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final draft = GuidedDraft(
    instructions: 'Bagan',
    analysis: _analysis,
    step: GuidedStep.format,
    config: GuidedConfig(citationStyle: style, wordCount: 1000),
    format: format,
    updatedAt: _today,
  );
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode(draft.toJson())});
  final host = GuidedHost(
    apiBase: 'https://api.test/api',
    idToken: () async => 'tok',
    account: ValueNotifier(const GuidedAccount(name: 'Kaung Myat San', credits: 1240)),
  );
  final server = GenServer();
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: server.client())),
    ],
    child: still(GuidedFormatPage(today: _today)),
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

Finder _field(String label) => find.widgetWithText(TextField, label);

void main() {
  test('dates read the way the web reads them', () {
    expect(parseEssayDate('March 10 2026'), (month: 'March', day: '10', year: '2026'));
    expect(parseEssayDate('2026-02-03'), (month: 'February', day: '3', year: '2026'));
    expect(parseEssayDate('', now: _today), (month: 'November', day: '22', year: '2026'));
    expect(daysInMonth('February', '2028'), 29);
    expect(daysInMonth('February', '2026'), 28);
    expect(daysInMonth('Smarch', '2026'), 31);
  });

  testWidgets('APA: filled from the draft and account, institution shown, cost from the word count', (tester) async {
    await _pump(tester);
    expect(find.text('Format'), findsOneWidget);
    expect(find.text('Step 4 of 9'), findsOneWidget);
    expect(find.text('APA 7th edition'), findsOneWidget);
    expect(find.text('APA format information'), findsOneWidget);
    expect(find.text('The temples of Bagan'), findsOneWidget);
    expect(find.text('Kaung Myat San'), findsOneWidget);
    expect(_field('Institution'), findsOneWidget);
    expect(_field('Subject code'), findsNothing);
    expect(find.text('November 22, 2026'), findsOneWidget);
    expect(find.text('Costs ~100 OctoCredits · 1,240 in your balance'), findsOneWidget);
  });

  testWidgets('MLA asks for the subject code instead', (tester) async {
    await _pump(tester, style: 'MLA');
    expect(find.text('MLA 9th edition'), findsOneWidget);
    expect(_field('Subject code'), findsOneWidget);
    expect(_field('Institution'), findsNothing);
  });

  testWidgets('a missing course stops it; filled in, the details are kept and Generation starts', (tester) async {
    final server = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Generate essay'));
    expect(find.text('Add your course to continue'), findsOneWidget);
    expect(find.text('A few details are missing for the title page.'), findsOneWidget);
    expect((await _saved()).step, GuidedStep.format);

    await tester.enterText(_field('Course information *'), 'HIST 210');
    await tester.pumpAndSettle();
    expect(find.text('Add your course to continue'), findsNothing);
    await tester.enterText(_field('Institution'), 'Yangon University');
    await _tap(tester, find.bySemanticsLabel('Generate essay'));
    await settle(tester);

    expect(server.of('/v1/guided/generate'), hasLength(1));
    final d = await _saved();
    expect(d.step, GuidedStep.preview);
    expect(d.format!.finalEssayTitle, 'The temples of Bagan');
    expect(d.format!.studentName, 'Kaung Myat San');
    expect(d.format!.courseInfo, 'HIST 210');
    expect(d.format!.institutionName, 'Yangon University');
    expect(d.format!.essayDate, 'November 22 2026');
  });

  testWidgets('the date: sheets to pick, a day kept inside its month, typing, and today', (tester) async {
    await _pump(tester, format: const GuidedFormat(essayDate: 'January 31 2026'));
    expect(find.text('January 31, 2026'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Month, January'));
    await _tap(tester, find.bySemanticsLabel('February'));
    expect(find.text('February 28, 2026'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Year, 2026'));
    await tester.enterText(_field('Type a year'), '2028');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('February 28, 2028'), findsOneWidget);

    await _tap(tester, find.bySemanticsLabel('Day, 28'));
    await _tap(tester, find.bySemanticsLabel('29'));
    expect(find.text('February 29, 2028'), findsOneWidget);
    expect((await _saved()).format!.essayDate, 'February 29 2028');

    await _tap(tester, find.bySemanticsLabel('Use today'));
    expect(find.text('November 22, 2026'), findsOneWidget);
  });
}
