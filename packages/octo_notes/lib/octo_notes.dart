/// OctoNotes — the lecture-capture & AI notes module for the Octopilot
/// super-app.
///
/// The shell needs [OctoNotesModule], plus [notesAuthProvider] to hand
/// OctoNotes the app's shared sign-in; everything else is internal.
library;

export 'src/application/account_providers.dart' show notesAuthProvider, notesMeProvider;
export 'src/application/backpack.dart' show BackpackHome, BackpackClass, BackpackAssignment, BackpackSubject, backpackProvider, clockOf;
export 'src/application/deck_studios.dart';
export 'src/application/note_finder.dart' show octoNoteFinderProvider;
export 'src/data/auth/notes_auth.dart';
export 'src/domain/account.dart' show NotesAccount;
export 'src/octo_notes_module.dart';
