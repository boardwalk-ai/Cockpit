import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'providers.dart';

/// The user's studios as other modules show them (The Deck): from the same
/// Study Studio API the module itself uses, so every one listed opens.
final studioSummariesProvider = FutureProvider<List<({String id, String title, String subject})>>((ref) async {
  final studios = await ref.watch(studioListProvider.future);
  return [for (final s in studios) (id: s.id, title: s.title, subject: s.subject)];
});
