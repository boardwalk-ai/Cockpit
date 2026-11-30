import 'package:cockpit_module/cockpit_module.dart';
import 'package:cockpit_ui/cockpit_ui.dart' show OctoRed;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import 'presentation/backpack/backpack_page.dart';
import 'presentation/editor/notes_docs_page.dart';
import 'presentation/editor/notes_editor_page.dart';
import 'presentation/home/octo_notes_home_page.dart';
import 'presentation/live/live_session_hub_page.dart';
import 'presentation/live/session_finalize_page.dart';
import 'presentation/new_session/join_recorder_page.dart';
import 'presentation/notebooks/notebook_reader_page.dart';
import 'presentation/notebooks/notebooks_page.dart';
import 'presentation/recommendations/final_notes_page.dart';

/// OctoNotes as a pluggable Cockpit module. The shell mounts this only when
/// `octo_notes_enabled` is on.
class OctoNotesModule extends CockpitModule {
  const OctoNotesModule();

  @override
  String get id => 'octo_notes';

  @override
  String get title => 'Notes';

  @override
  String get description =>
      'Capture lectures, transcribe them, and turn them into AI notes.';

  @override
  IconData get icon => Icons.mic_none_rounded;

  @override
  Color? get accentColor => OctoRed.fill; // brand red

  @override
  String get rootPath => '/notes';

  @override
  bool get enabledByDefault => true;

  @override
  List<RouteBase> routes() => [
    // Organize → Backpack: subjects, chapters and files, timetable, assignments.
    GoRoute(
      path: '/backpack',
      builder: (_, _) => const BackpackPage(),
      routes: [
        GoRoute(
          path: 'subject/:id',
          builder: (_, s) => BackpackSubjectScreen(subjectId: s.pathParameters['id']!),
        ),
      ],
    ),
    // The Deck (Organize): saved notebooks, studios and the user's files.
    GoRoute(path: '/deck', builder: (_, _) => const DeckPage()),
    GoRoute(
      path: '/notes',
      builder: (_, _) => const OctoNotesHomePage(),
      routes: [
        // Panel 3 (redesign) — the Live Session Hub replaces the old combined
        // workspace at /notes/session; Typewriter/Magic Pencil open in place.
        // The old full workspace is kept at /notes/session/full for reference.
        GoRoute(
          path: 'session',
          // ?id= the backend session, ?role= solo | receiver | recorder,
          // ?record=0 a solo session without the mic.
          builder: (_, state) => LiveSessionHubPage(
            sessionId: state.uri.queryParameters['id'],
            role: SessionRole.parse(state.uri.queryParameters['role']),
            record: state.uri.queryParameters['record'] != '0',
          ),
          routes: [
            GoRoute(
              path: 'full',
              builder: (_, state) => LiveSessionHubPage(sessionId: state.uri.queryParameters['id']),
            ),
          ],
        ),
        // Every course as a notebook; its pages are the lectures.
        GoRoute(
          path: 'notebooks',
          builder: (_, s) => NotebooksPage(manage: s.uri.queryParameters['manage']),
        ),
        // A notebook read like a book (`course=loose` for lectures without one;
        // `session` opens at that lecture).
        GoRoute(
          path: 'notebook',
          builder: (_, s) {
            final course = s.uri.queryParameters['course'];
            return NotebookReaderPage(
              courseId: course == null || course == 'loose' ? null : course,
              loose: course == 'loose',
              sessionId: s.uri.queryParameters['session'],
              cover: s.extra is Notebook ? s.extra! as Notebook : null,
            );
          },
        ),
        // The other phone joins a session as its recorder (pairing).
        GoRoute(
          path: 'join',
          builder: (_, _) => const JoinRecorderPage(),
        ),
        GoRoute(
          path: 'record',
          builder: (_, _) => const LiveSessionHubPage(role: SessionRole.recorder),
        ),
        // Panel 3 redesign — the simplified Finalize / export screen the hub's
        // Finalize button opens (replaces Panel 13 in the redesign flow).
        GoRoute(
          path: 'finalize',
          builder: (_, state) => SessionFinalizePage(sessionId: state.uri.queryParameters['id']),
        ),
        GoRoute(
          path: 'review',
          redirect: (_, state) {
            final id = state.uri.queryParameters['id'];
            return id == null ? '/notes' : '/notes/finalize?id=$id';
          },
        ),
        GoRoute(
          path: 'final',
          builder: (_, state) => FinalNotesPage(finalNotesId: state.uri.queryParameters['id']),
        ),
        // Notes the student edits. `/notes/doc?final=` opens (or makes) the
        // note for those final notes; `?id=` opens one already saved.
        GoRoute(
          path: 'docs',
          builder: (_, _) => const NotesDocsPage(),
        ),
        GoRoute(
          path: 'doc',
          builder: (_, s) => NotesEditorPage(
            docId: s.uri.queryParameters['id'],
            finalNotesId: s.uri.queryParameters['final'],
          ),
        ),
        GoRoute(
          path: 'convert',
          redirect: (_, _) => '/study',
        ),
      ],
    ),
  ];
}
