// Screenshots of every OctoSlides state at phone size, with the real fonts.
// Not part of the test suite; run on purpose:
//   flutter test test_screens --update-goldens
// PNGs land in test_screens/out/.

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:octo_slides/octo_slides.dart';

Future<void> _loadFont(String family, String path) async {
  final bytes = await File(path).readAsBytes();
  final loader = FontLoader(family)..addFont(Future.value(ByteData.view(bytes.buffer)));
  await loader.load();
}

void main() {
  setUpAll(() async {
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      await _loadFont('packages/cockpit_ui/GoogleSans', '../cockpit_ui/assets/fonts/GoogleSans-$w.ttf');
    }
    final flutterRoot = Platform.environment['FLUTTER_ROOT'] ?? r'C:\Users\Luuc\AppData\Local\Programs\flutter';
    await _loadFont('MaterialIcons', '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf');
  });

  Future<void> phone(WidgetTester tester, Widget child, {Brightness brightness = Brightness.light}) async {
    tester.view.physicalSize = const Size(412 * 3, 915 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: ThemeData(brightness: brightness),
      home: Builder(builder: (context) => OsThemeScope(child: child)),
    ));
  }

  Future<void> run(WidgetTester tester, Duration d) async {
    for (var t = Duration.zero; t < d; t += const Duration(milliseconds: 50)) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> shot(WidgetTester tester, String name) => expectLater(find.byType(MaterialApp), matchesGoldenFile('out/$name.png'));

  for (final b in Brightness.values) {
    final tag = b == Brightness.light ? 'light' : 'dark';

    testWidgets('flow $tag', (tester) async {
      final repo = DemoOctoSlidesRepository(pace: const Duration(milliseconds: 300));
      // a deck already designing, so the shortcut card shows
      await repo.start('Uzbekistan travel guide for my geography class', const []);
      await phone(tester, ChatScreen(repository: repo, onOpenDecks: () {}, onOpenDeck: (_) {}), brightness: b);
      await run(tester, const Duration(seconds: 2));
      await shot(tester, '1-empty-$tag');

      await tester.enterText(find.byType(TextField), 'A proposal for the student council to start composting on campus');
      await run(tester, const Duration(milliseconds: 300));
      await tester.tap(find.byTooltip('Send').last);
      await run(tester, const Duration(milliseconds: 1500));
      await shot(tester, '2-slide-count-$tag');

      await tester.tap(find.widgetWithText(ActionChip, '6 slides'));
      await run(tester, const Duration(milliseconds: 1500));
      await shot(tester, '3-colours-$tag');

      final themeRow = find.byWidgetPredicate((w) => w is Scrollable && w.axisDirection == AxisDirection.right).first;
      await tester.scrollUntilVisible(find.text('Moss Ledger'), 200, scrollable: themeRow);
      await tester.tap(find.text('Moss Ledger'));
      await run(tester, const Duration(milliseconds: 2400));
      await shot(tester, '4-designing-$tag');

      await run(tester, const Duration(seconds: 8));
      await shot(tester, '5-ready-$tag');
    });

    testWidgets('decks $tag', (tester) async {
      final repo = DemoOctoSlidesRepository(pace: const Duration(milliseconds: 300));
      await repo.start('Photosynthesis for year 9', const []);
      await phone(tester, DecksPage(repository: repo, onOpen: (_) {}, onNew: () {}), brightness: b);
      await run(tester, const Duration(seconds: 2));
      await shot(tester, '6-decks-$tag');
    });
  }

  testWidgets('attach sheet', (tester) async {
    await phone(tester, ChatScreen(repository: DemoOctoSlidesRepository(), onOpenDecks: () {}));
    await run(tester, const Duration(seconds: 1));
    await tester.tap(find.byTooltip('Add a file'));
    await run(tester, const Duration(seconds: 1));
    await shot(tester, '7-attach-light');
  });

  testWidgets('large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.6;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await phone(tester, ChatScreen(repository: DemoOctoSlidesRepository(), onOpenDecks: () {}));
    await run(tester, const Duration(seconds: 2));
    await shot(tester, '8-empty-large-text');
  });
}
