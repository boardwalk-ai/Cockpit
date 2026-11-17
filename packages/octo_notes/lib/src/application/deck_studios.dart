import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A Study Studio studio on The Deck.
typedef DeckStudio = ({String id, String title, String? subtitle});

/// The studios The Deck shows, from the app (the same Study Studio API the
/// module opens them with). Null: the notes server's own list.
final deckStudiosProvider = Provider<Future<List<DeckStudio>> Function()?>((_) => null);
