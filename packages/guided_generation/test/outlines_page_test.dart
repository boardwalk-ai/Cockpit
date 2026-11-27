import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _analysis = Analysis(
  analysis: 'Explain how Bagan was built and why it matters.',
  essayTopic: 'The temples of Bagan',
  essayType: 'Informative',
  scope: 'The Pagan Kingdom, 11th to 13th century',
  structure: 'Introduction, three body paragraphs, conclusion',
);

/// Lily on a fake server.
class _Lily {
  final asked = <Map<String, dynamic>>[];

  http.Client client() => MockClient((r) async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final b = jsonDecode(r.body) as Map<String, dynamic>;
        asked.add(b);
        final outlines = switch (b['mode']) {
          'auto' => [
              {'type': 'Body Paragraph', 'title': 'Kings, merit and building', 'description': 'Why kings built.'},
              {'type': 'Conclusion', 'title': 'Bagan today', 'description': 'What remains.'},
              {'type': 'Introduction', 'title': 'Four thousand temples', 'description': 'The plain.'},
              {'type': 'Body Paragraph', 'title': 'Brick and murals', 'description': 'The craft.'},
            ],
          _ => [
              {'type': b['requestedType'], 'title': b['customTitle'] ?? 'One more ${b['requestedType']}', 'description': ''},
            ],
        };
        return http.Response(jsonEncode({'outlines': outlines}), 200);
      });
}

Future<_Lily> _pump(WidgetTester tester, {List<OutlineCard> outlines = const []}) async {
  tester.view.physicalSize = const Size(390, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final draft = GuidedDraft(
    instructions: 'Bagan, 1,500 words',
    analysis: _analysis,
    outlines: outlines,
    step: GuidedStep.outlines,
    updatedAt: DateTime(2026, 11, 22),
  );
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode(draft.toJson())});
  final lily = _Lily();
  final host = GuidedHost(apiBase: 'https://api.test/api', idToken: () async => 'tok', account: ValueNotifier(null));
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: lily.client())),
    ],
    child: const MaterialApp(home: GuidedOutlinesPage()),
  ));
  await tester.pumpAndSettle();
  return lily;
}

Future<GuidedDraft?> _saved() => DraftStore().load();

Future<void> _tapPill(WidgetTester tester, String label) async {
  await tester.ensureVisible(find.text(label));
  await tester.pumpAndSettle();
  await tester.tap(find.text(label));
}

void main() {
  testWidgets('the assignment is open at the top; Lily drafts the outline in order', (tester) async {
    final lily = await _pump(tester);
    expect(find.text('Your assignment'), findsOneWidget);
    expect(find.text('The temples of Bagan'), findsOneWidget);
    expect(find.text('Introduction, three body paragraphs, conclusion'), findsOneWidget);
    expect(find.text('Start your outline'), findsOneWidget);

    await _tapPill(tester, 'Auto outline');
    await tester.pumpAndSettle();
    expect(lily.asked.single['mode'], 'auto');
    expect(lily.asked.single['essayTopic'], 'The temples of Bagan');

    final titles = (await _saved())!.outlines.map((c) => c.title).toList();
    expect(titles, ['Four thousand temples', 'Kings, merit and building', 'Brick and murals', 'Bagan today']);
    expect(find.text('New'), findsNWidgets(4));
    await tester.pump(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    expect(find.text('New'), findsNothing);
  });

  testWidgets('pick, filter, hide, then confirm', (tester) async {
    await _pump(tester, outlines: const [
      OutlineCard(id: 'i', type: 'Introduction', title: 'Four thousand temples'),
      OutlineCard(id: 'b', type: 'Body Paragraph', title: 'Kings, merit and building'),
      OutlineCard(id: 'c', type: 'Conclusion', title: 'Bagan today'),
    ]);

    // Nothing picked: it says so.
    await tester.tap(find.bySemanticsLabel('Confirm outline'));
    await tester.pumpAndSettle();
    expect(find.text('Pick at least one section for your essay.'), findsOneWidget);

    await tester.tap(find.text('Four thousand temples'));
    await tester.tap(find.text('Kings, merit and building'));
    await tester.pumpAndSettle();
    expect(find.text('Confirm outline · 2 selected'), findsOneWidget);

    await _tapPill(tester, 'Body');
    await tester.pumpAndSettle();
    expect(find.text('Four thousand temples'), findsNothing);
    await _tapPill(tester, 'All · 3');
    await tester.pumpAndSettle();

    // Hide the conclusion; it waits under Hidden.
    await tester.tap(find.byTooltip('Section options').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Hide'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden · 1'), findsOneWidget);
    expect(find.text('Bagan today'), findsNothing);
    await _tapPill(tester, 'Hidden · 1');
    await tester.pumpAndSettle();
    expect(find.text('Bagan today'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Confirm outline'));
    await tester.pumpAndSettle();
    expect(find.text('2 sections, in this order'), findsOneWidget);
    await tester.tap(find.text('Use this outline'));
    await tester.pumpAndSettle();
    final d = (await _saved())!;
    expect(d.step, GuidedStep.configuration);
    expect(d.chosen.map((c) => c.id), ['i', 'b']);
  });

  testWidgets('one more section, or one on my own title', (tester) async {
    final lily = await _pump(tester, outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Hook')]);
    await _tapPill(tester, 'Add section');
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ListTile, 'Conclusion'));
    await tester.pumpAndSettle();
    expect(lily.asked.last['mode'], 'single');
    expect(lily.asked.last['requestedType'], 'Conclusion');
    expect(find.text('One more Conclusion'), findsOneWidget);

    await _tapPill(tester, 'Build my way');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Make this section'));
    await tester.pump();
    expect(find.text('Give the section a title'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Section title'), 'How tourism is changing Bagan');
    await tester.tap(find.text('Make this section'));
    await tester.pumpAndSettle();
    expect(lily.asked.last['mode'], 'build');
    expect(lily.asked.last['requestedType'], 'Body Paragraph');
    expect(find.text('How tourism is changing Bagan'), findsOneWidget);
    await tester.pump(const Duration(seconds: 16));
  });

  testWidgets('a section is edited in a sheet', (tester) async {
    await _pump(tester, outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Hook', description: 'Old')]);
    await tester.tap(find.byTooltip('Section options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Edit'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'A plain of temples');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('A plain of temples'), findsOneWidget);
    expect((await _saved())!.outlines.single.title, 'A plain of temples');
  });

  group('moving a section', () {
    const i = OutlineCard(id: 'i', type: 'Introduction', title: 'I');
    const b1 = OutlineCard(id: 'b1', type: 'Body Paragraph', title: 'B1');
    const b2 = OutlineCard(id: 'b2', type: 'Body Paragraph', title: 'B2');
    const b3 = OutlineCard(id: 'b3', type: 'Body Paragraph', title: 'B3');
    const c = OutlineCard(id: 'c', type: 'Conclusion', title: 'C');
    const all = [i, b1, b2, b3, c];
    List<String>? ids(List<OutlineCard>? l) => l?.map((x) => x.id).toList();

    test('within its type', () {
      expect(ids(moveOutline(all, all, 1, 3)), ['i', 'b2', 'b3', 'b1', 'c']);
      expect(ids(moveOutline(all, all, 3, 1)), ['i', 'b3', 'b1', 'b2', 'c']);
    });

    test('not among another type', () {
      expect(moveOutline(all, all, 0, 2), isNull);
      expect(moveOutline(all, all, 4, 0), isNull);
    });

    test('in a filtered list', () {
      const shown = [b1, b2, b3];
      expect(ids(moveOutline(all, shown, 2, 0)), ['i', 'b3', 'b1', 'b2', 'c']);
    });
  });

  test('sorting keeps the order within a type', () {
    final s = sortOutlines(const [
      OutlineCard(id: 'b1', type: 'Body Paragraph', title: ''),
      OutlineCard(id: 'c', type: 'Conclusion', title: ''),
      OutlineCard(id: 'i', type: 'Introduction', title: ''),
      OutlineCard(id: 'b2', type: 'Body Paragraph', title: ''),
    ]);
    expect(s.map((x) => x.id), ['i', 'b1', 'b2', 'c']);
  });
}
