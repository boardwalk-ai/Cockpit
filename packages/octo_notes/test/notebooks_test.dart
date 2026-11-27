import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:octo_notes/src/presentation/notebooks/notebooks_page.dart';

late GoRouter _router;

Widget _app([String at = '/notes/notebooks']) {
  _router = GoRouter(
    initialLocation: at,
    routes: [
      GoRoute(path: '/notes', builder: (_, _) => const Scaffold(body: Text('HOME')), routes: [
        GoRoute(path: 'notebooks', builder: (_, s) => NotebooksPage(manage: s.uri.queryParameters['manage'])),
        GoRoute(path: 'notebook', builder: (_, s) => Scaffold(body: Text('READER ${s.uri.query}'))),
        GoRoute(path: 'session', builder: (_, s) => Scaffold(body: Text('SESSION ${s.uri.query}'))),
        GoRoute(path: 'finalize', builder: (_, s) => Scaffold(body: Text('FINALIZE ${s.uri.query}'))),
        GoRoute(path: 'final', builder: (_, s) => Scaffold(body: Text('FINAL ${s.uri.query}'))),
      ]),
    ],
  );
  return ProviderScope(child: MaterialApp.router(routerConfig: _router));
}

Future<void> _settle(WidgetTester tester, [int ms = 1600]) async {
  for (var t = 0; t < ms; t += 100) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    final font = FontLoader('packages/cockpit_ui/PlusJakartaSans');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('packages/cockpit_ui/assets/fonts/PlusJakartaSans-$w.ttf'));
    }
    await font.load();
  });

  setUp(() {});

  Future<void> phone(WidgetTester tester, [String at = '/notes/notebooks']) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(_app(at));
    await _settle(tester, 800);
  }

  testWidgets('no server: an empty shelf, no sample courses', (tester) async {
    await phone(tester);
    expect(find.text('Notebooks'), findsOneWidget);
    expect(find.text('New session'), findsOneWidget);
    expect(find.text('No pages match'), findsOneWidget);
    expect(find.text('Biology 101'), findsNothing);
    expect(find.text('Cellular respiration'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
