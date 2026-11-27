import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Hein on a fake server: answers, or fails with [error].
class _Server {
  final bodies = <Map<String, dynamic>>[];
  String? error;
  int status = 400;

  http.Client client() => MockClient((r) async {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(r.headers['Authorization'], 'Bearer tok');
        bodies.add(jsonDecode(r.body) as Map<String, dynamic>);
        if (error != null) return http.Response(jsonEncode({'error': error}), status);
        return http.Response(
          jsonEncode({
            'analysis': 'Explain how Bagan was built and why it matters.',
            'essayTopic': 'The temples of Bagan',
            'essayType': 'Informative',
            'scope': 'The Pagan Kingdom, 11th to 13th century',
            'structure': 'Introduction, three body paragraphs, conclusion',
          }),
          200,
        );
      });
}

const _ada = GuidedAccount(name: 'Ada Lovelace', credits: 12400, plan: 'Free');

Future<_Server> _pump(WidgetTester tester, {GuidedAccount? account = _ada}) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final server = _Server();
  final host = GuidedHost(
    apiBase: 'https://api.test/api',
    idToken: () async => 'tok',
    account: ValueNotifier(account),
    menu: (_) => const Drawer(child: Text('The app menu')),
  );
  await tester.pumpWidget(ProviderScope(
    overrides: [
      guidedHostProvider.overrideWithValue(host),
      guidedApiProvider.overrideWithValue(GuidedApi(base: host.apiBase, idToken: host.idToken, client: server.client())),
    ],
    child: MaterialApp(home: GuidedStartPage(random: math.Random(0))),
  ));
  await tester.pumpAndSettle();
  return server;
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('greets by name, shows credits, and nothing to continue', (tester) async {
    await _pump(tester);
    expect(find.textContaining('Ada?', findRichText: true), findsOneWidget);
    expect(find.text('12,400'), findsOneWidget);
    expect(find.textContaining('Continue'), findsNothing);
    expect(find.text('Paste your assignment, essay topic, or anything you need help writing'), findsOneWidget);
  });

  testWidgets('the menu opens the app menu', (tester) async {
    await _pump(tester);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('The app menu'), findsOneWidget);
  });

  testWidgets('an empty box says what to add', (tester) async {
    final server = await _pump(tester);
    await tester.tap(find.byTooltip('Analyze'));
    await tester.pump();
    expect(find.text('Add your assignment, or attach it.'), findsOneWidget);
    expect(server.bodies, isEmpty);
  });

  testWidgets('Hein reads it; it is kept, and comes back with Continue', (tester) async {
    final server = await _pump(tester);
    await tester.enterText(find.byType(TextField), 'Write 1,500 words on Bagan, APA.');
    await tester.tap(find.byTooltip('Analyze'));
    await tester.pump();
    expect(find.text('Reading your assignment…'), findsOneWidget);
    await tester.pumpAndSettle();

    expect(server.bodies.single['instructions'], 'Write 1,500 words on Bagan, APA.');
    expect(find.text('The temples of Bagan'), findsOneWidget);
    expect(find.text('Informative'), findsOneWidget);
    expect(find.text('Start over'), findsOneWidget);

    // A new visit offers it back.
    await tester.pumpWidget(const SizedBox());
    await _pump(tester);
    expect(find.text('Continue · The temples of Bagan'), findsOneWidget);
    await tester.tap(find.text('Continue · The temples of Bagan'));
    await tester.pumpAndSettle();
    expect(find.text('Informative'), findsOneWidget);

    // Start over forgets it.
    await tester.tap(find.text('Start over'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Continue'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
  });

  testWidgets("a failure says why and keeps what was typed", (tester) async {
    final server = await _pump(tester);
    server.error = 'You can attach up to 3 files.';
    await tester.enterText(find.byType(TextField), 'An essay on Bagan');
    await tester.tap(find.byTooltip('Analyze'));
    await tester.pumpAndSettle();
    expect(find.text('You can attach up to 3 files.'), findsOneWidget);
    expect(find.text('An essay on Bagan'), findsOneWidget);

    // A server fault isn't shown as it is.
    server
      ..error = 'OpenRouter 502: upstream'
      ..status = 502;
    await tester.tap(find.byTooltip('Analyze'));
    await tester.pumpAndSettle();
    expect(find.text("Hein couldn't read that just now. Try again."), findsOneWidget);
  });

  testWidgets('Imperfect mode is for Pro', (tester) async {
    await _pump(tester);
    await tester.ensureVisible(find.text('Imperfect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Imperfect'));
    await tester.pump();
    expect(find.text('Imperfect mode comes with Pro.'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    await _pump(tester, account: const GuidedAccount(name: 'Ada', plan: 'Pro Monthly'));
    await tester.ensureVisible(find.text('Imperfect'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Imperfect'));
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Imperfect mode on'), findsOneWidget);
  });

  test("Pro is the web's rule", () {
    expect(const GuidedAccount(name: 'a', plan: 'Premium Yearly').isPro, isTrue);
    expect(const GuidedAccount(name: 'a', plan: 'Pro guest').isPro, isFalse);
    expect(const GuidedAccount(name: 'a', plan: 'Free').isPro, isFalse);
    expect(const GuidedAccount(name: 'a').isPro, isFalse);
  });

  test('a draft survives a round trip', () {
    final d = GuidedDraft(
      instructions: 'Bagan',
      fileNames: const ['sheet.jpg'],
      rubricName: 'rubric.pdf',
      rubric: const [Criterion(name: 'Thesis', description: 'Clear', points: 25)],
      imperfect: true,
      analysis: const Analysis(analysis: 'a', essayTopic: 'Bagan temples', essayType: 't', scope: 's', structure: 'x'),
      updatedAt: DateTime(2026, 11, 22),
    );
    final back = GuidedDraft.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
    expect(back.title, 'Bagan temples');
    expect(back.rubric.single.points, 25);
    expect(back.fileNames, ['sheet.jpg']);
    expect(back.imperfect, isTrue);
  });
}
