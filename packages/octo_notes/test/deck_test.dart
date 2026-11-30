import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:octo_notes/src/application/deck_studios.dart';
import 'package:octo_notes/src/application/note_finder.dart';
import 'package:octo_notes/src/application/session_providers.dart';
import 'package:octo_notes/src/data/api/notes_api_client.dart';
import 'package:octo_notes/src/data/api/octo_notes_api.dart';
import 'package:octo_notes/src/presentation/notebooks/notebooks_page.dart';

OctoNotesApi _api() => OctoNotesApi(NotesApiClient(
      baseUrl: 'http://api.test',
      tokenProvider: () async => 'tok',
      httpClient: MockClient((r) async {
        final path = r.url.path;
        if (path == '/v1/deck/items') {
          return http.Response(jsonEncode([
            {'id': 'd1', 'kind': 'notebook', 'ref': 'c1', 'title': 'Biology 101', 'createdAt': '2026-11-01T00:00:00Z'},
            {'id': 'd2', 'kind': 'file', 'title': 'Lab handout.pdf', 'mime': 'application/pdf', 'bytes': 2400000, 'createdAt': '2026-11-01T00:00:00Z'},
          ]), 200);
        }
        if (path == '/v1/deck/destinations') {
          return http.Response(jsonEncode([
            {'ref': 'studio:s9', 'kind': 'studyStudio', 'title': 'Organic Chemistry', 'subtitle': 'Chemistry'},
          ]), 200);
        }
        if (path == '/v1/courses') {
          return http.Response(jsonEncode([
            {'id': 'c1', 'name': 'Biology 101', 'code': 'BIO 101', 'color': '#7F77DD'},
          ]), 200);
        }
        if (path == '/v1/sessions') return http.Response(jsonEncode({'items': [], 'nextCursor': null}), 200);
        if (path == '/v1/deck/search') {
          return http.Response(jsonEncode({'items': [{'sessionId': 'sx', 'score': 0.8}]}), 200);
        }
        return http.Response('{}', 404);
      }),
    ));

void main() {
  testWidgets('The Shelf: saved notebooks, studios and files on one shelf', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(initialLocation: '/deck', routes: [
      GoRoute(path: '/deck', builder: (_, _) => const DeckPage()),
      GoRoute(path: '/notes/notebook', builder: (_, s) => Scaffold(body: Text('READER ${s.uri.query}'))),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [octoNotesApiProvider.overrideWithValue(_api())],
      child: MaterialApp.router(routerConfig: router),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('The Shelf'), findsOneWidget);
    expect(find.text('OCTONOTES'), findsOneWidget);
    expect(find.text('YOUR FILE'), findsOneWidget);

    // Only the studios (further along the shelf otherwise).
    await tester.ensureVisible(find.text('Study Studio'));
    await tester.tap(find.text('Study Studio'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('STUDY STUDIO'), findsOneWidget);
    expect(find.text('Add a file'), findsWidgets);

    // Only the files.
    await tester.ensureVisible(find.text('Your files'));
    await tester.tap(find.text('Your files'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('OCTONOTES'), findsNothing);
    expect(find.text('YOUR FILE'), findsOneWidget);

    // Back to all: the notebook in front opens the same reader.
    await tester.ensureVisible(find.text('All'));
    await tester.tap(find.text('All'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.tap(find.text('OCTONOTES'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('READER course=c1'), findsOneWidget);
  });

  testWidgets('studios come from Study Studio itself when the app wires them', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final router = GoRouter(initialLocation: '/deck', routes: [
      GoRoute(path: '/deck', builder: (_, _) => const DeckPage()),
      GoRoute(path: '/study/:id', builder: (_, s) => Scaffold(body: Text('STUDIO ${s.pathParameters['id']}'))),
    ]);
    await tester.pumpWidget(ProviderScope(
      overrides: [
        octoNotesApiProvider.overrideWithValue(_api()),
        deckStudiosProvider.overrideWithValue(() async => const [(id: 'st1', title: 'Cell Biology', subtitle: null)]),
      ],
      child: MaterialApp.router(routerConfig: router),
    ));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.ensureVisible(find.text('Study Studio'));
    await tester.tap(find.text('Study Studio'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    // Only the app's studio, not the notes server's list.
    expect(find.text('Cell Biology'), findsWidgets);
    expect(find.text('Organic Chemistry'), findsNothing);
    await tester.tap(find.text('STUDY STUDIO'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('STUDIO st1'), findsOneWidget);
  });

  test('"open my … notes": a notebook by its name, else the notes search', () async {
    final api = _api();
    expect(await findNote(api, 'biology'), '/notes/notebook?course=c1');
    expect(await findNote(api, 'krebs cycle'), '/notes/notebook?session=sx');
  });
}
