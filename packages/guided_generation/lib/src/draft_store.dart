import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'library/essay_session.dart';
import 'models.dart';

/// The essay in progress, kept on this phone so Continue can bring it back,
/// and (when it has a Library row) pushed to the Library on every save.
class DraftStore {
  DraftStore({this.onSaved});

  static const _key = 'guided.draft';

  /// Told of every save (the Library sync).
  final void Function(GuidedDraft draft)? onSaved;

  Future<GuidedDraft?> load() async {
    try {
      final raw = (await SharedPreferences.getInstance()).getString(_key);
      if (raw == null || raw.isEmpty) return null;
      return GuidedDraft.fromJson(jsonDecode(raw) as Map<String, dynamic>);
    } on Object {
      return null;
    }
  }

  Future<void> save(GuidedDraft draft) async {
    await saveHere(draft);
    onSaved?.call(draft);
  }

  /// Kept on this phone only (a draft just opened from the Library).
  Future<void> saveHere(GuidedDraft draft) async {
    try {
      await (await SharedPreferences.getInstance()).setString(_key, jsonEncode(draft.toJson()));
    } on Object {
      // Kept for this session only.
    }
  }

  Future<void> clear() async {
    try {
      await (await SharedPreferences.getInstance()).remove(_key);
    } on Object {
      // Nothing kept anyway.
    }
  }
}

final draftStoreProvider = Provider<DraftStore>(
  (ref) => DraftStore(onSaved: (d) => ref.read(librarySyncProvider).push(d)),
  dependencies: [librarySyncProvider],
);
