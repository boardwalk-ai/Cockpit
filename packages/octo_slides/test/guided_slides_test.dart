import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:octo_slides/octo_slides.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The planner and the script writer, faked.
class _Planner {
  final calls = <Map<String, dynamic>>[];

  http.Client client() => MockClient((r) async {
        final b = jsonDecode(r.body) as Map<String, dynamic>;
        calls.add({'path': r.url.path, ...b});
        expect(r.headers['Authorization'], 'Bearer tok');
        if (r.url.path.endsWith('/v1/guided/slides/plan')) {
          if (b['mode'] == 'single') {
            final topic = (b['topic'] as String).isEmpty ? 'Next slide' : b['topic'] as String;
            return http.Response(jsonEncode({'slides': [{'title': topic, 'content': 'About $topic.', 'direction': 'Image + text'}]}), 200);
          }
          final n = b['count'] as int;
          return http.Response(
            jsonEncode({
              'slides': [
                for (var i = 0; i < n; i++) {'title': i == 0 ? 'Bagan: a city of temples' : 'Point $i', 'content': 'Content $i.', 'direction': i == 0 ? 'Title' : 'Bullets'},
              ],
            }),
            200,
          );
        }
        if (r.url.path.endsWith('/v1/guided/slides/scripts')) {
          final slides = b['slides'] as List;
          if (b['only'] != null) return http.Response(jsonEncode({'scripts': [{'script': 'A ${b['length']} take.', 'transition': 'Fade'}]}), 200);
          return http.Response(
            jsonEncode({'scripts': [for (var i = 0; i < slides.length; i++) {'script': 'Say ${(slides[i] as Map)['title']}.', 'transition': i == 0 ? 'Fade' : 'Push'}]}),
            200,
          );
        }
        return http.Response(jsonEncode({'error': 'nope'}), 404);
      });
}

/// The demo designer, noting what it was answered.
class _Recording extends DemoOctoSlidesRepository {
  _Recording() : super(pace: const Duration(milliseconds: 1));
  final answers = <String>[];

  @override
  Future<void> answer(String deckId, String text) {
    answers.add(text);
    return super.answer(deckId, text);
  }
}

Future<void> settle(WidgetTester tester, [int frames = 40]) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

Future<({_Planner planner, DemoOctoSlidesRepository repo, List<String> opened})> _pump(WidgetTester tester, {SlidesDraft? saved, DemoOctoSlidesRepository? repo, SlidesChrome chrome = SlidesChrome.none}) async {
  tester.view.physicalSize = const Size(430, 932);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  SharedPreferences.setMockInitialValues({if (saved != null) SlidesDraftStore.key: jsonEncode(saved.toJson())});
  final planner = _Planner();
  repo ??= _Recording();
  final opened = <String>[];
  await tester.pumpWidget(MaterialApp(
    home: OsThemeScope(
      child: GuidedSlidesFlow(
        api: GuidedSlidesApi(base: 'https://api.test/api', idToken: () async => 'tok', client: planner.client()),
        repository: repo,
        onClose: () {},
        onOpenDeck: opened.add,
        chrome: chrome,
      ),
    ),
  ));
  await settle(tester);
  return (planner: planner, repo: repo, opened: opened);
}

Future<void> _tap(WidgetTester tester, String text) async {
  await tester.ensureVisible(find.text(text).last);
  await tester.tap(find.text(text).last);
  await settle(tester);
}

void main() {
  test('the deck request carries the approved plan, count, theme, scripts and transitions', () {
    final d = SlidesDraft(
      prompt: 'Bagan for history class\nSix minutes.',
      theme: 'Moss Ledger',
      slides: [
        GuidedSlide(title: 'Bagan', content: 'A city of temples.', direction: 'Title', script: 'Good morning.', transition: 'Fade'),
        GuidedSlide(title: 'Left out', content: 'x', hidden: true),
        GuidedSlide(title: '10,000 temples', content: 'Built over 200 years.', direction: 'Big number', script: 'Picture that number.', transition: 'Morph'),
      ],
    );
    final r = deckRequest(d);
    expect(r.split('\n').first, 'Bagan for history class', reason: 'OctoSlides titles the deck by the first line');
    expect(r, contains('Make exactly 2 slides in the "Moss Ledger" theme.'));
    expect(r, contains('Do not ask me about the slide count or the theme'));
    expect(r, contains('Slide 2: 10,000 temples\nLayout: Big number\nContent: Built over 200 years.\nTransition: Morph\nScript: Picture that number.'));
    expect(r, isNot(contains('Left out')));
    expect(r, contains('slide.addNotes'));
  });

  test('a draft keeps everything across a restart', () {
    final d = SlidesDraft(prompt: 'P', mode: DeckMode.slideBySlide, count: 12, theme: 'Solar Noir', tone: 'Formal', step: SlidesStep.scripts, deckId: 'd1', slides: [
      GuidedSlide(title: 'A', content: 'B', direction: 'Quote', hidden: true, script: 'S', transition: 'Zoom'),
    ]);
    final back = SlidesDraft.fromJson(jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
    expect(back.toJson(), d.toJson());
  });

  testWidgets('a whole guided deck: request, plan, scripts, then OctoSlides makes it', (tester) async {
    final s = await _pump(tester);
    expect(find.text('Plan your slides'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'Bagan for history class');
    await tester.drag(find.byType(Slider), const Offset(-400, 0));
    await settle(tester, 5);
    await tester.drag(find.byType(ListView).first, const Offset(0, -400));
    await settle(tester, 10);
    await _tap(tester, 'Tidal Ink');
    await _tap(tester, 'Plan slides');

    final plan = s.planner.calls.single;
    expect(plan['mode'], 'auto');
    expect(plan['count'], 3);
    expect(find.text('Slide plan'), findsOneWidget);
    expect(find.text('Bagan: a city of temples'), findsOneWidget);
    expect(find.text('3 slides · Tidal Ink · about 3 minutes'), findsOneWidget);

    // hide the last slide: it stays in the plan but leaves the deck
    await tester.drag(find.text('Point 2'), const Offset(-300, 0));
    await settle(tester);
    expect(find.text('2 slides · Tidal Ink · about 2 minutes'), findsOneWidget);

    await _tap(tester, 'Write scripts');
    final scripts = s.planner.calls.last;
    expect(scripts['path'], endsWith('/scripts'));
    expect((scripts['slides'] as List).length, 2);
    expect(scripts['tone'], 'Friendly');
    expect(find.text('Script and transitions'), findsOneWidget);
    expect(find.text('Say Point 1.'), findsOneWidget);
    expect(find.text('Push'), findsOneWidget);

    await tester.ensureVisible(find.text('Make slides'));
    await tester.tap(find.text('Make slides'));
    await settle(tester, 3);
    expect(find.text('Making your slides'), findsOneWidget);
    // the demo designer asks for the count and theme; the plan answers
    for (var i = 0; i < 40 && find.text('Your deck is ready').evaluate().isEmpty; i++) {
      await settle(tester, 10);
    }
    expect(find.text('Your deck is ready'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    final saved = SlidesDraft.fromJson(jsonDecode(prefs.getString(SlidesDraftStore.key)!) as Map<String, dynamic>);
    expect(saved.step, SlidesStep.generation);
    final deck = (await s.repo.decks()).firstWhere((d) => d.id == saved.deckId);
    expect(deck.themeName, 'Tidal Ink');
    expect((s.repo as _Recording).answers, ['2 slides', 'Tidal Ink'], reason: 'the plan answers what the designer asks');

    await _tap(tester, 'Refine in Slides');
    expect(s.opened, [deck.id]);
  });

  testWidgets('slide by slide: the user adds each slide and the planner fills it in', (tester) async {
    final s = await _pump(tester);
    await tester.enterText(find.byType(TextField), 'Bagan');
    await _tap(tester, 'Slide by slide');
    await _tap(tester, 'Start planning');
    expect(s.planner.calls, isEmpty);
    expect(find.text('Add your first slide'), findsOneWidget);

    await _tap(tester, 'Add slide');
    await tester.enterText(find.byType(TextField).last, 'The 2016 earthquake');
    await _tap(tester, 'Add slide');
    final add = s.planner.calls.single;
    expect(add['mode'], 'single');
    expect(add['at'], 0);
    expect(add['topic'], 'The 2016 earthquake');
    expect(find.text('The 2016 earthquake'), findsOneWidget);
    expect(find.text('Image + text'), findsOneWidget);
  });

  testWidgets('editing a slide: layout, and a rewrite by the planner', (tester) async {
    await _pump(tester, saved: SlidesDraft(prompt: 'Bagan', step: SlidesStep.plan, slides: [GuidedSlide(title: 'Temples', content: 'Old.', direction: 'Bullets')]));
    await _tap(tester, 'Temples');
    await _tap(tester, 'Chart');
    await _tap(tester, 'Rewrite');
    expect(find.text('About Temples.'), findsOneWidget, reason: 'the sheet shows the new words');
    await _tap(tester, 'Done');
    expect(find.text('Chart'), findsNothing, reason: 'the rewrite brought its own layout');
    expect(find.text('Image + text'), findsOneWidget);
  });

  testWidgets('a script can be made shorter, and a transition picked with a preview', (tester) async {
    final s = await _pump(tester, saved: SlidesDraft(prompt: 'Bagan', step: SlidesStep.scripts, slides: [
      GuidedSlide(title: 'Bagan', script: 'Good morning everyone.', transition: 'Fade'),
      GuidedSlide(title: 'Temples', script: 'Over two hundred years, they built ten thousand temples.', transition: 'Push'),
    ]));
    expect(find.text('Script and transitions'), findsOneWidget);
    await _tap(tester, 'Temples');
    await _tap(tester, 'Shorter');
    final call = s.planner.calls.single;
    expect(call['only'], 1);
    expect(call['length'], 'shorter');
    expect(call['current'], startsWith('Over two hundred'));
    expect(find.text('A shorter take.'), findsWidgets);
    await _tap(tester, 'Zoom');
    expect(find.bySemanticsLabel('Zoom transition preview'), findsOneWidget);
    await _tap(tester, 'Done');
    expect(find.text('Zoom'), findsOneWidget);
  });

  testWidgets("a deck isn't made while a slide has no script", (tester) async {
    final s = await _pump(tester, saved: SlidesDraft(prompt: 'Bagan', step: SlidesStep.scripts, slides: [GuidedSlide(title: 'Bagan', script: '')]));
    final before = (await s.repo.decks()).length;
    await _tap(tester, 'Make slides');
    expect(find.text('Every slide needs a script. Write the missing ones first.'), findsOneWidget);
    expect(find.text('Script and transitions'), findsOneWidget);
    expect((await s.repo.decks()).length, before);
  });

  testWidgets('coming back to a deck being made follows it instead of starting another', (tester) async {
    final repo = DemoOctoSlidesRepository(pace: const Duration(milliseconds: 1));
    expect((await repo.decks()).length, 2);
    final id = await repo.start('Bagan', const []);
    await _pump(tester, repo: repo, saved: SlidesDraft(prompt: 'Bagan', theme: 'Solar Noir', step: SlidesStep.generation, deckId: id, slides: [
      for (final t in ['A', 'B', 'C']) GuidedSlide(title: t, script: 'x'),
    ]));
    for (var i = 0; i < 40 && find.text('Your deck is ready').evaluate().isEmpty; i++) {
      await settle(tester, 10);
    }
    expect(find.text('Your deck is ready'), findsOneWidget);
    final decks = await repo.decks();
    expect(decks.length, 3, reason: 'the two sample decks and this one, no second');
    expect(decks.firstWhere((d) => d.id == id).themeName, 'Solar Noir');
  });

  testWidgets("every step's header has the app's menu, the credits and the account", (tester) async {
    final credits = ValueNotifier<int?>(1240);
    var account = 0;
    await _pump(
      tester,
      saved: SlidesDraft(prompt: 'Bagan', step: SlidesStep.plan, slides: [GuidedSlide(title: 'Temples')]),
      chrome: SlidesChrome(
        menu: (_) => const Drawer(child: Text('The sidebar')),
        credits: credits,
        account: (_) => IconButton(tooltip: 'Settings', onPressed: () => account++, icon: const Icon(Icons.person)),
      ),
    );
    expect(find.bySemanticsLabel('1,240 OctoCredits'), findsOneWidget);
    credits.value = 840;
    await settle(tester, 10);
    expect(find.bySemanticsLabel('840 OctoCredits'), findsOneWidget, reason: 'the pill follows the account');
    await tester.tap(find.byTooltip('Settings'));
    expect(account, 1);
    await tester.tap(find.byTooltip('Menu'));
    await settle(tester, 10);
    expect(find.text('The sidebar'), findsOneWidget);
  });

  testWidgets('without the app (tests, other hosts) the header is just back and the steps', (tester) async {
    await _pump(tester);
    expect(find.byTooltip('Menu'), findsNothing);
    expect(find.byTooltip('Close'), findsOneWidget);
  });

  testWidgets("Slides' chat and Your decks carry the menu, credits and account too", (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});
    final repo = DemoOctoSlidesRepository(pace: const Duration(milliseconds: 1));
    final chrome = SlidesChrome(
      menu: (_) => const Drawer(child: Text('The sidebar')),
      credits: ValueNotifier<int?>(12400),
      account: (_) => IconButton(tooltip: 'Settings', onPressed: () {}, icon: const Icon(Icons.person)),
    );
    Widget scoped(Widget child) => OsThemeScope(child: SlidesChromeScope(chrome: chrome, child: child));
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(navigatorKey: nav, home: scoped(ChatScreen(repository: repo, onOpenDecks: () {}))));
    await settle(tester, 10);
    expect(find.byTooltip('Menu'), findsOneWidget, reason: 'the first Slides screen opens the menu');
    expect(find.bySemanticsLabel('12,400 OctoCredits'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsOneWidget);
    expect(tester.takeException(), isNull, reason: 'it all fits a small phone');
    await tester.tap(find.byTooltip('Menu'));
    await settle(tester, 10);
    expect(find.text('The sidebar'), findsOneWidget);

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => scoped(ChatScreen(repository: repo, deckId: 'demo-0'))));
    await settle(tester, 20);
    expect(find.byType(BackButton), findsOneWidget, reason: 'a deck opened from it goes back');
    expect(find.bySemanticsLabel('12,400 OctoCredits'), findsWidgets);

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => scoped(DecksPage(repository: repo, onOpen: (_) {}, onNew: () {}))));
    await settle(tester, 20);
    expect(find.text('Your decks'), findsWidgets);
    expect(find.bySemanticsLabel('12,400 OctoCredits'), findsWidgets);
  });

  test('the module mounts guided slides only with a planner', () {
    final off = OctoSlidesModule(repository: DemoOctoSlidesRepository());
    expect(off.guidedApi.available, isFalse);
    final on = OctoSlidesModule(repository: DemoOctoSlidesRepository(), guidedApiBase: 'https://api.test/api');
    expect(on.guidedApi.available, isTrue);
    expect(on.routes().map((r) => (r as dynamic).path), contains('/slides/guided'));
  });
}
