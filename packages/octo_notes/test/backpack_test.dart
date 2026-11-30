import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:octo_notes/src/application/session_providers.dart';
import 'package:octo_notes/src/data/api/notes_api_client.dart';
import 'package:octo_notes/src/data/api/octo_notes_api.dart';
import 'package:octo_notes/src/presentation/backpack/backpack_page.dart';

/// A tiny Backpack server in memory.
class _Server {
  final subjects = <Map<String, dynamic>>[];
  final chapters = <Map<String, dynamic>>[];
  final files = <Map<String, dynamic>>[];
  final classes = <Map<String, dynamic>>[];
  final assignments = <Map<String, dynamic>>[];
  final calls = <String>[];
  var _n = 0;

  String _id(String p) => '$p${++_n}';

  Map<String, dynamic> _subject(Map<String, dynamic> s) => {
        ...s,
        'chapters': chapters.where((c) => c['subjectId'] == s['id']).length,
        'files': files.where((f) => f['subjectId'] == s['id']).length,
      };

  OctoNotesApi api() => OctoNotesApi(NotesApiClient(
        baseUrl: 'http://api.test',
        tokenProvider: () async => 'tok',
        httpClient: MockClient((r) async {
          final p = r.url.path;
          calls.add('${r.method} $p');
          final body = r.body.isEmpty || r.method == 'GET' ? const <String, dynamic>{} : jsonDecode(r.body) as Map<String, dynamic>;
          http.Response ok(Object v, [int code = 200]) => http.Response(jsonEncode(v), code);
          if (p == '/v1/backpack') {
            return ok({'subjects': [for (final s in subjects) _subject(s)], 'classes': classes, 'assignments': assignments});
          }
          if (p == '/v1/backpack/subjects' && r.method == 'POST') {
            final s = {'id': _id('s'), 'name': body['name'], 'instructor': body['instructor'], 'color': '#E11D2E', 'createdAt': '2026-11-15T00:00:00Z'};
            subjects.add(s);
            return ok(_subject(s), 201);
          }
          final sub = RegExp(r'^/v1/backpack/subjects/([^/]+)$').firstMatch(p);
          if (sub != null && r.method == 'GET') {
            final s = subjects.firstWhere((x) => x['id'] == sub[1]);
            return ok({
              'subject': _subject(s),
              'chapters': chapters.where((c) => c['subjectId'] == s['id']).toList(),
              'files': files.where((f) => f['subjectId'] == s['id']).toList().reversed.toList(),
            });
          }
          final ch = RegExp(r'^/v1/backpack/subjects/([^/]+)/chapters$').firstMatch(p);
          if (ch != null) {
            final c = {'id': _id('c'), 'subjectId': ch[1], 'name': body['name'], 'description': body['description'], 'position': chapters.length + 1};
            chapters.add(c);
            return ok(c, 201);
          }
          final del = RegExp(r'^/v1/backpack/chapters/([^/]+)$').firstMatch(p);
          if (del != null && r.method == 'DELETE') {
            final n = files.where((f) => f['chapterId'] == del[1]).length;
            files.removeWhere((f) => f['chapterId'] == del[1]);
            chapters.removeWhere((c) => c['id'] == del[1]);
            return ok({'files': n});
          }
          return http.Response('{}', 404);
        }),
      ));
}

Widget _app(OctoNotesApi? api) => ProviderScope(
      overrides: [octoNotesApiProvider.overrideWithValue(api)],
      child: MaterialApp.router(
        routerConfig: GoRouter(initialLocation: '/backpack', routes: [
          GoRoute(
            path: '/backpack',
            builder: (_, _) => const BackpackPage(),
            routes: [GoRoute(path: 'subject/:id', builder: (_, s) => BackpackSubjectScreen(subjectId: s.pathParameters['id']!))],
          ),
        ]),
      ),
    );

Future<void> _pump(WidgetTester tester, OctoNotesApi? api) async {
  tester.view.physicalSize = const Size(390, 844);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(_app(api));
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 14; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    final font = FontLoader('packages/cockpit_ui/GoogleSans');
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      font.addFont(rootBundle.load('packages/cockpit_ui/assets/fonts/GoogleSans-$w.ttf'));
    }
    await font.load();
  });

  testWidgets('signed out: says so, no made-up subjects', (tester) async {
    await _pump(tester, null);
    expect(find.text('Sign in to use your Study Planner & Time Table'), findsOneWidget);
    expect(find.text('Subject'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty: the way in, then a subject from the sheet', (tester) async {
    final server = _Server();
    await _pump(tester, server.api());
    expect(find.text('Study Planner & Time Table'), findsOneWidget);
    expect(find.text('Your Study Planner & Time Table is empty'), findsOneWidget);
    expect(find.text('No classes on your time table yet.'), findsOneWidget);

    await tester.tap(find.bySemanticsLabel('Subject'));
    await _settle(tester);
    expect(find.text('New subject'), findsOneWidget);
    // Nothing typed: it says so and stays.
    await tester.tap(find.bySemanticsLabel('Save'));
    await _settle(tester);
    expect(find.text('Give the subject a name'), findsOneWidget);
    // A class time needs its days.
    await tester.enterText(find.widgetWithText(TextField, 'Subject name'), 'Mathematics');
    await tester.tap(find.text('Add class time'));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel('Save'));
    await _settle(tester);
    expect(find.text('Pick the days of the class'), findsOneWidget);
    await tester.tap(find.text('Add class time'));
    await _settle(tester);
    await tester.tap(find.bySemanticsLabel('Save'));
    await _settle(tester);

    expect(server.calls, contains('POST /v1/backpack/subjects'));
    expect(find.text('Mathematics'), findsOneWidget);
    expect(find.text('No chapters yet'), findsOneWidget);
    expect(find.text('Your Study Planner & Time Table is empty'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a subject: its chapter brings its files to the top; deleting says how many go', (tester) async {
    final server = _Server()
      ..subjects.add({'id': 's1', 'name': 'Maths', 'instructor': 'Mr. Smith', 'color': '#E11D2E', 'createdAt': '2026-11-15T00:00:00Z'})
      ..chapters.addAll([
        {'id': 'c1', 'subjectId': 's1', 'name': 'Algebra', 'position': 1},
        {'id': 'c2', 'subjectId': 's1', 'name': 'Calculus', 'position': 2},
      ])
      ..files.addAll([
        {'id': 'f1', 'subjectId': 's1', 'chapterId': 'c1', 'filename': 'Algebra notes.pdf', 'mime': 'application/pdf', 'bytes': 2400000, 'createdAt': '2026-11-14T00:00:00Z'},
        {'id': 'f2', 'subjectId': 's1', 'chapterId': 'c2', 'filename': 'Limits.md', 'mime': 'text/markdown', 'bytes': 2000, 'createdAt': '2026-11-15T00:00:00Z'},
      ]);
    final today = DateTime.now().weekday;
    server.classes.add({'id': 'k1', 'subjectId': 's1', 'days': [today], 'startMin': 870, 'endMin': 960});
    final due = DateTime.now();
    server.assignments.add({
      'id': 'a1',
      'subjectId': 's1',
      'description': 'Algebra worksheet',
      'dueAt': DateTime(due.year, due.month, due.day, 23).toUtc().toIso8601String(),
    });
    await _pump(tester, server.api());

    // Home: the subject, today's class, one assignment due.
    expect(find.text('Maths'), findsWidgets);
    expect(find.text('2 chapters · 2 files'), findsOneWidget);
    expect(find.text('2:30 PM'), findsOneWidget);
    expect(find.text('1'), findsWidgets);
    expect(find.text('assignment due this day'), findsOneWidget);

    await tester.tap(find.text('2 chapters · 2 files'));
    await _settle(tester);
    expect(find.text('Mr. Smith'), findsOneWidget);
    expect(find.text('1 · Algebra'), findsOneWidget);
    expect(find.text('2 · Calculus'), findsOneWidget);
    // Newest first under All.
    double y(String t) => tester.getTopLeft(find.text(t)).dy;
    expect(y('Limits.md'), lessThan(y('Algebra notes.pdf')));

    // Algebra: its file glides to the top.
    await tester.tap(find.text('1 · Algebra'));
    await _settle(tester);
    expect(y('Algebra notes.pdf'), lessThan(y('Limits.md')));

    // Hold Calculus → delete: the confirm counts its files.
    await tester.longPress(find.text('2 · Calculus'));
    await _settle(tester);
    await tester.tap(find.text('Delete chapter'));
    await _settle(tester);
    expect(find.text('Delete Calculus?'), findsOneWidget);
    expect(find.textContaining('This chapter has 1 file.'), findsOneWidget);
    await tester.tap(find.text('Delete chapter and files'));
    await _settle(tester);
    expect(server.calls, contains('DELETE /v1/backpack/chapters/c2'));
    expect(find.text('2 · Calculus'), findsNothing);
    expect(find.text('Limits.md'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the calendar: a month, then a day zoomed to its hours', (tester) async {
    final server = _Server()
      ..subjects.add({'id': 's1', 'name': 'Maths', 'color': '#E11D2E', 'createdAt': '2026-11-15T00:00:00Z'});
    final now = DateTime.now();
    server.classes.add({'id': 'k1', 'subjectId': 's1', 'days': [now.weekday], 'startMin': 870, 'endMin': 960});
    server.assignments.add({
      'id': 'a1',
      'subjectId': 's1',
      'description': 'Algebra worksheet',
      'dueAt': DateTime(now.year, now.month, now.day, 23).toUtc().toIso8601String(),
    });
    await _pump(tester, server.api());

    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final month = months[now.month - 1];

    await tester.tap(find.byTooltip('Calendar'));
    await _settle(tester);
    expect(find.text(month), findsOneWidget);
    final cell = find.bySemanticsLabel(RegExp('^${weekdays[now.weekday - 1]} ${now.day} $month, 1 classes, 1 due'));
    expect(cell, findsOneWidget);

    await tester.tap(cell);
    await _settle(tester);
    expect(find.text('${weekdays[now.weekday - 1]}, ${now.day} $month ${now.year}'), findsOneWidget);
    expect(find.text('Maths'), findsOneWidget, reason: 'the class block');
    expect(find.text('2:30 PM – 4:00 PM'), findsOneWidget);
    expect(find.text('Due · Algebra worksheet'), findsOneWidget);
    // Portrait keeps the hours, with + Subject (not + Assignment) and the turn hint.
    expect(find.widgetWithText(FilledButton, 'Subject'), findsOneWidget);
    expect(find.text('Assignment'), findsNothing);
    expect(find.text('Turn for the time table'), findsOneWidget);

    // Back out to the month, which has its own + Subject.
    await tester.tap(find.widgetWithText(TextButton, month));
    await _settle(tester);
    expect(cell, findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, 'Subject'), findsOneWidget);
    await tester.tap(find.widgetWithText(FloatingActionButton, 'Subject'));
    await _settle(tester);
    expect(find.widgetWithText(TextField, 'Subject name'), findsOneWidget, reason: 'the new-subject sheet');
    expect(tester.takeException(), isNull);
  });

  testWidgets('turned sideways, a day is a one-day timetable; back returns to the month', (tester) async {
    final server = _Server()
      ..subjects.add({'id': 's1', 'name': 'Maths', 'color': '#9B6CEF', 'createdAt': '2026-11-15T00:00:00Z'})
      ..subjects.add({'id': 's2', 'name': 'Marketing', 'color': '#5B8DEF', 'createdAt': '2026-11-15T00:00:00Z'});
    // A day that isn't today, so nothing is "now" or past.
    final now = DateTime.now();
    final day = DateTime(now.year, now.month, now.day + 1);
    server.classes
      ..add({'id': 'k1', 'subjectId': 's1', 'days': [day.weekday], 'startMin': 540, 'endMin': 720})
      ..add({'id': 'k2', 'subjectId': 's2', 'days': [day.weekday], 'startMin': 540, 'endMin': 720});
    await _pump(tester, server.api());

    const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
    const weekdays = ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
    final month = months[day.month - 1];
    await tester.tap(find.byTooltip('Calendar'));
    await _settle(tester);
    if (day.month != now.month) {
      await tester.tap(find.byTooltip('Next month'));
      await _settle(tester);
    }
    await tester.tap(find.bySemanticsLabel(RegExp('^${weekdays[day.weekday - 1]} ${day.day} $month, 2 classes')));
    await _settle(tester);

    // Turn the phone.
    tester.view.physicalSize = const Size(844, 390);
    await _settle(tester);
    expect(find.text(weekdays[day.weekday - 1]), findsOneWidget, reason: 'the table header');
    expect(find.bySemanticsLabel(RegExp(r'^Maths, 9:00 AM to 12:00 PM')), findsOneWidget);
    expect(find.bySemanticsLabel(RegExp(r'^Marketing, 9:00 AM to 12:00 PM')), findsOneWidget);
    expect(find.text('Free'), findsWidgets, reason: 'the empty hours');
    expect(find.text('Turn for the time table'), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Subject'), findsOneWidget);
    // The clash sits side by side.
    final maths = tester.getRect(find.bySemanticsLabel(RegExp(r'^Maths, ')));
    final marketing = tester.getRect(find.bySemanticsLabel(RegExp(r'^Marketing, ')));
    expect(maths.top, marketing.top);
    expect(maths.overlaps(marketing), isFalse);

    // Next day, then back to the month.
    await tester.tap(find.byTooltip('Next day'));
    await _settle(tester);
    expect(find.text(weekdays[day.weekday % 7]), findsOneWidget);
    await tester.tap(find.byTooltip(RegExp('^Back to ')));
    await _settle(tester);
    expect(find.byType(FloatingActionButton), findsOneWidget, reason: 'the month again');
    expect(tester.takeException(), isNull);
  });

  testWidgets('a subject with no chapters asks for one first', (tester) async {
    final server = _Server()..subjects.add({'id': 's1', 'name': 'Science', 'color': '#3FB27F', 'createdAt': '2026-11-15T00:00:00Z'});
    await _pump(tester, server.api());
    await tester.tap(find.text('No chapters yet'));
    await _settle(tester);
    expect(find.textContaining('No chapters yet. Create your first chapter'), findsOneWidget);
    await tester.tap(find.text('Chapter'));
    await _settle(tester);
    await tester.enterText(find.widgetWithText(TextField, 'Chapter name'), 'Cells');
    await tester.tap(find.bySemanticsLabel('Save'));
    await _settle(tester);
    expect(server.calls, contains('POST /v1/backpack/subjects/s1/chapters'));
    expect(find.text('1 · Cells'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
