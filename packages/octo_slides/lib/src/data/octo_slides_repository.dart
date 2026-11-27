import 'dart:typed_data';

import 'models.dart';

/// Everything the screens need from the designer. The API implementation
/// talks to `octoslides-api`; [DemoOctoSlidesRepository] plays a designer
/// locally, for building the UI and for tests.
abstract interface class OctoSlidesRepository {
  /// Your decks, newest first.
  Future<List<DeckSummary>> decks();

  /// Starts a new deck; returns its id.
  Future<String> start(String prompt, List<Attachment> files);

  /// The deck's run: its history first, then live events.
  Stream<RunEvent> events(String deckId);

  /// Answers the designer's open question.
  Future<void> answer(String deckId, String text);

  /// A message while the designer works (it folds it in) or after (a change).
  Future<void> send(String deckId, String text);

  Future<void> stop(String deckId);

  /// The finished PowerPoint file.
  Future<DeckFile> file(String deckId);

  /// The deck's title as the list shows it.
  Future<String> title(String deckId);

  /// The palette the deck was built in, for its previews; null = unknown.
  Future<String?> themeName(String deckId);

  /// Slide [n] (1-based) as last rendered, as PNG; null when there is none.
  Future<Uint8List?> slideImage(String deckId, int n);
}
