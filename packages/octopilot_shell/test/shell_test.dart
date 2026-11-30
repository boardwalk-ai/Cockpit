import 'dart:async';
import 'dart:math' as math;

import 'package:cockpit_module/cockpit_module.dart' show HostMenuButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:octopilot_shell/octopilot_shell.dart';

class Harness {
  Harness({ShellAccount? account, this.extra = const []})
    : account = ValueNotifier(account),
      theme = ValueNotifier(ThemeMode.dark);

  final ValueNotifier<ShellAccount?> account;

  /// More modules, after the usual ones.
  final List<ShellModuleEntry> extra;
  final ValueNotifier<ThemeMode> theme;
  final chat = DemoMainChat(wordDelay: const Duration(milliseconds: 10));
  final voice = DemoVoiceEngine(
    wordTime: const Duration(milliseconds: 20),
    frame: const Duration(milliseconds: 10),
  );
  final opened = <String>[];
  var deleted = 0;
  String? savedVoice;
  var aiSettings = 0;

  late final services = ShellServices(
    chat: chat,
    voice: voice,
    voices: const [
      ShellVoice(id: 'marc', name: 'Marc', colors: [Colors.red, Colors.orange]),
      ShellVoice(
        id: 'sarah',
        name: 'Sarah',
        female: true,
        colors: [Colors.pink, Colors.amber],
      ),
    ],
    onVoiceChanged: (id) => savedVoice = id,
    greeter: lateNightGreeter(),
    modules: [
      const ShellModuleEntry(
        id: 'ghostwriter',
        mode: ShellMode.create,
        title: 'GhostWriter',
        description: 'Essays with AI',
        icon: Icons.edit,
        path: '/ghostwriter',
      ),
      const ShellModuleEntry(
        id: 'slides',
        mode: ShellMode.create,
        title: 'Slides',
        description: 'Decks',
        icon: Icons.slideshow,
      ),
      const ShellModuleEntry(
        id: 'study_studio',
        mode: ShellMode.learn,
        title: 'Study Studio',
        description: 'Flashcards',
        icon: Icons.school,
      ),
      ...extra,
    ],
    account: account,
    themeMode: theme,
    setThemeMode: (mode) => theme.value = mode,
    onAiSettings: (_) => aiSettings++,
    onSignOut: () async {},
    onDeleteAccount: (_) async => deleted++,
  )..currentModule.addListener(_seen);

  /// The modules shown, in order (the shell switches tabs itself).
  void _seen() {
    final id = services.currentModule.value;
    if (id != null && (opened.isEmpty || opened.last != id)) opened.add(id);
  }

  Future<void> pump(
    WidgetTester tester, {
    List<RouteBase> routes = const [],
    Map<String, String> lastLocations = const {},
    void Function(String moduleId, String location)? onModuleLocation,
  }) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    // The glows and the orb move forever; with reduced motion they hold
    // still, so frames can settle.
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpWidget(
      OctopilotShellApp(
        services: services,
        lastLocations: lastLocations,
        onModuleLocation: onModuleLocation,
        moduleRoutes: [
          ...routes,
          if (routes.isEmpty)
            GoRoute(
              path: '/ghostwriter',
              builder: (_, _) => const Scaffold(body: Text('GhostWriter here')),
            ),
          GoRoute(
            path: '/backpack',
            builder: (_, _) => const Scaffold(body: Text('Backpack here')),
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
  }
}

const ada = ShellAccount(
  name: 'Ada Lovelace',
  email: 'ada@test',
  plan: 'Pro Monthly',
  credits: 12400,
);

void main() {
  testWidgets('home is the chat: the day, input, Live, model', (tester) async {
    await Harness(account: ada).pump(tester);

    expect(find.text('Ask about your notes, studios and classes'), findsOneWidget);
    const days = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    expect(find.textContaining('${days[DateTime.now().weekday - 1]}, ${DateTime.now().day} '), findsOneWidget,
        reason: 'the day is the title');
    expect(find.text('AL'), findsOneWidget, reason: 'the account initials');
    expect(find.textContaining(', Ada'), findsNothing, reason: 'no greeting');
    expect(find.text('Ask anything'), findsOneWidget);
    expect(find.byTooltip('Talk live'), findsOneWidget);
    expect(find.text('GPT-6 Luna'), findsOneWidget, reason: 'the default model');
    expect(find.text('Tap to talk'), findsNothing, reason: 'no orb on home');
  });

  testWidgets('the menu lists every module, then the history', (tester) async {
    final h = Harness(
      account: ada,
      extra: const [
        ShellModuleEntry(
          id: 'backpack',
          mode: ShellMode.organize,
          title: 'Backpack',
          description: 'Subjects and files',
          icon: Icons.backpack_outlined,
          path: '/backpack',
        ),
      ],
    );
    await h.pump(tester);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('GhostWriter'), findsOneWidget);
    expect(find.text('Backpack'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Tools'), findsNothing, reason: 'no categories');

    await tester.tap(find.text('Backpack'));
    await tester.pumpAndSettle();
    expect(h.opened, ['backpack']);
    expect(find.text('Backpack here'), findsOneWidget);
  });

  testWidgets('the model sheet picks a model and a thinking level', (tester) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    await tester.tap(find.text('GPT-6 Luna'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Claude Sonnet 5.5'));
    // The tick shows a moment, then the sheet closes.
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    expect(h.services.chatModel.value, 'anthropic/claude-sonnet-5.5');
    expect(find.text('Claude Sonnet 5.5'), findsOneWidget, reason: 'the button shows it');
  });

  testWidgets('away from home the orb waits as a pill; a tap opens voice', (
    tester,
  ) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    expect(find.bySemanticsLabel('Ask Octo'), findsNothing, reason: 'home has the orb');

    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GhostWriter'));
    await tester.pumpAndSettle();
    expect(find.text('GhostWriter here'), findsOneWidget);
    expect(find.bySemanticsLabel('Ask Octo'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Ask Octo'));
    await tester.pumpAndSettle();
    // Voice mode is open: its orb, and no pill over it.
    expect(find.byType(VoiceOrb), findsWidgets);
    expect(find.bySemanticsLabel('Ask Octo'), findsNothing);

    // Back on the page, the pill waits again.
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Ask Octo'), findsOneWidget);
    // Voice mode's own timers run out.
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('the pill sits above a bar of system buttons, where taps reach it', (
    tester,
  ) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    // A phone with ◁ ○ ▢ buttons: 48 px at the foot belong to the system.
    tester.view.viewPadding = const FakeViewPadding(bottom: 48);
    tester.view.padding = const FakeViewPadding(bottom: 48);
    addTearDown(tester.view.resetViewPadding);
    addTearDown(tester.view.resetPadding);
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('GhostWriter'));
    await tester.pumpAndSettle();

    final pill = tester.getRect(find.bySemanticsLabel('Ask Octo'));
    expect(pill.bottom, lessThanOrEqualTo(844 - 48), reason: 'clear of the system bar');
    expect(pill.height, greaterThanOrEqualTo(24), reason: 'big enough to tap');
    await tester.tapAt(pill.center);
    await tester.pumpAndSettle();
    expect(find.byType(VoiceOrb), findsWidgets, reason: 'the tap opened voice mode');
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('chatting streams a reply and keeps it in the history', (
    tester,
  ) async {
    final h = Harness(account: ada);
    await h.pump(tester);

    await tester.enterText(find.byType(TextField), 'How do I write an essay?');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump();
    expect(find.text('How do I write an essay?'), findsOneWidget);
    expect(find.text('Ask about your notes, studios and classes'), findsNothing);
    expect(find.byTooltip('Stop'), findsOneWidget);

    await pumpUntil(tester, find.byTooltip('Talk live'));
    expect(find.textContaining('pick Essays'), findsOneWidget);
    expect(find.byTooltip('Talk live'), findsOneWidget, reason: 'empty box: Live');

    // The history has it; a new chat brings the greeting back.
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    expect(find.text('How do I write an essay?'), findsNWidgets(2));
    await tester.tap(find.byTooltip('New chat').last);
    await tester.pumpAndSettle();
    expect(find.text('Ask about your notes, studios and classes'), findsOneWidget);

    // Reopen it from the history.
    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('How do I write an essay?'));
    await tester.pumpAndSettle();
    expect(find.textContaining('pick Essays'), findsOneWidget);
  });

  testWidgets('stop keeps what was said', (tester) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    await tester.enterText(find.byType(TextField), 'hello');
    await tester.pump();
    await tester.tap(find.byTooltip('Send'));
    await tester.pump(const Duration(milliseconds: 35));
    await tester.tap(find.byTooltip('Stop'));
    await tester.pumpAndSettle();

    expect(find.byTooltip('Talk live'), findsOneWidget);
    expect(find.textContaining("I'm Octo"), findsOneWidget);
    expect(find.textContaining('What would you like to do?'), findsNothing);
  });

  testWidgets('chats can be renamed, searched and deleted', (tester) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    for (final text in ['first question', 'second question']) {
      h.services.conversation.newChat();
      await tester.enterText(find.byType(TextField), text);
      await tester.pump();
      await tester.tap(find.byTooltip('Send'));
      await pumpUntil(tester, find.byTooltip('Talk live'));
    }

    await tester.tap(find.byTooltip('Menu'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Search chats'),
      'first',
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Chat options'), findsOneWidget);

    await tester.tap(find.byTooltip('Chat options'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Rename'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'Renamed');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(h.chat.threads.value.map((t) => t.title), contains('Renamed'));

    await tester.enterText(find.widgetWithText(TextField, 'first'), '');
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Chat options').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete').last);
    await tester.pumpAndSettle();
    expect(h.chat.threads.value.map((t) => t.title), ['Renamed']);
    expect(
      h.services.conversation.isEmpty,
      isTrue,
      reason: 'the open chat was the deleted one',
    );
  });

  testWidgets('settings: account, theme, AI, delete account', (tester) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();

    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.text('ada@test'), findsOneWidget);
    expect(find.text('Pro Monthly'), findsOneWidget);

    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(h.theme.value, ThemeMode.light);
    final context = tester.element(find.text('Settings'));
    expect(Theme.of(context).brightness, Brightness.light);

    await tester.tap(find.text('Model and personality'));
    expect(h.aiSettings, 1);
    expect(find.text('Notifications'), findsNothing, reason: 'not wired');

    await tester.scrollUntilVisible(find.text('Delete account'), 100);
    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    expect(find.text('Delete your account?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(h.deleted, 0);

    await tester.tap(find.text('Delete account'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete account').last);
    await tester.pumpAndSettle();
    expect(h.deleted, 1);
  });

  testWidgets('signed out, settings offer no account actions', (tester) async {
    await Harness().pump(tester);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Not signed in'), findsOneWidget);
    expect(find.text('Sign out'), findsNothing);
    expect(find.text('Delete account'), findsNothing);
  });

  testWidgets('voice: greets, then hold to talk; the turn lands in the chat', (
    tester,
  ) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    final greeting = lateNightGreeter().take(name: 'Ada');

    await tester.tap(find.byTooltip('Talk live'));
    await pumpUntil(tester, find.text(greeting));
    await pumpUntil(tester, find.text('Hold to talk'));
    expect(h.chat.threads.value, isEmpty, reason: 'a greeting is not a turn');

    final hold = await tester.startGesture(
      tester.getCenter(find.byType(VoiceOrb).last),
    );
    await pumpUntil(tester, find.text('Listening'));
    await pumpUntil(tester, find.text('How do I write an essay here?'));
    // Still held: nothing is sent yet.
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('Listening'), findsOneWidget);
    await hold.up();
    await pumpUntil(tester, find.text('Speaking'));
    expect(h.chat.threads.value.single.title, 'How do I write an essay here?');
    await pumpUntil(tester, find.text('Hold to talk'));

    await tester.tap(find.byTooltip('End voice'));
    await tester.pumpAndSettle();
    expect(find.text('How do I write an essay here?'), findsOneWidget);
    expect(find.textContaining('pick Essays'), findsOneWidget);
    // Voice mode's own timers run out.
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('voice: type instead opens the message box', (tester) async {
    await Harness(account: ada).pump(tester);
    await tester.tap(find.byTooltip('Talk live'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.tap(find.byTooltip('Type instead'));
    await tester.pumpAndSettle();
    final box = tester.widget<TextField>(find.byType(TextField));
    expect(box.focusNode?.hasFocus, isTrue, reason: 'back home, typing');
  });

  testWidgets('a voice is picked in settings, heard, and remembered', (
    tester,
  ) async {
    final h = Harness(account: ada);
    await h.pump(tester);
    final haptics = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          haptics.add(call.arguments as String);
        }
        return null;
      },
    );
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('Voice'), findsOneWidget);
    expect(find.text('Marc'), findsOneWidget, reason: 'the first by default');

    await tester.tap(find.text('Voice'));
    await tester.pumpAndSettle();
    expect(find.text('Tap one to hear it.'), findsOneWidget);
    await tester.tap(find.text('Sarah'));
    await pumpUntil(tester, find.text('Female'));
    expect(h.services.voiceId.value, 'sarah');
    expect(h.savedVoice, 'sarah');
    expect(haptics, contains('HapticFeedbackType.selectionClick'));
    // Let the hello finish.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
  });

  testWidgets('voice: the reply shows only once its voice is ready', (
    tester,
  ) async {
    final h = Harness(account: ada);
    final ready = Completer<void>();
    final slow = _SlowVoice(h.voice, ready.future);
    final services = await _pumpVoice(tester, h, slow);

    await _holdAndSay(tester);
    await pumpUntil(tester, find.text('Thinking'));
    // The text reply is in, the voice is not: still thinking, nothing said.
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(services.conversation.replying, isFalse);
    expect(find.text('Thinking'), findsOneWidget);
    expect(find.textContaining('pick Essays'), findsNothing);

    ready.complete();
    await pumpUntil(tester, find.text('Speaking'));
    expect(find.textContaining('pick Essays'), findsOneWidget);
    await tester.tap(find.byTooltip('End voice'));
    await tester.pumpAndSettle();
  });

  testWidgets('voice: a hold that hears nothing sends nothing', (tester) async {
    final h = Harness(account: ada);
    final deaf = _DeafVoice(h.voice);
    final services = await _pumpVoice(tester, h, deaf);

    final hold = await tester.startGesture(
      tester.getCenter(find.byType(VoiceOrb).last),
    );
    await pumpUntil(tester, find.text('Listening'));
    await hold.up();
    await pumpUntil(tester, find.textContaining("I didn't catch that"));
    expect(services.conversation.messages, isEmpty);
    final listens = deaf.listens;
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(deaf.listens, listens, reason: 'the mic opens only while held');
    await tester.tap(find.byTooltip('End voice'));
    await tester.pumpAndSettle();
  });

  testWidgets('voice: the recognizer stopping mid-hold is asked again', (
    tester,
  ) async {
    final h = Harness(account: ada);
    final choppy = _ChoppyVoice(h.voice);
    final services = await _pumpVoice(tester, h, choppy);

    final hold = await tester.startGesture(
      tester.getCenter(find.byType(VoiceOrb).last),
    );
    await pumpUntil(tester, find.text('make an essay'));
    await hold.up();
    await pumpUntil(tester, find.text('Thinking'));
    expect(services.conversation.messages.first.text, 'make an essay');
    expect(choppy.listens, 2);
    await tester.tap(find.byTooltip('End voice'));
    await tester.pumpAndSettle();
  });

  test('greetings fit the time and the name', () {
    final night = Greeter(clock: () => DateTime(2026, 1, 1, 23));
    expect(night.choices(), contains('Hey night owl. What are we working on?'));
    expect(
      night.choices(),
      isNot(contains('Good morning! How can I help you?')),
    );
    expect(
      night.choices().where((g) => g.contains('{name}')),
      isEmpty,
      reason: 'no name, no presets that need one',
    );
    expect(
      night.choices(name: 'Ada'),
      contains("Still up, Ada? Let's get it done."),
    );

    final morning = Greeter(clock: () => DateTime(2026, 1, 1, 7));
    expect(
      morning.choices(name: 'Ada'),
      contains('Morning, Ada. Coffee ready? What are we working on?'),
    );

    // Never the same twice in a row; the one picked ahead is what is said.
    final g = Greeter(
      random: math.Random(3),
      clock: () => DateTime(2026, 1, 1, 14),
    );
    var last = g.take();
    for (var i = 0; i < 20; i++) {
      final ahead = g.upcoming();
      final now = g.take();
      expect(now, ahead);
      expect(now, isNot(last));
      last = now;
    }
  });

  test('credits are written short', () {
    expect(formatCredits(980), '980');
    expect(formatCredits(1240), '1,240');
    expect(formatCredits(12400), '12.4k');
    expect(formatCredits(250000), '250k');
  });

  group('modules are tabs', () {
    const backpack = ShellModuleEntry(
      id: 'backpack',
      mode: ShellMode.organize,
      title: 'Backpack',
      description: 'Subjects and files',
      icon: Icons.backpack_outlined,
      path: '/backpack',
    );
    // GhostWriter: a first page with the app's menu, and an essay page with
    // a field to type in.
    final routes = <RouteBase>[
      GoRoute(
        path: '/ghostwriter',
        builder: (context, _) => Scaffold(
          appBar: AppBar(leading: const HostMenuButton(), title: const Text('GhostWriter here')),
          body: TextButton(onPressed: () => context.push('/ghostwriter/essay'), child: const Text('Open essay')),
        ),
      ),
      GoRoute(
        path: '/ghostwriter/essay',
        builder: (_, _) => Scaffold(
          appBar: AppBar(actions: const [HostMenuButton()], title: const Text('Essay here')),
          body: const TextField(),
        ),
      ),
    ];
    Finder menu() => find.byTooltip('Menu').hitTestable();

    Future<void> openFromMenu(WidgetTester tester, String title) async {
      await tester.tap(menu());
      await tester.pumpAndSettle();
      await tester.tap(find.text(title).hitTestable());
      await tester.pumpAndSettle();
    }

    testWidgets('a module opens where it was left, typing and all', (tester) async {
      final h = Harness(account: ada, extra: const [backpack]);
      await h.pump(tester, routes: [
        ...routes,
        GoRoute(
          path: '/backpack',
          builder: (_, _) => Scaffold(appBar: AppBar(leading: const HostMenuButton()), body: const Text('Backpack here')),
        ),
      ]);

      await openFromMenu(tester, 'GhostWriter');
      expect(find.text('GhostWriter here'), findsOneWidget);
      await tester.tap(find.text('Open essay'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'my half-written essay');

      // Away to another module and back, both through the sidebar.
      await openFromMenu(tester, 'Backpack');
      expect(find.text('Backpack here').hitTestable(), findsOneWidget);
      await openFromMenu(tester, 'GhostWriter');
      expect(find.text('Essay here').hitTestable(), findsOneWidget, reason: 'the page it was left on');
      expect(find.text('my half-written essay'), findsOneWidget, reason: 'and what was typed');
      expect(h.opened, ['ghostwriter', 'backpack', 'ghostwriter']);

      // Back: the module's own pages first, then Home (not out of the app).
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('GhostWriter here').hitTestable(), findsOneWidget);
      expect(await tester.binding.handlePopRoute(), isTrue, reason: 'handled: the app stays open');
      await tester.pumpAndSettle();
      expect(h.services.currentModule.value, isNull, reason: 'Home');
      expect(find.text('GhostWriter here').hitTestable(), findsNothing);
      expect(find.byTooltip('Talk live').hitTestable(), findsOneWidget, reason: "Home's Live button");
      expect(tester.takeException(), isNull);
    });

    testWidgets('every module page can open the sidebar; it marks the module on screen', (tester) async {
      final h = Harness(account: ada, extra: const [backpack]);
      await h.pump(tester, routes: routes);
      await openFromMenu(tester, 'GhostWriter');
      await tester.tap(find.text('Open essay'));
      await tester.pumpAndSettle();
      expect(menu(), findsOneWidget, reason: 'the essay page has the menu too');
      await tester.tap(menu());
      await tester.pumpAndSettle();
      final marked = find.ancestor(
        of: find.text('GhostWriter'),
        matching: find.byWidgetPredicate((w) => w is Semantics && (w.properties.selected ?? false)),
      );
      expect(marked, findsOneWidget, reason: 'the module on screen is marked selected');
    });

    testWidgets('after a restart a module opens where it was left', (tester) async {
      final seen = <String, String>{};
      final h = Harness(account: ada);
      await h.pump(
        tester,
        routes: routes,
        lastLocations: const {'ghostwriter': '/ghostwriter/essay'},
        onModuleLocation: (id, at) => seen[id] = at,
      );
      await openFromMenu(tester, 'GhostWriter');
      expect(find.text('Essay here').hitTestable(), findsOneWidget);
      expect(seen, {'ghostwriter': '/ghostwriter/essay'});
    });

    test('pages go to the tab of the module whose path they are under', () {
      final tabs = shellTabs(
        [
          GoRoute(path: '/notes', builder: (_, _) => const SizedBox()),
          GoRoute(path: '/deck', builder: (_, _) => const SizedBox()),
          GoRoute(path: '/backpack', builder: (_, _) => const SizedBox()),
          GoRoute(path: '/slides', builder: (_, _) => const SizedBox()),
          GoRoute(path: '/elsewhere', builder: (_, _) => const SizedBox()),
        ],
        const [
          ShellModuleEntry(id: 'notes', mode: ShellMode.create, title: 'Notes', description: '', icon: Icons.notes, path: '/notes', alsoPaths: ['/deck']),
          ShellModuleEntry(id: 's', mode: ShellMode.create, title: 'S', description: '', icon: Icons.school, path: '/s'),
          backpack,
          ShellModuleEntry(id: 'slides', mode: ShellMode.create, title: 'Slides', description: '', icon: Icons.slideshow, path: '/slides'),
        ],
      );
      String paths(ShellTab t) => [for (final r in t.routes) (r as GoRoute).path].join(',');
      expect([for (final t in tabs) t.moduleId], [null, 'notes', 'backpack', 'slides']);
      expect(paths(tabs[0]), '/,/mode/:mode,/elsewhere');
      expect(paths(tabs[1]), '/notes,/deck');
      expect(paths(tabs[3]), '/slides', reason: "'/s' doesn't take '/slides'");
    });
  });
}

/// Pumps frames until [finder] finds something (at most ~6 s).
Future<void> pumpUntil(WidgetTester tester, Finder finder) async {
  for (var i = 0; i < 300; i++) {
    if (finder.evaluate().isNotEmpty) return;
    await tester.pump(const Duration(milliseconds: 20));
  }
  fail('never found: $finder');
}

/// Hears like [inner], but its voice is ready only when [ready] completes.
class _SlowVoice implements VoiceEngine {
  _SlowVoice(this.inner, this.ready);

  final VoiceEngine inner;
  final Future<void> ready;

  @override
  Future<String?> listen({
    required ValueChanged<String> onPartial,
    required ValueChanged<double> onLevel,
    bool held = false,
  }) => inner.listen(onPartial: onPartial, onLevel: onLevel, held: held);

  @override
  void finishListening() => inner.finishListening();

  /// Greetings ([keep]) are ready at once; replies wait for [ready].
  @override
  Future<Speech> prepare(
    String text, {
    required String voice,
    bool keep = false,
  }) async {
    if (!keep) await ready;
    return inner.prepare(text, voice: voice, keep: keep);
  }

  @override
  Future<void> play(
    Speech speech, {
    required ValueChanged<double> onLevel,
    required ValueChanged<double> onProgress,
  }) => inner.play(speech, onLevel: onLevel, onProgress: onProgress);

  @override
  void stop() => inner.stop();
}

/// A microphone that never hears anything.
class _DeafVoice extends _SlowVoice {
  _DeafVoice(VoiceEngine inner) : super(inner, Future.value());

  var listens = 0;
  Completer<void>? _released;

  @override
  Future<String?> listen({
    required ValueChanged<String> onPartial,
    required ValueChanged<double> onLevel,
    bool held = false,
  }) async {
    listens++;
    await (_released = Completer<void>()).future;
    return null;
  }

  @override
  void finishListening() => _release();

  @override
  void stop() {
    _release();
    super.stop();
  }

  void _release() {
    if (!(_released?.isCompleted ?? true)) _released!.complete();
  }
}

/// A recognizer that stops by itself after two words, while the orb is held.
class _ChoppyVoice extends _SlowVoice {
  _ChoppyVoice(VoiceEngine inner) : super(inner, Future.value());

  var listens = 0;
  Completer<void>? _released;

  @override
  Future<String?> listen({
    required ValueChanged<String> onPartial,
    required ValueChanged<double> onLevel,
    bool held = false,
  }) async {
    listens++;
    if (listens == 1) {
      onPartial('make an');
      return 'make an';
    }
    onPartial('essay');
    await (_released = Completer<void>()).future;
    return 'essay';
  }

  @override
  void finishListening() => _release();

  @override
  void stop() {
    _release();
    super.stop();
  }

  void _release() {
    if (!(_released?.isCompleted ?? true)) _released!.complete();
  }
}

/// The same greeting every run: late at night, the same random picks.
Greeter lateNightGreeter() =>
    Greeter(random: math.Random(1), clock: () => DateTime(2026, 1, 1, 23));

/// Voice mode open on [engine], past its greeting.
Future<ShellServices> _pumpVoice(
  WidgetTester tester,
  Harness h,
  VoiceEngine engine,
) async {
  final services = ShellServices(
    chat: h.chat,
    voice: engine,
    modules: h.services.modules,
    account: h.account,
    themeMode: h.theme,
    setThemeMode: (_) {},
    greeter: lateNightGreeter(),
  );
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  tester.platformDispatcher.accessibilityFeaturesTestValue =
      const FakeAccessibilityFeatures(disableAnimations: true);
  addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
  await tester.pumpWidget(OctopilotShellApp(services: services));
  await tester.pumpAndSettle();
  await tester.tap(find.byTooltip('Talk live'));
  await pumpUntil(tester, find.text('Hold to talk'));
  return services;
}

/// Holds the orb until the demo question is heard, then lets go.
Future<void> _holdAndSay(WidgetTester tester) async {
  final hold = await tester.startGesture(
    tester.getCenter(find.byType(VoiceOrb).last),
  );
  await pumpUntil(tester, find.text('How do I write an essay here?'));
  await hold.up();
}
