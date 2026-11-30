import 'dart:convert';

import 'package:flutter/material.dart';
import 'dart:ui' show Tristate;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:guided_generation/guided_generation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'generation_page_test.dart' show GenServer, settle, still;

const _essay = 'Bagan rises from the plain. Its temples are many.';

GuidedDraft _draft() => GuidedDraft(
      instructions: 'Bagan',
      outlines: const [OutlineCard(id: 'i', type: 'Introduction', title: 'Temples', selected: true)],
      step: GuidedStep.humanizer,
      config: const GuidedConfig(wordCount: 1000),
      essay: const GuidedEssay(essay: _essay, bibliography: 'UNESCO.', words: 1000),
      updatedAt: DateTime(2026, 11, 22),
    );

Future<GenServer> _pump(WidgetTester tester, {int credits = 1140, GenServer? server}) async {
  tester.view.physicalSize = const Size(430, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({'guided.draft': jsonEncode(_draft().toJson())});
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
    child: still(const GuidedHumanizerPage()),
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
  testWidgets('StealthGPT only, with the web defaults; the essay is ready to edit', (tester) async {
    await _pump(tester);
    expect(find.text('Step 7 of 9'), findsOneWidget);
    expect(find.text('Humanizer umbrella'), findsOneWidget);
    expect(find.text('StealthGPT settings'), findsOneWidget);
    expect(find.textContaining('Undetectable'), findsNothing);
    for (final on in ['Education level: Standard', 'Strength: Medium', 'Detector: GPTZero']) {
      expect(tester.getSemantics(find.bySemanticsLabel(on)).flagsCollection.isSelected, Tristate.isTrue, reason: on);
    }
    expect(find.text(_essay), findsOneWidget);
    expect(find.text('9'), findsOneWidget, reason: 'the word count');
    expect(find.text('Costs ~100 OctoCredits'), findsOneWidget);
  });

  testWidgets('Go to editor waits for the disclaimer', (tester) async {
    await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Go to editor'));
    expect(find.text('Accept the disclaimer to continue.'), findsOneWidget);
    expect((await _saved()).step, GuidedStep.humanizer);

    await _tap(tester, find.byType(Switch).first);
    expect(find.text('Accept the disclaimer to continue.'), findsNothing);
    await _tap(tester, find.bySemanticsLabel('Go to editor'));
    expect((await _saved()).step, GuidedStep.editor);
    expect(find.text('Step 8 of 9'), findsOneWidget, reason: 'the Editor opens');
  });

  testWidgets('humanized with the chosen settings; credits taken; the text replaced', (tester) async {
    final server = await _pump(tester);
    await _tap(tester, find.bySemanticsLabel('Education level: PHD'));
    await _tap(tester, find.bySemanticsLabel('Detector: Turnitin'));
    await _tap(tester, find.byType(Switch).last);
    await _tap(tester, find.bySemanticsLabel('Humanize essay'));

    final req = server.of('/v1/guided/humanize').single;
    expect(req, {'prompt': _essay, 'rephrase': true, 'educationLevel': 'PHD', 'strength': 'Medium', 'detector': 'Turnitin'});
    final charge = server.of('/v1/guided/charge').single;
    expect(charge['creditType'], 'humanizer');
    expect(charge['amount'], 100);

    expect(find.text('A plain of temples, told by a person.'), findsOneWidget);
    final e = (await _saved()).essay!;
    expect(e.essay, 'A plain of temples, told by a person.');
    expect(e.humanized, isTrue);
    expect(e.humanizeBeforeWordCount, 9);
    expect(e.humanizeAfterWordCount, 8);
    expect(e.bibliography, 'UNESCO.');
    expect(find.text('Humanized · 9 → 8 words'), findsOneWidget);
  });

  testWidgets('a failure changes nothing and takes nothing', (tester) async {
    final server = GenServer()..humanizeFails = true;
    await _pump(tester, server: server);
    await _tap(tester, find.bySemanticsLabel('Humanize essay'));
    expect(find.text("StealthGPT couldn't humanize your essay just now. No OctoCredits were taken."), findsOneWidget);
    expect(server.of('/v1/guided/charge'), isEmpty);
    expect(find.text(_essay), findsOneWidget);
  });

  testWidgets('a failed charge is finished without humanizing twice', (tester) async {
    final server = GenServer()..chargeFails = true;
    await _pump(tester, server: server);
    await _tap(tester, find.bySemanticsLabel('Humanize essay'));
    expect(find.textContaining('Your humanized text is kept'), findsOneWidget);
    expect(find.text(_essay), findsOneWidget);
    final key = server.of('/v1/guided/charge').single['idempotencyKey'];

    server.chargeFails = false;
    await _tap(tester, find.bySemanticsLabel('Finish humanizing'));
    expect(server.of('/v1/guided/humanize'), hasLength(1));
    expect(server.of('/v1/guided/charge').last['idempotencyKey'], key);
    expect(find.text('A plain of temples, told by a person.'), findsOneWidget);
  });

  testWidgets('not enough credits says so first', (tester) async {
    final server = await _pump(tester, credits: 30);
    await _tap(tester, find.bySemanticsLabel('Humanize essay'));
    expect(find.text('Humanizing costs 100 OctoCredits, but you only have 30.'), findsOneWidget);
    expect(server.of('/v1/guided/humanize'), isEmpty);
  });

  testWidgets('edits are kept as they are typed; copy puts the essay on the clipboard', (tester) async {
    await _pump(tester);
    await tester.enterText(find.byType(TextField), 'My own words now.');
    await tester.pump(const Duration(milliseconds: 700));
    await settle(tester);
    expect((await _saved()).essay!.essay, 'My own words now.');

    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String?;
      return null;
    });
    await _tap(tester, find.bySemanticsLabel('Copy'));
    expect(copied, 'My own words now.');
    expect(find.text('Essay copied to clipboard.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
  });
}
