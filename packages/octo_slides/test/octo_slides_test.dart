import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:octo_slides/octo_slides.dart';
import 'package:octo_slides/src/application/chat_controller.dart';

DemoOctoSlidesRepository fastDemo() => DemoOctoSlidesRepository(pace: const Duration(milliseconds: 1));

Future<void> settle(WidgetTester tester, [int frames = 60]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  test('module mounts new deck, your decks and a deck', () {
    final module = OctoSlidesModule(repository: fastDemo());
    expect(module.id, 'octoslides');
    expect(module.rootPath, '/slides');
    expect(module.routes().map((r) => (r as dynamic).path), ['/slides', '/slides/decks', '/slides/d/:id', '/slides/guided']);
  });

  test('the API sends the sign-in token', () async {
    String? auth;
    final api = OctoSlidesApi(
      baseUrl: 'http://api.test',
      idToken: () async => 'token-123',
      client: MockClient((req) async {
        auth = req.headers['Authorization'];
        return http.Response(jsonEncode({'uid': 'u1'}), 200);
      }),
    );
    await api.me();
    expect(auth, 'Bearer token-123');
  });

  test('events from the API parse like the web sends them', () {
    expect(RunEvent.fromJson({'type': 'ask_user', 'question': 'Colours?', 'kind': 'color_theme'}), isA<AskUser>().having((e) => e.kind, 'kind', QuestionKind.colorTheme));
    expect(RunEvent.fromJson({'type': 'slides_rendered', 'slides': [1, 2], 'version': 3}), isA<SlidesRendered>().having((e) => e.slides, 'slides', [1, 2]));
    expect(RunEvent.fromJson({'type': 'outline', 'slides': [{'title': 'A'}, {'title': 'B'}]}), isA<OutlineEvent>().having((e) => e.titles, 'titles', ['A', 'B']));
    expect(RunEvent.fromJson({'type': 'something_new'}), isNull);
  });

  test('a whole run: questions, slides, file, then a change', () async {
    final repo = fastDemo();
    final chat = ChatController(repo);
    Future<void> until(bool Function() ok) async {
      for (var i = 0; i < 400 && !ok(); i++) {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      expect(ok(), isTrue);
    }

    await chat.send('Campus composting proposal');
    await until(() => chat.openQuestion?.kind == QuestionKind.slideCount);
    await chat.answer(chat.openQuestion!, '5 slides');
    await until(() => chat.openQuestion?.kind == QuestionKind.colorTheme);
    await chat.answer(chat.openQuestion!, 'Moss Ledger');
    await until(() => chat.entries.any((e) => e is FileEntry));

    expect(chat.theme?.name, 'Moss Ledger');
    expect(chat.entries.whereType<UserEntry>().length, 1, reason: 'the first message is not doubled by turn_started');
    final work = chat.entries.whereType<WorkEntry>().last;
    expect(work.ready, {1, 2, 3, 4, 5});
    expect(work.done, isTrue);
    expect(chat.entries.whereType<FileEntry>().single.slideCount, 5);
    expect(chat.running, isFalse);

    await chat.send('Make slide 2 shorter');
    await until(() => chat.entries.whereType<FileEntry>().length == 2);
    expect(chat.entries.whereType<UserEntry>().map((e) => e.text), ['Campus composting proposal', 'Make slide 2 shorter']);
    chat.dispose();
  });

  test('stop ends the run with a notice', () async {
    final chat = ChatController(fastDemo());
    await chat.send('A deck');
    for (var i = 0; i < 200 && chat.openQuestion == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    await chat.stop();
    for (var i = 0; i < 200 && chat.running; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(chat.running, isFalse);
    expect(chat.entries.last, isA<NoticeEntry>());
    chat.dispose();
  });

  testWidgets('empty chat to file card', (tester) async {
    tester.view.physicalSize = const Size(412 * 3, 915 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final repo = fastDemo();
    String? fileAction;
    await tester.pumpWidget(MaterialApp(
      home: OsThemeScope(
        child: ChatScreen(
          repository: repo,
          onFile: (context, file, {required share}) async => fileAction = '${file.name}|$share',
        ),
      ),
    ));
    await settle(tester, 20);
    expect(find.text('What are we presenting?'), findsOneWidget);
    expect(find.text('Uzbekistan travel guide'), findsNothing, reason: 'only a deck still being designed shows here');

    await tester.ensureVisible(find.text('Book or film report'));
    await tester.tap(find.text('Book or film report'));
    await settle(tester, 5);
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, 'A book report on ');
    await tester.enterText(find.byType(TextField), 'A book report on Dune');
    await settle(tester, 4);
    await tester.tap(find.byTooltip('Send'));
    await settle(tester);

    expect(find.text('How many slides?'), findsOneWidget);
    await tester.tap(find.widgetWithText(ActionChip, '6 slides'));
    await settle(tester);
    final themeRow = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right).first;
    await tester.scrollUntilVisible(find.text('Moss Ledger'), 200, scrollable: themeRow);
    expect(find.text('Moss Ledger'), findsOneWidget);
    await tester.tap(find.text('Moss Ledger'));
    await settle(tester, 200);

    expect(find.text('A book report on Dune.pptx'), findsOneWidget);
    final chatList = find.descendant(of: find.byKey(const ValueKey('chat')), matching: find.byType(Scrollable)).first;
    await tester.scrollUntilVisible(find.textContaining('Worked through'), -200, scrollable: chatList);
    expect(find.textContaining('Worked through'), findsOneWidget);
    await tester.scrollUntilVisible(find.byTooltip('Download'), 200, scrollable: chatList);
    await tester.tap(find.byTooltip('Download'));
    await settle(tester, 4);
    expect(fileAction, 'A book report on Dune.pptx|false');
    expect(find.text('Fewer words'), findsOneWidget);
  });

  testWidgets('your decks lists the web and the phone', (tester) async {
    String? opened;
    await tester.pumpWidget(MaterialApp(home: OsThemeScope(child: DecksPage(repository: fastDemo(), onOpen: (id) => opened = id, onNew: () {}))));
    await settle(tester, 20);
    expect(find.text('Uzbekistan travel guide'), findsOneWidget);
    expect(find.textContaining('made on the web'), findsOneWidget);
    await tester.tap(find.text('Q3 sales review'));
    expect(opened, isNotNull);
  });

  test('every theme parses back from its name', () {
    for (final t in SlideTheme.all) {
      expect(SlideTheme.byName(t.name.toUpperCase()), same(t));
    }
    unawaited(Future<void>.value());
  });
}
